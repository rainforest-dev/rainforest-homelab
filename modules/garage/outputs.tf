output "container_name" {
  value = docker_container.garage.name
}

output "s3_region" {
  description = "Region clients must send (Garage rejects us-east-1 unless redirected)"
  value       = local.region
}

output "s3_port" {
  value = var.s3_port
}

output "access_key" {
  description = "Key id shared by every backup client (GK + 24 hex)"
  value       = local.access_key_id
}

output "secret_key" {
  value     = local.secret_key
  sensitive = true
}

output "admin_token" {
  value     = random_password.admin_token.result
  sensitive = true
}

output "metrics_token" {
  value     = random_password.metrics_token.result
  sensitive = true
}
