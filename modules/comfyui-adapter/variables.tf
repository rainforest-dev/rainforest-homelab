variable "project_name" {
  description = "Project name for resource naming"
  type        = string
}

variable "environment" {
  description = "Environment name"
  type        = string
}

variable "comfyui_host" {
  description = "ComfyUI backend URL. Use host.docker.internal for Mac Mini, or PC LAN IP."
  type        = string
  default     = "http://host.docker.internal:8000"
}

variable "api_key" {
  description = "Bearer token required on Authorization header. Empty = no auth."
  type        = string
  default     = ""
  sensitive   = true
}

variable "external_port" {
  description = "Host port the adapter listens on"
  type        = number
  default     = 7860
}

variable "image_tag" {
  description = "Docker image tag"
  type        = string
  default     = "latest"
}

variable "domain_suffix" {
  description = "Domain suffix for external access URL output"
  type        = string
  default     = ""
}

variable "timeout_seconds" {
  description = "Seconds before the adapter gives up waiting for ComfyUI to finish a generation. Increase if cold model loads take longer than the default."
  type        = number
  default     = 600 # 10 min — covers cold GGUF load (~2min) + 4-step inference
}

variable "bind_ip" {
  description = "Host address the published port binds to; 127.0.0.1 keeps it off the LAN while cloudflared and other containers still reach it through host.docker.internal"
  type        = string
  default     = "127.0.0.1"
}
