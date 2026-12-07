output "release_name" {
  value = helm_release.garage.name
}

output "s3_region" {
  description = "Region clients must send"
  value       = "garage"
}

output "s3_port" {
  value = var.s3_port
}

output "s3_endpoint" {
  description = "In-cluster S3 endpoint"
  value       = "http://${var.release_name}.${var.namespace}.svc.cluster.local:${var.s3_port}"
}

output "access_key" {
  description = "Key id shared by every backup client (GK + 24 hex)"
  value       = local.access_key_id
}

output "secret_key" {
  value     = local.secret_key
  sensitive = true
}
