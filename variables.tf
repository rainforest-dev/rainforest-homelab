# Environment Configuration
variable "environment" {
  description = "Environment name (dev, staging, prod)"
  type        = string
  default     = "dev"
  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "Environment must be one of: dev, staging, prod."
  }
}

variable "project_name" {
  description = "Project name for resource naming"
  type        = string
  default     = "homelab"
}

# Infrastructure Configuration
variable "docker_host" {
  description = "Docker daemon host (unix:///var/run/docker.sock for local)"
  type        = string
  default     = "unix:///var/run/docker.sock"
}

variable "kubeconfig_path" {
  description = "Path to kubeconfig file"
  type        = string
  default     = "~/.kube/config"
}

variable "kubernetes_context" {
  description = "Kubernetes context to use"
  type        = string
  default     = "docker-desktop"
}

variable "domain_suffix" {
  description = "Domain suffix for services"
  type        = string
  default     = "localhost"
}

# Storage Configuration
variable "docker_volume_root" {
  description = "Root path for Docker volumes"
  type        = string
  default     = "/var/lib/docker/volumes"
}

variable "enable_persistence" {
  description = "Enable persistent storage for services"
  type        = bool
  default     = true
}

# Cloudflare Configuration
variable "cloudflare_account_id" {
  description = "Cloudflare account ID"
  type        = string
  sensitive   = true
  default     = ""
}

variable "cloudflare_api_token" {
  description = "Cloudflare API token with Zone:Read, Zone:Edit, Account:Read permissions"
  type        = string
  sensitive   = true
  default     = ""
}

variable "cloudflare_team_name" {
  description = "Cloudflare Zero Trust team name for OAuth URLs"
  type        = string
  default     = ""
}

# Feature Flags
variable "enable_teleport" {
  description = "Enable Teleport for secure access to homelab resources"
  type        = bool
  default     = false
}

variable "teleport_direct_access" {
  description = "Also serve the Teleport proxy on the Mac's LAN and tailnet addresses with a Let's Encrypt cert, so nearby clients skip Cloudflare. cert-manager solves DNS-01 with cloudflare_api_token, which then needs Zone:DNS:Edit; without it the apply still succeeds but the Certificate never becomes Ready. The tunnel route to tp verifies this cert, so it 502s until the cert is Ready; with this off the route skips verification of the self-signed cert"
  type        = bool
  default     = false
}

variable "acme_email" {
  description = "Email for Let's Encrypt expiry notices (required when teleport_direct_access is true)"
  type        = string
  default     = ""
}

variable "enable_postgresql" {
  description = "Enable PostgreSQL database service"
  type        = bool
  default     = true
}

# Resource Sizing
variable "default_cpu_limit" {
  description = "Default CPU limit for services"
  type        = string
  default     = "500m"
}

variable "default_memory_limit" {
  description = "Default memory limit for services"
  type        = string
  default     = "512Mi"
}

variable "default_storage_size" {
  description = "Default storage size for persistent volumes"
  type        = string
  default     = "10Gi"
}

# Zero Trust Configuration
variable "allowed_email_domains" {
  description = "List of email domains allowed to access services via Zero Trust"
  type        = list(string)
  default     = []
}

variable "allowed_emails" {
  description = "List of specific email addresses allowed to access services"
  type        = list(string)
  default     = []
}

variable "family_allowed_emails" {
  description = "Extra email addresses allowed on family-facing services; set in terraform.tfvars"
  type        = list(string)
  default     = []
}

variable "service_token_ids" {
  description = "List of Cloudflare Access Service Token IDs for programmatic access"
  type        = list(string)
  default     = []
  sensitive   = true
}

variable "google_oauth_client_id" {
  description = "Google OAuth 2.0 Client ID for Zero Trust identity provider"
  type        = string
  default     = ""
}

variable "google_oauth_client_secret" {
  description = "Google OAuth 2.0 Client Secret for Zero Trust identity provider"
  type        = string
  default     = ""
  sensitive   = true
}

# Core feature flags
# Most services are now always-on since they're core to the homelab



variable "external_storage_path" {
  description = "Path to external storage for data persistence"
  type        = string
  default     = "/Volumes/Samsung T7 Touch/homelab-data"
}

variable "raspberry_pi_ip" {
  description = "LAN IP address of the Raspberry Pi (used to route IoT services through the Cloudflare Tunnel)"
  type        = string
  default     = "192.168.0.134"
}

variable "enable_homeassistant" {
  description = "Expose Home Assistant externally via Cloudflare Zero Trust (only enable when running on the Pi)"
  type        = bool
  default     = false
}

