output "host" {
  description = "Service hostname inside the cluster"
  value       = "${kubernetes_service.postgres.metadata[0].name}.${var.namespace}.svc.cluster.local"

  # Clients (n8n, the database job, the nightly dump) take this as their host, so they wait
  # for the database itself, not only for its Service.
  depends_on = [kubernetes_stateful_set_v1.postgres]
}

output "service_name" {
  description = "Service name"
  value       = kubernetes_service.postgres.metadata[0].name
}

output "pod_name" {
  description = "Name of the only pod"
  value       = "${kubernetes_stateful_set_v1.postgres.metadata[0].name}-0"
}
