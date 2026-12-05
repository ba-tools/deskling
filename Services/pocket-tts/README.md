# Pocket TTS service

This service keeps Kyutai Pocket TTS warm in a CPU-only ARM64 Docker container
and exposes upstream's genuine chunked-WAV `/tts` endpoint to BAT. BAT uses the
prewarmed Lola catalog voice when this service is available and falls back to
Apple's native TTS when it is not.

The image pins:

- Pocket TTS `2.1.0` commit `d108410d23eef7e01db282f9442891162dbc3db6`
- Astral `uv` Debian image digest
  `sha256:cdb9c942f24d6ef9a2888ba635e96a9c7c9758eb4dc58c1165f4b6c311d1cbc5`

## Start

From this directory:

```sh
docker compose up --build --detach
docker compose logs --follow
```

The first start downloads model and voice files into the persistent
`bat-pocket-tts-cache` volume. The service binds only to `127.0.0.1:8124` by
default. The launcher conditions the configured default voice before reporting
healthy, avoiding a cold penalty on BAT's first request. Its web interface and
API documentation are available at:

- `http://127.0.0.1:8124/`
- `http://127.0.0.1:8124/docs`

## Generate streaming speech

```sh
mkdir -p output

curl --fail-with-body --no-buffer \
  --request POST http://127.0.0.1:8124/tts \
  --form 'text=Hello! I am BAT, your desktop companion.' \
  --form 'voice_url=lola' \
  --output output/bat.wav

afplay output/bat.wav
```

Run the included benchmark to measure arrival of the first WAV sample rather
than merely the HTTP headers:

```sh
python3 benchmark_stream.py
```

### Verified local baseline

On the Apple Silicon M4 Pro development MacBook, the prewarmed service delivered
the first audio sample in 192–203 ms across warm requests. The first request
after a container restart measured 299 ms. It generated approximately 4.7
seconds of speech in 3.85–3.95 seconds (real-time factor 0.82–0.83), so generation
stayed ahead of playback. The running container used about 786 MiB RAM, the
ARM64 image was about 895 MB, and the populated model/voice cache was about
216 MB. These are local measurements rather than performance guarantees.

## Voices and cloning

Catalog voices such as `lola`, `alba`, `marius`, `anna`, `vera`, `fantine`, and
`michael` work without a Hugging Face account. The upstream server also accepts
a reference recording through the multipart `voice_wav` field.

Voice cloning requires the gated model. Accept the conditions at
`https://huggingface.co/kyutai/pocket-tts`, create a read token, copy
`.env.example` to `.env`, and set `HF_TOKEN`. Never commit that file or token.
Only clone voices you own or have explicit permission to use.

## Configuration

```text
POCKET_TTS_PORT=8124
POCKET_TTS_BIND_ADDRESS=127.0.0.1
POCKET_TTS_LANGUAGE=english
POCKET_TTS_WARM_VOICE=lola
POCKET_TTS_FIRST_CHUNK_SECONDS=0
HF_TOKEN=
```

Keep `POCKET_TTS_FIRST_CHUNK_SECONDS=0` for minimum latency. A small positive
value buffers audio before sending it and can trade latency for smoother client
playback.

Set `POCKET_TTS_BIND_ADDRESS=0.0.0.0` only when intentionally serving another
machine. Restrict access with the host firewall or Tailscale ACLs because the
upstream server has no authentication.

## Stop

```sh
docker compose down
```

`docker compose down --volumes` also deletes the downloaded model and voice
cache.