variable "personal_calibre_image" {
  description = "Docker image for personal-calibre (e.g. ghcr.io/rainforest-dev/personal-calibre:latest)"
  type        = string
  default     = "ghcr.io/rainforest-dev/personal-calibre:latest"
}

variable "personal_notebook_image" {
  description = "Docker image for personal-notebook (e.g. ghcr.io/rainforest-dev/personal-notebook:latest)"
  type        = string
  default     = "ghcr.io/rainforest-dev/personal-notebook:latest"
}

variable "notebook_ocr_model" {
  description = "Ollama vision model that transcribes notebook pages in personal-notebook; empty turns OCR off. Keep it 12B or smaller: loading a 35B model knocked the Mac offline."
  type        = string
  default     = "qwen3-vl:8b-instruct"
}

variable "calibre_library_path" {
  description = "Host path to the Calibre library directory (contains metadata.db and book subdirs)"
  type        = string

  validation {
    condition     = startswith(var.calibre_library_path, "/")
    error_message = "calibre_library_path must be an absolute host path."
  }
}

variable "pomodoro_image" {
  description = "Docker image for Bambii Focus at pomodoro.rainforest.tools (e.g. ghcr.io/rainforest-dev/bambii-focus:latest)"
  type        = string
  default     = "ghcr.io/rainforest-dev/bambii-focus:latest"
}

variable "pomodoro_vapid_public_key" {
  description = "Web Push VAPID public key for pomodoro; set in terraform.tfvars, empty turns push off"
  type        = string
  default     = ""
}

variable "pomodoro_vapid_private_key" {
  description = "Web Push VAPID private key for pomodoro; set in terraform.tfvars"
  type        = string
  default     = ""
  sensitive   = true
}

variable "library_hall_image" {
  description = "Docker image for library-hall (e.g. ghcr.io/rainforest-dev/library-hall:latest)"
  type        = string
  default     = "ghcr.io/rainforest-dev/library-hall:latest"
}

variable "rss_manager_image" {
  description = "Docker image for rss-manager, published as reading-room (e.g. ghcr.io/rainforest-dev/reading-room:latest)"
  type        = string
  default     = "ghcr.io/rainforest-dev/reading-room:latest"
}

variable "vault_registry_path" {
  description = "Host path to the Obsidian vault folder containing RSS registry markdown files (mounted read-only at /vault)"
  type        = string
  default     = "/Users/rainforest/Library/Mobile Documents/iCloud~md~obsidian/Documents/rainforest-obsidian/_system"
}

variable "kb_wiki_pages_path" {
  description = "Host path to the vault's notes/wiki/pages, mounted read-only for the reading room's /kb; empty leaves the wiki unmounted"
  type        = string
  default     = "/Users/rainforest/Library/Mobile Documents/iCloud~md~obsidian/Documents/rainforest-obsidian/notes/wiki/pages"
}

variable "kb_readwise_path" {
  description = "Host path to the vault's readwise folder, mounted read-only for the reading room's /kb; empty leaves Readwise unmounted"
  type        = string
  default     = "/Users/rainforest/Library/Mobile Documents/iCloud~md~obsidian/Documents/rainforest-obsidian/readwise"
}

variable "enable_agentmem" {
  description = "Deploy Hindsight (shared agent memory) with the personal and shared banks, their MCP hosts agentmem-<bank>-mcp.<domain> and the control plane at agentmem.<domain>"
  type        = bool
  default     = false
}

variable "hindsight_llm_api_key" {
  description = "Hindsight's LLM credential. For the default claude-code provider: the token `claude setup-token` prints. Set in terraform.tfvars, never commit it"
  type        = string
  default     = ""
  sensitive   = true
}

variable "enable_personal_memories" {
  description = "Deploy the personal-memories album"
  type        = bool
  default     = false
}

variable "enable_n8n_mcp" {
  description = "Expose n8n's instance-level MCP server at n8n-mcp.<domain> through the OAuth Worker"
  type        = bool
  default     = false
}

variable "n8n_encryption_key" {
  description = "n8n N8N_ENCRYPTION_KEY, which encrypts the credentials n8n stores; set in terraform.tfvars. Changing it makes every saved credential unreadable"
  type        = string
  sensitive   = true

  validation {
    condition     = length(var.n8n_encryption_key) > 0
    error_message = "n8n_encryption_key must be set in terraform.tfvars (use the value n8n already uses)."
  }
}

variable "n8n_mcp_token" {
  description = "n8n MCP access token (n8n → Settings → Instance-level MCP); set in terraform.tfvars, never commit it"
  type        = string
  default     = ""
  sensitive   = true
}

