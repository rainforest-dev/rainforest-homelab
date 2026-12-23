# Whisper Speech-to-Text Service

The homelab includes a self-hosted **Whisper STT API** for speech-to-text transcription using OpenAI's Whisper model.

## **Architecture**
- **Deployment**: Docker container (simple, like Calibre Web)
- **Engine**: faster-whisper (4-5x faster than vanilla Whisper)
- **API**: OpenAI-compatible endpoint (`/v1/audio/transcriptions`)
- **Model Cache**: Persistent Docker volume (~1-2GB)
- **Access**: HTTPS via Cloudflare Tunnel with optional Zero Trust auth

## **Features**
- ✅ **OpenAI API Compatible** - Works with n8n and Hermes (`stt.provider: openai`)
- ✅ **Fast CPU Performance** - Optimized for Docker Desktop (no GPU required)
- ✅ **GPU Ready** - Set `enable_gpu = true` if GPU available later
- ✅ **Automatic Language Detection** - Supports 99+ languages
- ✅ **Voice Activity Detection** - Filters silence for better accuracy
- ✅ **Built with UV** - Fast Python package management

## **Enabling Whisper**

**1. Enable in `terraform.tfvars`:**
```hcl
enable_whisper = true
```

**2. Deploy:**
```bash
terraform apply
```

**3. First start downloads the default model (~1.6GB for `large-v3-turbo`).** The server
preloads it before it starts listening, so callers get connection errors until the download
finishes:
```bash
# Check logs to see model download progress
docker logs -f homelab-whisper
```

## **Model Selection**

**Default Configuration** (`large-v3-turbo` since 2026-10-14):
```hcl
module "whisper" {
  model_size = "large-v3-turbo"  # large-v3 encoder, 4-layer decoder
  enable_gpu = false             # Set true for PC with GPU
}
```

`base` was the default until 2026-10-14. On Mandarin voice memos it misheard ordinary words
(胃食道 came out as 胃脂道) and an 18 MB meeting recording ended in thousands of repeated
`像`. Two server settings caused the loop, and both are now fixed in `app/main.py`:

- The API always passed `temperature=0.0`, which turned off faster-whisper's temperature
  fallback. That fallback is what re-decodes a repetitive segment. Omit `temperature` and the
  server uses the library's default schedule (`0.0, 0.2, … 1.0`).
- `condition_on_previous_text` defaulted to `True`, so one bad segment was fed into every
  segment after it. The server now sets it to `False`.

A prompt only steers the first 30-second window, so long Mandarin recordings drifted into
Simplified Chinese partway through. The server runs OpenCC `s2twp` on every `zh` result, so
the text comes back in Traditional Chinese with Taiwan phrasing.

Identical requests (same audio, model, language, prompt and temperature) share one
transcription. A long file outlasts n8n's 2-minute schedule, so the next run sends it again;
that request waits for the first and gets its result.

**Model Performance Comparison** (Tested on Mac CPU):
| Model | Size | Speed (39min audio) | CPU | Memory | Quality | Use Case |
|-------|------|---------------------|-----|--------|---------|----------|
| tiny | 39MB | 61s (38x) | 606% | 500MB | 96% conf | Ultra-fast drafts |
| base | 74MB | 65s (36x) | 606% | 750MB | 97% conf | Quick drafts; weak on Mandarin |
| small | 244MB | 312s (7.5x) | 476% | 1.5GB | 99% conf | Important meetings |
| medium | 769MB | ~600s (4x) | 500% | 2GB | 99% conf | Production quality |
| large-v3 | 1.5GB | ~900s (2.5x) | 500% | 3GB | 99% conf | Maximum accuracy |
| **large-v3-turbo** | **1.6GB** | **~7 min (5.4x, from 207 s for 18:36)** | | **2.72 GiB peak** | | **✓ Default** |

**Recommendations:**
- **Mac**: `large-v3-turbo` for anything you will read later; `base` only for quick drafts
- **PC with RTX 5070**: Use `medium` or `large-v3` with GPU - 10-20x faster than CPU

## **Dynamic Model Selection** (New Feature)

