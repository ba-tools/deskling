#!/usr/bin/env python3
from __future__ import annotations

import argparse
import http.client
import time
import uuid
from pathlib import Path
from urllib.parse import urlsplit


def multipart_body(text: str, voice: str) -> tuple[bytes, str]:
    boundary = f"bat-pocket-tts-{uuid.uuid4().hex}"
    parts = []
    for name, value in (("text", text), ("voice_url", voice)):
        parts.append(
            (
                f"--{boundary}\r\n"
                f'Content-Disposition: form-data; name="{name}"\r\n\r\n'
                f"{value}\r\n"
            ).encode()
        )
    parts.append(f"--{boundary}--\r\n".encode())
    return b"".join(parts), boundary


def main() -> None:
    parser = argparse.ArgumentParser(description="Benchmark Pocket TTS streaming latency.")
    parser.add_argument("--url", default="http://127.0.0.1:8124/tts")
    parser.add_argument(
        "--text",
        default="Hello! I am BAT, your desktop companion. It is good to meet you.",
    )
    parser.add_argument("--voice", default="lola")
    parser.add_argument("--output", type=Path, default=Path("output/bat-demo.wav"))
    args = parser.parse_args()

    parsed = urlsplit(args.url)
    if parsed.scheme != "http" or not parsed.hostname:
        raise SystemExit("Only an http:// URL with a hostname is supported.")

    body, boundary = multipart_body(args.text, args.voice)
    connection = http.client.HTTPConnection(parsed.hostname, parsed.port or 80, timeout=120)
    started_at = time.perf_counter()
    connection.request(
        "POST",
        parsed.path or "/tts",
        body=body,
        headers={
            "Content-Type": f"multipart/form-data; boundary={boundary}",
            "Content-Length": str(len(body)),
        },
    )
    response = connection.getresponse()
    if response.status != 200:
        detail = response.read().decode(errors="replace")
        raise SystemExit(f"Pocket TTS returned HTTP {response.status}: {detail}")

    first_audio = response.read(46)
    first_audio_at = time.perf_counter()
    remainder = response.read()
    finished_at = time.perf_counter()
    connection.close()

    wav_data = first_audio + remainder
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(wav_data)

    audio_seconds = max(0, len(wav_data) - 44) / (24_000 * 2)
    generation_seconds = finished_at - started_at
    print(f"status={response.status}")
    print(f"time_to_first_audio_ms={(first_audio_at - started_at) * 1_000:.1f}")
    print(f"total_generation_ms={generation_seconds * 1_000:.1f}")
    print(f"received_audio_seconds={audio_seconds:.3f}")
    print(f"real_time_factor={generation_seconds / audio_seconds:.4f}")
    print(f"output={args.output}")


if __name__ == "__main__":
    main()
