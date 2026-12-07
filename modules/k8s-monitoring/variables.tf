variable "namespace" {
  type    = string
  default = "homelab"
}

variable "release_name" {
  type    = string
  default = "homelab-k8s-monitoring"
}

variable "chart_version" {
  description = "Grafana k8s-monitoring chart (https://grafana.github.io/helm-charts)"
  type        = string
  default     = "4.6.2"
}

variable "cluster_name" {
  description = "Value of the cluster label on every series"
  type        = string
  default     = "rainforest-mini"
}

variable "prometheus_remote_write_url" {
  description = "Prometheus remote_write URL, reached from a pod (use an IP: pods cannot resolve .local)"
  type        = string
}
