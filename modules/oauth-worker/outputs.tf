output "worker_name" {
  description = "Name of the OAuth Worker"
  value       = cloudflare_workers_script.oauth_gateway.script_name
}

output "worker_url" {
  description = "URL of the OAuth Worker"
  value       = "https://docker-mcp.${var.domain_suffix}"
}

output "custom_domain" {
  description = "Custom domain hostname"
  value       = cloudflare_workers_custom_domain.this["oauth_gateway"].hostname
}
