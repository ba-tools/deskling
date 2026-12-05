from __future__ import annotations

import logging
import os

import uvicorn

import pocket_tts.main as upstream_server
from pocket_tts.models.tts_model import TTSModel


def main() -> None:
    logging.basicConfig(level=logging.INFO)
    logger = logging.getLogger("bat-pocket-tts")

    language = os.getenv("POCKET_TTS_LANGUAGE", "english")
    warm_voice = os.getenv("POCKET_TTS_WARM_VOICE", "lola").strip()
    host = os.getenv("POCKET_TTS_HOST", "0.0.0.0")
    port = int(os.getenv("POCKET_TTS_INTERNAL_PORT", "8000"))

    logger.info("Loading Pocket TTS language model: %s", language)
    model = TTSModel.load_model(language=language)
    upstream_server.tts_model = model

    if warm_voice:
        logger.info("Prewarming voice: %s", warm_voice)
        model._cached_get_state_for_audio_prompt(warm_voice)
        logger.info("Voice is ready: %s", warm_voice)

    uvicorn.run(upstream_server.web_app, host=host, port=port)


if __name__ == "__main__":
    main()