Override default model per request:
```bash
curl -X POST "https://whisper.yourdomain.com/v1/audio/transcriptions" \
  -F "file=@audio.mp3" \
  -F "whisper_model=small"  # Use specific model for this request
```

Available models: `tiny`, `base`, `small`, `medium`, `large-v2`, `large-v3`, `large-v3-turbo`, plus
`qwen3-asr` when `enable_asr_mlx` is on

The container holds one model at a time, so a request for a different model unloads the current
one and the next request for it pays the load again.

## **Fun-ASR-Nano** (tried and removed, 2026-10-16)

`fun-asr-nano` (FunASR's `FunAudioLLM/Fun-ASR-Nano-2512`) was a selectable model from #109 to
its removal. It caught 12 of 14 medical terms in a Mandarin clinic recording where
`large-v3-turbo` caught 7, but in this container it cannot run usefully:

- At full precision it was OOM-killed at the 4 GiB limit.
- Loaded in bf16 (#112) it fit at about 3.1-3.5 GiB, but on CPU a 6-minute clinic recording was
  still unfinished after 28 minutes at ~400% CPU. Turbo does it in 60 s. While it ran, every
  other transcription queued behind it.
- FunASR needs `torch`, and PyPI's Linux arm64 `torch` is the CUDA build (about 2.9 GiB of
  `nvidia-*` and `triton` wheels); the CPU index had to be pinned to build at all.

Running it with MLX on the Mac host took 18 s for the same recording. If it comes back, it
belongs there, not in this container. The code is recoverable from `git show e18ba76`.

## **Qwen3-ASR on the host** (`enable_asr_mlx`)

With `enable_asr_mlx = true` the default model is `qwen3-asr`, which runs outside the container:
Qwen3-ASR 1.7B 8-bit on the Mac's GPU through mlx-audio. Clients and n8n still call whisper; the
container forwards the audio and applies the same OpenCC `s2twp`, repeat collapsing and dedupe
to the result.

```
n8n → whisper :9090 → host.docker.internal:9191 llama-swap → mlx-audio (Qwen3-ASR)
```

- **On demand:** `modules/asr-mlx` runs llama-swap under launchd (`tools.rainforest.asr-mlx`,
  `127.0.0.1:9191`). It starts mlx-audio on the first request and stops it after `ttl_seconds`
  (600) idle, so the model's ~3 GB exists only while transcribing; llama-swap itself is ~18 MB.
  The first request after an idle period pays a few seconds of load.
- **Measured 2026-10-16 through the container path:** the 6-minute clinic recording took 25 s
  cold, the 18:36 meeting 53 s; 11 of 14 clinic medical terms against turbo's 6-7.
- **Fallback:** if the host request fails (llama-swap down, load error), the container
  transcribes the file with `large-v3-turbo` instead, loading it on demand. The response says
  `"model_used": "large-v3-turbo"`, and a fallback result is not cached, so n8n's retry of the
  same file tries the host again.
- **Audio format:** the container converts every upload to 16 kHz mono WAV with ffmpeg before
  forwarding. mlx-audio 0.5.9 answers an `.m4a` upload with 500 (`Unsupported output format:
  m4a`, from writing its temp file), and m4a bytes under another name decode to near silence.
  Until 2026-10-19 every Voice Memos file failed this way and was quietly transcribed by the
  turbo fallback, which the container cannot hold for long recordings: a 1h24m memo
  OOM-killed whisper at its 4Gi limit.
- **Quirks:** Qwen3-ASR writes Simplified Chinese whatever the prompt says, hence the OpenCC
  step. `prompt` is not forwarded: mlx-audio passes it as `context`, which Qwen3-ASR's
  `generate()` does not take. `language` is mapped from ISO codes to the names the model knows
  (`zh` → `Chinese`); an unmapped code is dropped and the model detects the language.
  mlx-audio's server truncates long transcripts unless `max_tokens` is raised; the container
  sends 16384. launchd starts processes in `/`, and mlx-audio's server creates a relative
  `logs` directory unless given `--log-dir`, so the llama-swap command passes one. A forward gives up after 900 s, under n8n's 30-minute HTTP timeout, so the turbo
  fallback still has time to answer.
- **Prerequisite:** llama-swap from its author's tap, installed by you:
  `brew trust --formula mostlygeek/llama-swap/llama-swap && brew install llama-swap`.
  Without `/opt/homebrew/bin/llama-swap` the apply stops in `module.asr_mlx`, and `module.whisper`
  waits on it, so whisper keeps its previous default.
- **Install:** the apply puts the venv in `~/Library/Application Support/asr-mlx/venv`, outside
  any checkout, and downloads the model (~2 GB) before launchd starts, so the first request does
  not wait on Hugging Face.
- **Auth:** llama-swap requires `random_password.asr_mlx_api_key`, which Terraform writes into
  its config (`~/Library/Application Support/asr-mlx/llama-swap.yaml`, mode 0600) and into the
  whisper container as `REMOTE_API_KEY`. Without it any container could reach mlx-audio's full
  API through llama-swap's `/upstream/` passthrough and make the host download arbitrary models.
- **Logs:** `~/Library/Logs/asr-mlx/llama-swap.log`. Model state:
  `curl -s -H "Authorization: Bearer $(terraform output -raw asr_mlx_api_key)" localhost:9191/v1/models`
  (`status.value` is `ready` or `unloaded`). Remote responses carry no `duration`; mlx-audio does
  not report one.

## **API Usage**

**Direct API call:**
```bash
curl -X POST "https://whisper.yourdomain.com/v1/audio/transcriptions" \
  -F "file=@audio.mp3" \
  -F "model=whisper-1"
```

**Response:**
```json
{
  "text": "This is the transcribed text from your audio file.",
  "language": "en",
  "duration": 12.5,
  "language_probability": 0.98
}
```

## **Service Integration**

**Hermes** (host, since 2026-12-05):
- `~/.hermes/config.yaml` has `stt.provider: openai` with `stt.openai.base_url: http://127.0.0.1:9090/v1`,
  so Discord voice messages are transcribed by this service (Qwen3-ASR when `enable_asr_mlx` is on)
- That file is not managed by this repo; Open WebUI, the earlier consumer, was removed

**n8n** (Manual configuration):
1. Add OpenAI node to workflow
2. Set custom base URL: `https://whisper.yourdomain.com/v1`
3. Use "Create Transcription" operation
4. Upload audio file via workflow

**Flowise** (Manual configuration):
1. Add "OpenAI Whisper" node to flow
2. Configure custom endpoint: `https://whisper.yourdomain.com/v1`
3. Connect to your workflow

## **Local Development**

**Test without Cloudflare Tunnel:**
```bash
# Internal URL (no auth required)
curl -X POST "http://localhost:9000/v1/audio/transcriptions" \
  -F "file=@test.mp3"
```

**Health check:**
```bash
curl http://localhost:9000/health
# {"status": "healthy", "default_model": "large-v3-turbo", "device": "cpu", "compute_type": "int8", ...}
```

## **Performance Optimization**

**CPU (Current Setup):**
- Model: `large-v3-turbo`, int8. Measured 2026-10-14: an 18:36 meeting took 207 s (5.4x
  realtime) and peaked at 2.72 GiB; a 6-minute memo took 67 s
- Memory: container limit 4Gi, raised from 3Gi after that peak

**GPU (Future):**
```hcl
module "whisper" {
  enable_gpu = true  # Requires NVIDIA GPU + drivers
  model_size = "large-v3"  # Can use larger models
}
```

## **Troubleshooting**

**View logs:**
```bash
docker logs -f homelab-whisper
```

**Rebuild after code changes:** a change to `Dockerfile`, `app/main.py` or `app/pyproject.toml`
re-runs the build, and `replace_triggered_by` then recreates the container on the new image:
```bash
terraform apply -target=module.whisper
```

**Clear model cache:**
```bash
docker volume rm homelab-whisper-models-data
terraform apply  # Will re-download models
```

**Check container status:**
```bash
docker ps --filter "name=homelab-whisper"
```
