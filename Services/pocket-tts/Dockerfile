FROM ghcr.io/astral-sh/uv:debian@sha256:cdb9c942f24d6ef9a2888ba635e96a9c7c9758eb4dc58c1165f4b6c311d1cbc5

ARG POCKET_TTS_COMMIT=d108410d23eef7e01db282f9442891162dbc3db6

ENV DEBIAN_FRONTEND=noninteractive \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_INSTALL_DIR=/opt/uv-python \
    UV_PROJECT_ENVIRONMENT=/opt/pocket-tts/.venv

RUN apt-get update \
    && apt-get install --yes --no-install-recommends ca-certificates curl git \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/pocket-tts

RUN git clone https://github.com/kyutai-labs/pocket-tts.git . \
    && git checkout "$POCKET_TTS_COMMIT" \
    && uv python install 3.10 \
    && uv sync --frozen --no-dev

COPY --chown=10002:10002 server.py /opt/bat-pocket-server.py

RUN groupadd --gid 10002 pocket \
    && useradd --uid 10002 --gid pocket --create-home pocket \
    && mkdir -p /home/pocket/.cache/huggingface /home/pocket/.cache/pocket_tts \
    && chown -R pocket:pocket /home/pocket/.cache

ENV HOME=/home/pocket \
    HF_HOME=/home/pocket/.cache/huggingface \
    HF_HUB_DISABLE_TELEMETRY=1 \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    TOKENIZERS_PARALLELISM=false \
    FIRST_CHUNK_LENGTH_SECONDS=0

USER pocket

EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=5s --start-period=10m --retries=3 \
    CMD curl --fail --silent http://127.0.0.1:8000/health >/dev/null || exit 1

ENTRYPOINT ["/opt/pocket-tts/.venv/bin/python"]
CMD ["/opt/bat-pocket-server.py"]
