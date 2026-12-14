variable "image_version" {
  description = "offen/docker-volume-backup image tag"
  type        = string
  default     = "v2.43.0"
}

variable "backup_schedule" {
  description = "Cron for the backup run. 03:30 = after the Pi (03:00) and the pg_dump CronJob (03:15)."
  type        = string
  default     = "30 3 * * *"
}

variable "retention_days" {
  description = "Prune archives older than this many days"
  type        = number
  default     = 14
}

variable "s3_bucket" {
  description = "Bucket for Mac backups (created by the garage module)"
  type        = string
  default     = "mac-docker-backup"
}

variable "s3_endpoint" {
  description = "S3 endpoint (host:port, no scheme) reachable from a Mac Docker container"
  type        = string
}

variable "s3_access_key" {
  type      = string
  sensitive = true
}

variable "s3_secret_key" {
  type      = string
  sensitive = true
}

variable "postgres_dump_host_path" {
  description = "Host dir where the pg_dumpall CronJob writes; mounted read-only and shipped with the volumes"
  type        = string
}

variable "extra_volumes" {
  description = "More Docker volumes to back up, keyed by the folder name they get in the archive"
  type        = map(string)
  default     = {}
}
