# Windows PC GPU services (`modules/windows-gpu-services`)

`enable_windows_gpu_services = true` runs three services on the PC as startup tasks under `rainf`,
with no sign-in needed: ComfyUI `:8188`, Ollama `:11434` and Whisper `:8000`. The firewall allows them
from the local subnet on the Private profile only, and none has authentication.

- **Whisper:** the same `modules/whisper/app` code as the container, with its `uv.lock`. faster-whisper
  1.2 breaks on PyAV 17, so never install it from `pyproject.toml` alone. It finds CUDA libraries in
  ComfyUI's `torch\lib`, so a ComfyUI venv rebuild affects it.
- **VRAM:** the three share 12 GB. Whisper keeps its model loaded, and `qwen3:14b` takes about 9.7 GB,
  so a large ComfyUI job can fail while Ollama holds a model. Ollama unloads after 5 idle minutes.
- **Not wired in:** nothing routes to these yet. The Mac's n8n and adapter still use their
  own backends, and the PC sleeps after 30 idle minutes.
- **Apply:** the PC must be awake. A long ComfyUI, Whisper or Ollama job may be cut by that sleep.
- **Logs:** `%USERPROFILE%\homelab-services\*.log`.
