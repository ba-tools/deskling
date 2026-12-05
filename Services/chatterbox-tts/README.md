# Chatterbox Nano TTS service

This service keeps Resemble AI's 110M-parameter Chatterbox Nano model warm in a
CPU-only Docker container and exposes a small HTTP API for BAT. It is intentionally
not connected to the macOS app yet, so BAT continues to use Apple's TTS until the
service has been auditioned and benchmarked.

The container pins:

- Chatterbox commit `5de7a54aa4e5e2baadb0182dde554908b48b85c2`
- Perth commit `ce86c49d029f42272c1902eccb675556b9ed2330`
- Python 3.11 image digest `sha256:db3ff2e1800a8581e2c48a27c3995339d47bdf046da21c7627accd3d51053a93`

## Start

From this directory:

```sh
docker compose up --build --detach
docker compose logs --follow
```

The first start downloads the model into the persistent Docker volume
`bat-chatterbox-models`. Subsequent starts reuse it. The service binds only to
`127.0.0.1:8123` by default.

## Generate speech

```sh
mkdir -p output

curl --fail-with-body \
  --dump-header output/headers.txt \
  --request POST http://127.0.0.1:8123/v1/audio/speech \
  --header 'Content-Type: application/json' \
  --data '{"input":"Hello! [chuckle] I am BAT, your desktop companion.","voice":"default"}' \
  --output output/bat.wav

afplay output/bat.wav
```

The response headers include generation time, audio duration, and real-time
factor. Nano currently produces a complete waveform before this API can return
audio; this endpoint is therefore not true first-chunk streaming.

### Verified local baseline

On the Apple Silicon development MacBook, the first default-voice smoke test
produced 5.2 seconds of 24 kHz mono audio in 12.05 seconds (real-time factor
2.32). The warm container used about 2.53 GiB RAM. The ARM64 image is about
745 MB and the persistent model cache is about 2.8 GB. Treat these as a local
baseline rather than fixed performance guarantees; text, thread count, Docker
resources, and host hardware all affect generation time.

## Voices

The model includes one default voice. To use a different voice, add a clean audio
sample longer than five seconds to `voices/`, restart is not required, and send
its filename in the `voice` field:

```sh
curl http://127.0.0.1:8123/v1/voices
```

The voice conditioning is cached after its first use. Only clone voices you own
or have explicit permission to use.

## Configuration

Copy `.env.example` to `.env` only when overriding defaults:

```text
CHATTERBOX_PORT=8123
CHATTERBOX_BIND_ADDRESS=127.0.0.1
CHATTERBOX_CPU_THREADS=8
HF_TOKEN=
```

Set `CHATTERBOX_BIND_ADDRESS=0.0.0.0` only when intentionally serving BAT from
another machine, such as the Mac mini. Restrict that port with the host firewall
or Tailscale ACLs; this service has no authentication.

## Stop

```sh
docker compose down
```

`docker compose down --volumes` also deletes the downloaded model cache.
