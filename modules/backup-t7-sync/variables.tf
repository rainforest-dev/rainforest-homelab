variable "namespace" {
  type    = string
  default = "homelab"
}

variable "schedule" {
  description = "Cron for the sync, in UTC. 03:45 UTC = 11:45 in Taiwan, after the Mac (19:30 UTC) and Pi (03:00 UTC) backups have uploaded."
  type        = string
  default     = "45 3 * * *"
}

variable "rclone_image" {
  description = "rclone image (multi-arch, has a shell). minio/mc is no longer maintained."
  type        = string
  default     = "rclone/rclone:1.76.0"
}

variable "s3_url" {
  description = "In-cluster S3 endpoint of Garage (no Cloudflare, no host networking)"
  type        = string
}

variable "s3_region" {
  description = "Region the S3 server requires. Garage rejects anything but its own."
  type        = string
  default     = "garage"
}

variable "s3_access_key" {
  type = string
}

variable "s3_secret_key" {
  type      = string
  sensitive = true
}

variable "buckets" {
  description = "Buckets to mirror, listed explicitly so a bucket that vanishes is an error, not a silent skip."
  type        = list(string)
  default     = ["default", "velero", "pi5-docker-backup", "mac-docker-backup"]
}

variable "max_delete" {
  description = "Most files one run may delete from the T7 copy of a bucket. Daily retention removes a few archives and one Velero backup (about ten objects); far more than that means the source lost data."
  type        = number
  default     = 100
}

variable "t7_path" {
  description = "Destination on the Samsung T7. Synology Drive Client backs this folder up to the NAS."
  type        = string
}
