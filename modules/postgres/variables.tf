variable "project_name" {
  description = "Project name for resource naming"
  type        = string
  default     = "homelab"
}

variable "namespace" {
  description = "Kubernetes namespace"
  type        = string
  default     = "homelab"
}

variable "image" {
  description = "Docker Official Image tag. A new minor is a tag change; a new major needs a dump and restore into a new data_host_path."
  type        = string
  default     = "postgres:17.12-bookworm"
}

variable "data_host_path" {
  description = "Host directory for the data. Name it after the major version: a major upgrade gets a new directory."
  type        = string
}

variable "password_secret_name" {
  description = "Secret holding the superuser password, used once at initdb"
  type        = string
}

variable "password_secret_key" {
  description = "Key of the superuser password in that secret"
  type        = string
  default     = "postgres-password"
}

variable "storage_size" {
  description = "Size recorded on the PV and PVC. A hostPath volume does not enforce it."
  type        = string
  default     = "20Gi"
}

variable "cpu_limit" {
  description = "CPU limit in millicores"
  type        = number
  default     = 1000
}

variable "memory_limit" {
  description = "Memory limit in Mi"
  type        = number
  default     = 512
}

variable "timezone" {
  description = "Container timezone"
  type        = string
  default     = "UTC"
}
