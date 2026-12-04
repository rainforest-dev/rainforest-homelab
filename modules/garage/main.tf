# Garage: single-node S3 object storage that replaces MinIO (community MinIO is no longer
# maintained, and minio/mc with it).
#
# Unlike MinIO, whose data sat on a PVC inside the Docker Desktop VM, Garage keeps both its
# metadata and its blocks on the T7 (var.storage_path). A Docker Desktop reset or a switch to
# the Docker VMM engine therefore leaves the backups where they are.
#
# Metadata uses SQLite, not Garage's default LMDB: LMDB is prone to corruption after an unclean
# shutdown, and with one node there is no peer to rebuild it from. Garage also snapshots the
# metadata every 6 hours into meta/snapshots.

locals {
  image_repository = regex("^(.*):[^:/]+$", var.image)[0]
  container_name   = "${var.project_name}-garage"
  region           = "garage"
}

# Garage key ids are "GK" + 24 hex characters; secrets are 64 hex characters.
resource "random_id" "access_key" {
  byte_length = 12
}

resource "random_id" "secret_key" {
  byte_length = 32
}

resource "random_id" "rpc_secret" {
  byte_length = 32
}

resource "random_password" "admin_token" {
  length  = 48
  special = false
}

resource "random_password" "metrics_token" {
  length  = 48
  special = false
}

locals {
  access_key_id = "GK${random_id.access_key.hex}"
  secret_key    = random_id.secret_key.hex

  config = <<-TOML
    metadata_dir = "/var/lib/garage/meta"
    data_dir     = "/var/lib/garage/data"
    db_engine    = "sqlite"
    metadata_fsync = true
    metadata_auto_snapshot_interval = "6h"

    replication_factor = 1

    rpc_bind_addr   = "[::]:3901"
    rpc_public_addr = "127.0.0.1:3901"
    rpc_secret      = "${random_id.rpc_secret.hex}"

    [s3_api]
    s3_region     = "${local.region}"
    api_bind_addr = "[::]:3900"

    [admin]
    api_bind_addr = "[::]:3903"
    admin_token   = "${random_password.admin_token.result}"
    metrics_token = "${random_password.metrics_token.result}"
  TOML
}

data "docker_registry_image" "garage" {
  name = var.image
}

resource "docker_image" "garage" {
  name         = "${local.image_repository}@${data.docker_registry_image.garage.sha256_digest}"
  keep_locally = true
}

resource "docker_container" "garage" {
  image   = docker_image.garage.image_id
  name    = local.container_name
  restart = "always"

  # --single-node creates and applies a one-node layout on first start, so no
  # `garage layout assign/apply` step is needed.
  command = ["/garage", "server", "--single-node"]

  memory      = var.memory_mb
  memory_swap = -1

  upload {
    file    = "/etc/garage.toml"
    content = local.config
  }

  ports {
    internal = 3900
    external = var.s3_port
    ip       = var.s3_bind_ip
  }

  ports {
    internal = 3903
    external = var.admin_port
    ip       = "127.0.0.1"
  }

  volumes {
    container_path = "/var/lib/garage/meta"
    host_path      = "${var.storage_path}/meta"
  }

  volumes {
    container_path = "/var/lib/garage/data"
    host_path      = "${var.storage_path}/data"
  }

  healthcheck {
    test     = ["CMD", "/garage", "status"]
    interval = "30s"
    timeout  = "10s"
    retries  = 3
  }

  labels {
    label = "project"
    value = var.project_name
  }
  labels {
    label = "environment"
    value = var.environment
  }
  labels {
    label = "service"
    value = "garage"
  }
}

# Creates the shared key and the buckets, and grants the key read/write on each. Every step is
# idempotent, and it re-runs when the container is replaced or the bucket list changes, so a
# rebuilt Garage heals itself (the lesson of the 2026-07 MinIO outage, where a reinstall dropped
# buckets and every nightly upload failed with NoSuchBucket for days).
resource "null_resource" "bootstrap" {
  triggers = {
    container = docker_container.garage.id
    buckets   = join(",", var.buckets)
    key       = local.access_key_id
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    environment = {
      DOCKER_HOST = var.docker_host
      C           = local.container_name
      KEY_ID      = local.access_key_id
      KEY_SECRET  = local.secret_key
      BUCKETS     = join(" ", var.buckets)
    }
    command = <<-BASH
      set -euo pipefail
      g() { docker exec "$C" /garage "$@"; }
      for i in $(seq 1 30); do g status >/dev/null 2>&1 && break; sleep 2; done
      # --single-node applies the layout at startup; wait until the node has a role.
      for i in $(seq 1 30); do
        s=$(g status 2>/dev/null) && ! grep -q 'NO ROLE ASSIGNED' <<<"$s" && break
        sleep 2
      done
      g key info "$KEY_ID" >/dev/null 2>&1 || g key import --yes -n homelab "$KEY_ID" "$KEY_SECRET"
      for b in $BUCKETS; do
        g bucket info "$b" >/dev/null 2>&1 || g bucket create "$b"
        g bucket allow --read --write --owner "$b" --key "$KEY_ID" >/dev/null
      done
      g bucket list
    BASH
  }
}