variable "personal_memories_image" {
  description = "Docker image for personal-memories (e.g. ghcr.io/rainforest-dev/personal-memories:latest)"
  type        = string
  default     = "ghcr.io/rainforest-dev/personal-memories:latest"
}

variable "memories_data_dir" {
  description = "Host path to the memories data directory (line/, slack/, photos/, timeline.json)"
  type        = string
  default     = "/Users/rainforest/.local/share/memories"
}

variable "memories_photos_library_path" {
  description = "Host path to the macOS Photos library that timeline.json media paths point into"
  type        = string
  default     = "/Users/rainforest/Pictures/Photos Library.photoslibrary"
}

variable "memories_notes_dir" {
  description = "Host path to the Obsidian vault folder that holds the album's day notes (mounted read-write)"
  type        = string
  default     = "/Users/rainforest/Library/Mobile Documents/iCloud~md~obsidian/Documents/rainforest-obsidian/notes/personal/memories"
}

variable "enable_memories_next" {
  description = "Run the Inside Out review build of the album at memories-next.<domain>, beside the live one"
  type        = bool
  default     = false
}

variable "memories_next_image" {
  description = "Locally built image of the Inside Out variant; the module never pulls it"
  type        = string
  default     = "personal-memories:inside-out"
}

variable "memories_next_v2_dir" {
  description = "Host path for the review build's writable data (orbs.json); the album's own data stays read-only"
  type        = string
  default     = "/Users/rainforest/.local/share/memories-v2"
}

variable "memories_next_identities" {
  description = "email=personId pairs for the review build; set in terraform.tfvars, never commit it"
  type        = string
  default     = ""
  sensitive   = true
}

variable "memories_next_allowed_emails" {
  description = "Exactly the two emails the memories-next Access policy admits; set in terraform.tfvars"
  type        = list(string)
  default     = []
  sensitive   = true

  validation {
    condition     = length(var.memories_next_allowed_emails) == 0 || length(var.memories_next_allowed_emails) == 2
    error_message = "memories_next_allowed_emails must list exactly two emails."
  }
}

variable "enable_hermes_backup" {
  description = "Install the launchd agent that zips Hermes Agent's config and data to the T7 nightly"
  type        = bool
  default     = false
}

variable "enable_memories_auto_import" {
  description = "Install the launchd agent that imports LINE drops and Photos into the memories data directory"
  type        = bool
  default     = false
}

variable "memories_runner_ref" {
  description = "rainforest-monorepo commit SHA the auto-import runner checks out"
  type        = string
  default     = null
}

variable "memories_photos_from" {
  description = "First day of the nightly Photos export window (YYYY-MM-DD)"
  type        = string
  default     = "2025-05-01"
}

variable "memories_owner_names" {
  description = "Comma-separated author names that are the album's owner; set in terraform.tfvars"
  type        = string
  default     = ""
}

# grafana_mcp_version / grafana_mcp_api_key removed with the standalone grafana-mcp
# module. Grafana MCP is now part of the Docker MCP Gateway: its image is pinned by the
# Docker catalog digest, and its Viewer token lives in Docker Desktop's Keychain
# (docker mcp secret set grafana.api_key), not in Terraform.

variable "rpi_grafana_port" {
  description = "RPi Grafana NodePort"
  type        = number
  default     = 30080
}

variable "macos_username" {
  description = "macOS username — used for LaunchAgents plist paths"
  type        = string
  default     = "rainforest"
}

variable "grafana_alloy_version" {
  description = "Grafana Alloy Docker image version"
  type        = string
  default     = "v1.21.3"
}

variable "rpi_prometheus_url" {
  description = "RPi Prometheus remote_write URL for Alloy push"
  type        = string
  default     = "http://raspberrypi-5.local:30090/api/v1/write"
}

variable "rpi_loki_url" {
  description = "RPi Loki push URL for Alloy"
  type        = string
  default     = "http://raspberrypi-5.local:30100/loki/api/v1/push"
}

variable "alloy_kubeconfig_path" {
  description = "Absolute path to kubeconfig for Alloy K8s pod log discovery"
  type        = string
  default     = "/Users/rainforest/.kube/config"
}

# Image Version Pinning
variable "cloudflared_version" {
  description = "cloudflared Docker image version"
  type        = string
  default     = "2026.10.4"
}

variable "synology_drive_path" {
  description = "Path to Synology Drive sync folder for Velero backups (empty = disabled)"
  type        = string
  default     = ""
}

variable "enable_tbot_agent" {
  description = "Run Teleport Machine ID (tbot) under launchd for agent sessions, limited to the Tainan NAS (modules/tbot-agent)"
  type        = bool
  default     = false
}

