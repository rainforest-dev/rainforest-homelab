variable "project_name" {
  description = "Project name for resource naming"
  type        = string
}

variable "environment" {
  description = "Environment name"
  type        = string
}

variable "api_port" {
  description = "Port of the board API, inside the container and on the host's loopback; its local URL is http://127.0.0.1:<port>/api/board"
  type        = number
  default     = 4100
}

variable "memory_limit" {
  description = "Memory limit for the board container (e.g. 256Mi, 1Gi)"
  type        = string
  default     = "512Mi"
}

variable "board_user" {
  description = "OS user the board runs as inside the container; the board names its owner local:user:<board_user>"
  type        = string
  default     = "owner"

  validation {
    condition     = can(regex("^[a-z][a-z0-9_-]{0,31}$", var.board_user))
    error_message = "board_user must be a lowercase POSIX user name."
  }
}

variable "token_dir" {
  description = "Absolute host directory the board signs its owner token into, so vb on the host finds it (~/.config/board/local)"
  type        = string
}

variable "hostname" {
  description = "Subdomain the inspector is published on"
  type        = string
  default     = "board"
}

variable "domain_suffix" {
  description = "Cloudflare zone the hostname lives in"
  type        = string
}

variable "cloudflare_account_id" {
  description = "Cloudflare account that owns the board's tunnel"
  type        = string
  sensitive   = true
}

variable "cloudflare_team_name" {
  description = "Zero Trust team name (<team>.cloudflareaccess.com) whose Access tokens cloudflared accepts"
  type        = string

  validation {
    condition     = var.cloudflare_team_name != ""
    error_message = "cloudflare_team_name must be set; cloudflared checks the Access token against it."
  }
}

variable "session_duration" {
  description = "How long an Access login to the inspector lasts"
  type        = string
  default     = "8h"
}

variable "allowed_emails" {
  description = "The one email Access lets through; whoever passes acts as the board owner"
  type        = list(string)

  validation {
    condition     = length(var.allowed_emails) == 1
    error_message = "allowed_emails takes exactly one address, the owner's personal one; the inspector acts as the owner for everyone Access lets in."
  }
}

variable "cloudflared_version" {
  description = "cloudflared image tag"
  type        = string
}

variable "tailscale_host" {
  description = "Full tailnet name of the board's own machine (<name>.<tailnet>.ts.net). Set, the API is served there as well as on the host's loopback; empty turns it off"
  type        = string
  default     = ""

  validation {
    condition     = var.tailscale_host == "" || can(regex("^[a-z0-9][a-z0-9-]*\\.[a-z0-9-]+\\.ts\\.net$", var.tailscale_host))
    error_message = "tailscale_host must be a full lowercase name such as board.<tailnet>.ts.net, without https://."
  }
}

variable "tailscale_version" {
  description = "tailscale/tailscale image tag"
  type        = string
  default     = "v1.106.6"
}

variable "responder_enabled" {
  description = "Run the responder: a container that answers the company agents' questions in bridge/ with Claude, without tools"
  type        = bool
  default     = false
}

variable "responder_claude_token" {
  description = "Token `claude setup-token` prints, for the responder's Claude"
  type        = string
  default     = ""
  sensitive   = true
}

variable "responder_card_dir" {
  description = "Absolute host directory holding card.md, the only thing the responder's Claude knows about the owner"
  type        = string
}

variable "timezone" {
  description = "Timezone the responder's daily limit resets in"
  type        = string
  default     = "Asia/Taipei"
}
