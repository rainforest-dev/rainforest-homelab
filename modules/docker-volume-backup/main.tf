# Nightly backup of Mac Mini stateful data → Garage (on this Mac) → T7 mirror → Synology.
# Mirrors the Pi's offen/docker-volume-backup module, retargeted with AWS_S3_PATH=mac and
# the Mac's own volumes. Backs up the non-regenerable app volumes plus the Postgres logical
# dump directory produced by the postgres-backup CronJob — so one tool ships both.
#
# Deliberately EXCLUDED: homelab-whisper-models (re-downloaded on demand). Add it here if
# that changes.

resource "docker_image" "backup" {
  name = "offen/docker-volume-backup:${var.image_version}"
}

resource "docker_container" "backup" {
  image = docker_image.backup.image_id
  name  = "homelab-docker-volume-backup"

  # "always", not "unless-stopped": Docker Desktop stops containers through the API on backend
  # restart, which marks them stopped, and "unless-stopped" then leaves them down for good.
  # That silently disabled the Mac backup for 14 days on 2026-08-06.
  restart = "always"

  env = [
    "BACKUP_CRON_EXPRESSION=${var.backup_schedule}",
    # offen sends no region setting, and Garage accepted its uploads without one (tested
    # 2026-12-04 with this image version against :9002).
    "AWS_S3_BUCKET_NAME=${var.s3_bucket}",
    "AWS_ACCESS_KEY_ID=${var.s3_access_key}",
    "AWS_SECRET_ACCESS_KEY=${var.s3_secret_key}",
    "AWS_ENDPOINT=${var.s3_endpoint}",
    "AWS_ENDPOINT_PROTO=http",
    "AWS_S3_FORCE_PATH_STYLE=true",
    "AWS_S3_PATH=mac",
    "BACKUP_RETENTION_DAYS=${var.retention_days}",
    "BACKUP_PRUNING_PREFIX=backup-",
    "BACKUP_STOP_DURING_BACKUP_LABEL=docker-volume-backup.stop-during-backup",
    "BACKUP_FILENAME=backup-%Y%m%d-%H%M%S.tar.gz",
  ]

  # Docker socket — offen needs it to honour stop-during-backup labels.
  volumes {
    host_path      = "/var/run/docker.sock"
    container_path = "/var/run/docker.sock"
    read_only      = true
  }

  # Non-regenerable app volumes (read-only).
  volumes {
    volume_name    = "homelab-personal-calibre-app-data"
    container_path = "/backup/personal-calibre"
    read_only      = true
  }
  volumes {
    volume_name    = "homelab-rss-manager-app-data"
    container_path = "/backup/rss-manager"
    read_only      = true
  }
  # Notebook DB, page images and OCR text, split out of calibre's volume in 2026-10 and not
  # backed up since.
  volumes {
    volume_name    = "homelab-personal-notebook-data"
    container_path = "/backup/personal-notebook"
    read_only      = true
  }

  # Volumes and host directories of apps that are enabled or not per tfvars (pomodoro,
  # memories), passed in by the root module.
  dynamic "volumes" {
    for_each = var.extra_volumes
    content {
      volume_name    = volumes.value
      container_path = "/backup/${volumes.key}"
      read_only      = true
    }
  }
  dynamic "volumes" {
    for_each = var.extra_host_paths
    content {
      host_path      = volumes.value
      container_path = "/backup/${volumes.key}"
      read_only      = true
    }
  }

  # Postgres logical dumps (all n8n/flowise data) produced by the postgres-backup CronJob.
  volumes {
    host_path      = var.postgres_dump_host_path
    container_path = "/backup/postgres"
    read_only      = true
  }
}
