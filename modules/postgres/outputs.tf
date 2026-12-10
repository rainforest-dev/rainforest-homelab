output "host" {
  description = "Service hostname inside the cluster"
  value       = "${kubernetes_service.postgres.metadata[0].name}.${var.namespace}.svc.cluster.local"
}

output "service_name" {
  description = "Service name"
  value       = kubernetes_service.postgres.metadata[0].name
}

output "pod_name" {
  description = "Name of the only pod"
  value       = "${kubernetes_stateful_set_v1.postgres.metadata[0].name}-0"
}