variable "enable_asr_mlx" {
  description = "Run Qwen3-ASR on the host with MLX behind llama-swap and make it whisper's default model"
  type        = bool
  default     = false
}

variable "enable_windows_monitoring" {
  description = "Install Grafana Alloy on the Windows PC. The PC must be awake during apply"
  type        = bool
  default     = false
}

variable "windows_ssh_host" {
  description = "SSH host of the Windows PC, as named in ~/.ssh/config"
  type        = string
  default     = "rainforest-windows"
}

variable "windows_alloy_version" {
  description = "Grafana Alloy release installed on the Windows PC"
  type        = string
  default     = "v1.21.3"
}

variable "windows_alloy_sha256" {
  description = "SHA-256 of alloy-installer-windows-amd64.exe for windows_alloy_version"
  type        = string
  default     = "27bab9715c5388b08d41659c2989b164c7efa20108717280a0f4dd9f69a41976"
}

variable "windows_comfyui_log_path" {
  description = "ComfyUI log file on the Windows PC, with forward slashes"
  type        = string
  default     = "C:/Users/rainf/ComfyUI/logs/err.log"
}

variable "enable_windows_gpu_services" {
  description = "Run ComfyUI, Ollama and GPU Whisper on the Windows PC. The PC must be awake during apply"
  type        = bool
  default     = false
}

variable "windows_ollama_version" {
  description = "Ollama release installed on the Windows PC"
  type        = string
  default     = "v0.40.13"
}

variable "windows_ollama_sha256" {
  description = "SHA-256 of OllamaSetup.exe for windows_ollama_version"
  type        = string
  default     = "9e3c76e54e7184c68e88a2378b909bf59bbe454f83c076cb4f4a717e946ae719"
}

variable "windows_ollama_model" {
  description = "Model pulled on the Windows PC. The RTX 5070 has 12 GB of VRAM"
  type        = string
  default     = "qwen3:14b"
}

variable "windows_whisper_model" {
  description = "Default faster-whisper model on the Windows PC"
  type        = string
  default     = "large-v3-turbo"
}

variable "windows_comfyui_dir" {
  description = "ComfyUI install directory on the Windows PC"
  type        = string
  default     = "C:\\Users\\rainf\\ComfyUI"
}

variable "enable_comfyui_adapter" {
  description = "Enable the ComfyUI OpenAI-compatible image generation adapter"
  type        = bool
  default     = false
}

variable "enable_vercel_board" {
  description = "Run the self-hosted Vercel Board (vb serve) in Docker, with its inspector at board.<domain> behind its own tunnel and Access app"
  type        = bool
  default     = false
}

variable "vercel_board_user" {
  description = "Handle the board gives its owner, local:user:<handle>"
  type        = string
  default     = "owner"
}

variable "vercel_board_allowed_emails" {
  description = "The one personal email Cloudflare Access lets into board.<domain>; whoever passes acts as the board owner"
  type        = list(string)
  default     = []
}

variable "vercel_board_tailscale_host" {
  description = "Full tailnet name for the board's own Tailscale machine (<name>.<tailnet>.ts.net). Set, other tailnet devices can reach the board API there; empty keeps it on 127.0.0.1:4100 only"
  type        = string
  default     = ""
}

variable "enable_vercel_board_responder" {
  description = "Let Claude on the Mac mini answer the company agents' questions on the board by itself (modules/vercel-board/README.md, Responder). Needs vercel_board_tailscale_host"
  type        = bool
  default     = false
}

variable "vercel_board_responder_claude_token" {
  description = "Token `claude setup-token` prints, for the board responder. Set in terraform.tfvars, never commit it"
  type        = string
  default     = ""
  sensitive   = true
}

variable "comfyui_host" {
  description = "ComfyUI backend URL. Default: Mac Mini native install. Override with PC LAN IP for GPU mode."
  type        = string
  default     = "http://host.docker.internal:8000"
}

variable "image_gen_api_key" {
  description = "API key for the image-gen adapter. Empty = no auth (internal use only)."
  type        = string
  default     = ""
  sensitive   = true
}


variable "inbox_host_path" {
  description = "Shared iCloud inbox (one subfolder per target: bujo/, voice/, memories/); ~ is expanded on the host running Terraform"
  type        = string
  default     = "~/Library/Mobile Documents/com~apple~CloudDocs/Inbox"
}

variable "readwise_token" {
  description = "Readwise access token for calibre's Send EPUB to Readwise Books; set in terraform.tfvars, never commit it"
  type        = string
  default     = ""
  sensitive   = true
}
