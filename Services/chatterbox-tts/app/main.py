from __future__ import annotations

import asyncio
import copy
import io
import logging
import os
import time
import wave
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Literal

import numpy as np
import torch
from chatterbox.tts_turbo import ChatterboxTurboTTS
from fastapi import FastAPI, HTTPException, Response
from pydantic import BaseModel, ConfigDict, Field

MODEL_ID = "ResembleAI/chatterbox-nano"
VOICE_DIR = Path(os.getenv("CHATTERBOX_VOICE_DIR", "/voices"))
SUPPORTED_VOICE_SUFFIXES = {".flac", ".m4a", ".mp3", ".ogg", ".wav"}

logger = logging.getLogger("chatterbox-nano")

model: ChatterboxTurboTTS | None = None
builtin_conditionals = None
voice_conditionals: dict[str, tuple[int, object]] = {}
generation_lock = asyncio.Lock()


class SpeechRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    model: Literal["chatterbox-nano"] = "chatterbox-nano"
    input: str = Field(min_length=1, max_length=2_000)
    voice: str = Field(default="default", min_length=1, max_length=128)
    response_format: Literal["wav"] = "wav"
    temperature: float = Field(default=0.8, ge=0.05, le=2.0)
    top_p: float = Field(default=0.95, ge=0.05, le=1.0)
    top_k: int = Field(default=1_000, ge=1, le=2_000)
    repetition_penalty: float = Field(default=1.2, ge=1.0, le=2.0)


def configure_torch() -> int:
    requested_threads = int(os.getenv("CHATTERBOX_CPU_THREADS", "8"))
    available_threads = os.cpu_count() or 1
    thread_count = max(1, min(requested_threads, available_threads))
    torch.set_num_threads(thread_count)
    torch.set_num_interop_threads(1)
    return thread_count


def discover_voices() -> list[dict[str, str]]:
    voices = [{"id": "default", "name": "Built-in Chatterbox voice"}]
    if not VOICE_DIR.exists():
        return voices

    for path in sorted(VOICE_DIR.iterdir(), key=lambda item: item.name.casefold()):
        if path.is_file() and path.suffix.casefold() in SUPPORTED_VOICE_SUFFIXES:
            voices.append({"id": path.name, "name": path.stem})
    return voices


def resolve_voice(voice_id: str) -> Path | None:
    if voice_id == "default":
        return None

    safe_name = Path(voice_id).name
    if safe_name != voice_id:
        raise ValueError("Voice must be a filename from the configured voice directory.")

    candidates = [VOICE_DIR / safe_name]
    if Path(safe_name).suffix == "":
        candidates = [
            path
            for path in VOICE_DIR.glob(f"{safe_name}.*")
            if path.suffix.casefold() in SUPPORTED_VOICE_SUFFIXES
        ]

    matching = [
        path
        for path in candidates
        if path.is_file() and path.suffix.casefold() in SUPPORTED_VOICE_SUFFIXES
    ]
    if len(matching) != 1:
        raise ValueError(f"Unknown or ambiguous voice: {voice_id}")
    return matching[0]


def waveform_to_wav(waveform: torch.Tensor, sample_rate: int) -> tuple[bytes, float]:
    samples = waveform.detach().cpu().float().squeeze().numpy()
    samples = np.nan_to_num(samples, nan=0.0, posinf=1.0, neginf=-1.0)
    samples = np.clip(samples, -1.0, 1.0)
    pcm = (samples * 32_767).astype("<i2")

    output = io.BytesIO()
    with wave.open(output, "wb") as wav_file:
        wav_file.setnchannels(1)
        wav_file.setsampwidth(2)
        wav_file.setframerate(sample_rate)
        wav_file.writeframes(pcm.tobytes())

    duration_seconds = len(pcm) / sample_rate
    return output.getvalue(), duration_seconds


def condition_model_for_voice(voice_path: Path | None) -> None:
    global builtin_conditionals

    if model is None:
        raise RuntimeError("Model is not loaded.")

    if voice_path is None:
        model.conds = builtin_conditionals
        return

    cache_key = str(voice_path.resolve())
    modified_at = voice_path.stat().st_mtime_ns
    cached = voice_conditionals.get(cache_key)
    if cached is None or cached[0] != modified_at:
        model.prepare_conditionals(str(voice_path))
        voice_conditionals[cache_key] = (modified_at, copy.deepcopy(model.conds))
    else:
        model.conds = cached[1]


def generate_speech(request: SpeechRequest, voice_path: Path | None) -> tuple[bytes, float, float]:
    if model is None:
        raise RuntimeError("Model is not loaded.")

    started_at = time.perf_counter()
    condition_model_for_voice(voice_path)
    with torch.inference_mode():
        waveform = model.generate(
            request.input,
            temperature=request.temperature,
            top_p=request.top_p,
            top_k=request.top_k,
            repetition_penalty=request.repetition_penalty,
        )
    generation_seconds = time.perf_counter() - started_at
    wav_data, audio_seconds = waveform_to_wav(waveform, model.sr)
    return wav_data, generation_seconds, audio_seconds


@asynccontextmanager
async def lifespan(_: FastAPI):
    global model, builtin_conditionals

    threads = configure_torch()
    logger.info("Loading %s on CPU with %d threads", MODEL_ID, threads)
    model = await asyncio.to_thread(
        ChatterboxTurboTTS.from_pretrained,
        device="cpu",
        nano=True,
    )
    builtin_conditionals = copy.deepcopy(model.conds)
    logger.info("%s is ready at %d Hz", MODEL_ID, model.sr)
    yield
    model = None
    builtin_conditionals = None
    voice_conditionals.clear()


app = FastAPI(
    title="BAT Chatterbox Nano TTS",
    version="1.0.0",
    lifespan=lifespan,
)


@app.get("/health")
async def health() -> dict[str, object]:
    return {
        "status": "ready" if model is not None else "loading",
        "model": MODEL_ID,
        "device": "cpu",
        "sample_rate": model.sr if model is not None else None,
        "busy": generation_lock.locked(),
    }


@app.get("/v1/voices")
async def voices() -> dict[str, list[dict[str, str]]]:
    return {"voices": discover_voices()}


@app.post("/v1/audio/speech")
async def speech(request: SpeechRequest) -> Response:
    if model is None:
        raise HTTPException(status_code=503, detail="Chatterbox Nano is still loading.")

    try:
        voice_path = resolve_voice(request.voice)
    except ValueError as error:
        raise HTTPException(status_code=422, detail=str(error)) from error

    async with generation_lock:
        try:
            wav_data, generation_seconds, audio_seconds = await asyncio.to_thread(
                generate_speech,
                request,
                voice_path,
            )
        except Exception as error:
            logger.exception("Speech generation failed")
            raise HTTPException(status_code=500, detail="Speech generation failed.") from error

    real_time_factor = generation_seconds / audio_seconds if audio_seconds else 0
    logger.info(
        "Generated %.2fs of audio in %.2fs (RTF %.3f) with voice %s",
        audio_seconds,
        generation_seconds,
        real_time_factor,
        request.voice,
    )
    return Response(
        content=wav_data,
        media_type="audio/wav",
        headers={
            "Content-Disposition": 'inline; filename="speech.wav"',
            "X-Audio-Duration-Ms": str(round(audio_seconds * 1_000)),
            "X-Generation-Duration-Ms": str(round(generation_seconds * 1_000)),
            "X-Real-Time-Factor": f"{real_time_factor:.4f}",
        },
    )
