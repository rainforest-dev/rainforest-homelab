variable "name" {
  description = "Name of the bot, its role and its join token in Teleport"
  type        = string
  default     = "agent-tainan"
}

variable "proxy_address" {
  description = "Teleport proxy host (also the cluster name), without port"
  type        = string
}

variable "namespace" {
  description = "Kubernetes namespace of the Teleport cluster"
  type        = string
}

variable "auth_deployment" {
  description = "Teleport auth Deployment; its distroless image runs tctl without a shell"
  type        = string
}

variable "logins" {
  description = "OS logins the bot may use on the nodes it can reach"
  type        = list(string)
  default     = ["rainforest"]
}

variable "node_labels" {
  description = "Only nodes with all of these labels are reachable by the bot"
  type        = map(string)
  default = {
    site = "tainan"
    role = "nas"
  }
}

variable "recovery_limit" {
  description = "Joins the bot may make with its keypair after its certificates expire (the first join counts as one). Raise it with tctl edit if the mini was off longer than an hour more often than this."
  type        = number
  default     = 5
}

variable "tbot_bin" {
  description = "tbot binary (Homebrew teleport)"
  type        = string
  default     = "/opt/homebrew/bin/tbot"
}
