variable "project_name" {
  description = "Project name used for resource naming"
  type        = string
  default     = "homelab"
}

variable "environment" {
  description = "Environment label"
  type        = string
  default     = "dev"
}

variable "docker_host" {
  description = "Docker daemon the provider manages; the pre-replace pull targets the same daemon"
  type        = string
  default     = "unix:///var/run/docker.sock"
}

variable "image" {
  description = "Hindsight image, repo:tag (full image: API on 8888, control plane on 9999, local embedder and reranker)"
  type        = string
  default     = "ghcr.io/vectorize-io/hindsight:1.3.2"

  validation {
    condition     = can(regex("^[^@]+:[^:/@]+$", var.image))
    error_message = "image must be \"repo:tag\"; the module resolves and pins the digest itself."
  }
}

variable "db_image" {
  description = "PostgreSQL with pgvector, repo:tag (the pgvector project's image on the Docker Official postgres base)"
  type        = string
  default     = "pgvector/pgvector:pg18"

  validation {
    condition     = can(regex("^[^@]+:[^:/@]+$", var.db_image))
    error_message = "db_image must be \"repo:tag\"; the module resolves and pins the digest itself."
  }
}

variable "api_port" {
  description = "Host port for the Hindsight API and its MCP endpoints (/mcp/<bank>/)"
  type        = number
  default     = 8888
}

variable "ui_port" {
  description = "Host port for the Hindsight control plane (web UI)"
  type        = number
  default     = 9999
}

variable "bind_ip" {
  description = "Host address both ports bind to; 127.0.0.1 keeps them off the LAN while cloudflared and Hermes on this Mac still reach them"
  type        = string
  default     = "127.0.0.1"
}

variable "memory_limit" {
  description = "Memory limit of the API container. Upstream: 1.5 GB minimum, 2 GB recommended for the full image (local embedder and reranker)"
  type        = string
  default     = "2Gi"
}

variable "db_memory_limit" {
  description = "Memory limit of the PostgreSQL container. Upstream: 512 MB minimum, 1 GB recommended"
  type        = string
  default     = "1Gi"
}

variable "api_key" {
  description = "Bearer key the API and every MCP endpoint require (built-in ApiKeyTenantExtension). The OAuth Worker, the control plane and Hermes send it"
  type        = string
  sensitive   = true
}

variable "db_password" {
  description = "PostgreSQL password; read only at the first start on an empty volume, so never replace it"
  type        = string
  sensitive   = true
}

variable "llm_provider" {
  description = "HINDSIGHT_API_LLM_PROVIDER for retain (fact extraction), consolidation and reflect"
  type        = string
  default     = "claude-code"
}

variable "llm_model" {
  description = "HINDSIGHT_API_LLM_MODEL; a small model is enough for fact extraction"
  type        = string
  default     = "claude-haiku-5-5"
}

variable "llm_api_key" {
  description = "HINDSIGHT_API_LLM_API_KEY. For claude-code: the token `claude setup-token` prints (sk-ant-oat01-...), which the container's bundled CLI uses as CLAUDE_CODE_OAUTH_TOKEN"
  type        = string
  default     = ""
  sensitive   = true

  validation {
    condition     = var.llm_api_key != "" || !contains(["claude-code", "anthropic", "openai"], var.llm_provider)
    error_message = "llm_api_key is required for this provider (for claude-code: run `claude setup-token` and put the token in terraform.tfvars as hindsight_llm_api_key)."
  }
}

variable "timezone" {
  description = "IANA zone for memory times the LLM sees and writes"
  type        = string
  default     = "Asia/Taipei"
}

variable "banks" {
  description = "Memory banks to create and configure, keyed by bank id. retain_mission steers fact extraction; mcp_enabled_tools is the bank's MCP tool allowlist (Hindsight refuses any other tool); mcp_server_instructions is sent to every MCP client of the bank"
  type = map(object({
    retain_mission          = string
    observations_mission    = optional(string)
    mcp_server_instructions = string
    mcp_enabled_tools       = list(string)
  }))
}
