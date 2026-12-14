output "api_url" {
  description = "API base URL on this Mac (Hermes local_external points here)"
  value       = "http://127.0.0.1:${var.api_port}"
}

output "tunnel_service_url" {
  description = "API as cloudflared reaches it"
  value       = "http://host.docker.internal:${var.api_port}"
}

output "ui_tunnel_service_url" {
  description = "Control plane as cloudflared reaches it"
  value       = "http://host.docker.internal:${var.ui_port}"
}

output "bank_ids" {
  description = "Banks this module created"
  # From the bank resources, so routes to a bank wait until its tool allowlist is set.
  value = keys(terraform_data.bank)
}

output "db_volume_name" {
  description = "Docker volume holding the PostgreSQL data (backed up by docker-volume-backup)"
  value       = docker_volume.db.name
}
