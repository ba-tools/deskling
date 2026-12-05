FROM python:3.11-slim@sha256:db3ff2e1800a8581e2c48a27c3995339d47bdf046da21c7627accd3d51053a93 AS builder

ARG CHATTERBOX_COMMIT=5de7a54aa4e5e2baadb0182dde554908b48b85c2
ARG PERTH_COMMIT=ce86c49d029f42272c1902eccb675556b9ed2330

ENV PATH=/opt/venv/bin:$PATH \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_NO_CACHE_DIR=1

RUN apt-get update \
    && apt-get install --yes --no-install-recommends build-essential ca-certificates git \
    && rm -rf /var/lib/apt/lists/*

RUN python -m venv /opt/venv \
    && python -m pip install --upgrade pip==26.2

WORKDIR /opt/chatterbox

RUN git clone https://github.com/resemble-ai/chatterbox.git . \
    && git checkout "$CHATTERBOX_COMMIT" \
    && sed -i "s|Perth.git@master|Perth.git@${PERTH_COMMIT}|" pyproject.toml \
    && python -m pip install . \
    && python -m pip install fastapi==0.141.1 uvicorn==0.52.1

FROM python:3.11-slim@sha256:db3ff2e1800a8581e2c48a27c3995339d47bdf046da21c7627accd3d51053a93 AS runtime

ENV PATH=/opt/venv/bin:$PATH \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    HF_HOME=/models/huggingface \
    HF_HUB_DISABLE_TELEMETRY=1 \
    TOKENIZERS_PARALLELISM=false \
    CHATTERBOX_CPU_THREADS=8 \
    CHATTERBOX_VOICE_DIR=/voices

RUN apt-get update \
    && apt-get install --yes --no-install-recommends ca-certificates curl ffmpeg libsndfile1 \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 10001 chatterbox \
    && useradd --uid 10001 --gid chatterbox --create-home chatterbox \
    && mkdir -p /app /models/huggingface /voices \
    && chown -R chatterbox:chatterbox /app /models /voices

COPY --from=builder /opt/venv /opt/venv
COPY --chown=chatterbox:chatterbox app /app

WORKDIR /app
USER chatterbox

EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=5s --start-period=10m --retries=3 \
    CMD curl --fail --silent http://127.0.0.1:8000/health >/dev/null || exit 1

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]
