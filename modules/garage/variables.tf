variable "project_name" {
  type    = string
  default = "homelab"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "docker_host" {
  description = "Docker daemon the local-exec bootstrap talks to (same as the provider)"
  type        = string
}

variable "image" {
  description = "Garage image. A fixed tag; the module resolves it to a digest at plan time."
  type        = string
  default     = "dxflrs/garage:v2.6.0"
}

variable "storage_path" {
  description = "Host directory for Garage. meta/ and data/ live under it, on the T7, so neither a Docker Desktop reset nor a VM engine switch loses them."
  type        = string
}

variable "s3_port" {
  description = "Host port for the S3 API. 9002 while MinIO still holds 9000; moves to 9000 at cutover."
  type        = number
  default     = 9002
}

variable "s3_bind_ip" {
  description = "Host address for the S3 API. 0.0.0.0 because the Pi's Velero and docker-volume-backup reach it over the LAN, as they do MinIO today."
  type        = string
  default     = "0.0.0.0"
}

variable "admin_port" {
  description = "Host port for the admin API and /metrics, on loopback only"
  type        = number
  default     = 3903
}

variable "memory_mb" {
  type    = number
  default = 512
}

variable "buckets" {
  description = "Buckets guaranteed to exist after every apply, each readable and writable by the shared key"
  type        = list(string)
  default     = ["default", "velero", "pi5-docker-backup", "mac-docker-backup"]
}
