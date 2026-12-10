variable "namespace" {
  type    = string
  default = "homelab"
}

variable "release_name" {
  type    = string
  default = "homelab-garage"
}

variable "chart_version" {
  description = "Official Garage chart (https://garagehq.deuxfleurs.fr/_helm). 0.10.7 ships Garage v2.6.0."
  type        = string
  default     = "0.10.7"
}

variable "kube_context" {
  description = "kubectl context the bootstrap uses, same as the providers"
  type        = string
}

variable "kubeconfig_path" {
  type = string
}

variable "storage_path" {
  description = "Host directory for Garage. meta/ and data/ live under it, on the T7, so neither a Docker Desktop reset nor a VM engine switch loses them."
  type        = string
}

variable "s3_port" {
  description = "Host port of the S3 API (LoadBalancer). 9002, kept after the cutover: clients change key and region anyway, and MinIO holds 9000 until it is removed."
  type        = number
  default     = 9002
}

variable "memory_limit" {
  type    = string
  default = "512Mi"
}

variable "buckets" {
  description = "Buckets guaranteed to exist after every apply, each readable and writable by the shared key"
  type        = list(string)
  default     = ["default", "velero", "pi5-docker-backup", "mac-docker-backup"]
}
