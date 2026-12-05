# Nightly mirror of the Garage buckets onto the Samsung T7 as plain files, which Synology Drive
# Client then backs up to the NAS. This is what makes the backups genuinely offsite.
#
# Why a sync instead of letting Synology Drive copy Garage's own data directory:
#   - Garage stores content-addressed blocks plus a metadata database. A file-level copy of a
#     live store can capture torn writes, and it is useless without a working Garage to read it.
#   - Mirroring through the S3 API gives an object-consistent copy of ordinary files (tarballs,
#     Velero objects) that can be restored with nothing but a file browser.
#
# Safety: a bucket whose source lists nothing is skipped, and --max-delete caps how many files one
# run may remove, so a Garage fault can never propagate a wipe to the offsite copy (the 2026-07
# outage was buckets silently lost on a reinstall).

moved {
  from = kubernetes_cron_job_v1.minio_sync
  to   = kubernetes_cron_job_v1.sync
}

resource "kubernetes_secret_v1" "s3" {
  metadata {
    name      = "backup-t7-sync-s3"
    namespace = var.namespace
  }
  data = {
    access_key = var.s3_access_key
    secret_key = var.s3_secret_key
  }
}

resource "kubernetes_cron_job_v1" "sync" {
  metadata {
    name      = "backup-t7-sync"
    namespace = var.namespace
    labels    = { app = "backup-t7-sync" }
  }

  spec {
    schedule                      = var.schedule
    concurrency_policy            = "Forbid"
    successful_jobs_history_limit = 1
    failed_jobs_history_limit     = 3

    job_template {
      metadata { labels = { app = "backup-t7-sync" } }
      spec {
        backoff_limit = 2
        template {
          metadata { labels = { app = "backup-t7-sync" } }
          spec {
            restart_policy = "Never"

            container {
              name    = "rclone-sync"
              image   = var.rclone_image
              command = ["/bin/sh", "-c"]
              args = [
                <<-SH
                  set -u
                  rc=0
                  for b in ${join(" ", var.buckets)}; do
                    # A pipe would hide rclone's exit status, so list into a file first.
                    if ! rclone lsf --max-depth 1 "src:$b" > /tmp/ls 2> /tmp/err; then
                      echo "ERROR $b: cannot list the source: $(head -1 /tmp/err)"
                      rc=1
                      continue
                    fi
                    if [ ! -s /tmp/ls ]; then
                      echo "SKIP $b: source empty, refusing to mirror a wipe"
                      continue
                    fi
                    echo "SYNC $b"
                    # --modify-window: the T7 through Docker's file sharing keeps whole seconds and
                    # Garage keeps milliseconds, so without it every run re-copies every
                    # multipart object (no MD5 to fall back on), about 7 GiB a night.
                    rclone sync "src:$b" "/t7/$b" --modify-window 1s --max-delete ${var.max_delete} --stats-one-line -v || rc=1
                  done
                  echo "sync finished rc=$rc"
                  exit $rc
                SH
              ]

              # rclone reads a remote named "src" from these; no config file is written.
              env {
                name  = "RCLONE_CONFIG_SRC_TYPE"
                value = "s3"
              }
              env {
                name  = "RCLONE_CONFIG_SRC_PROVIDER"
                value = "Other"
              }
              env {
                name  = "RCLONE_CONFIG_SRC_ENDPOINT"
                value = var.s3_url
              }
              env {
                name  = "RCLONE_CONFIG_SRC_REGION"
                value = var.s3_region
              }
              env {
                name  = "RCLONE_CONFIG_SRC_FORCE_PATH_STYLE"
                value = "true"
              }
              env {
                name = "RCLONE_CONFIG_SRC_ACCESS_KEY_ID"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.s3.metadata[0].name
                    key  = "access_key"
                  }
                }
              }
              env {
                name = "RCLONE_CONFIG_SRC_SECRET_ACCESS_KEY"
                value_from {
                  secret_key_ref {
                    name = kubernetes_secret_v1.s3.metadata[0].name
                    key  = "secret_key"
                  }
                }
              }

              volume_mount {
                name       = "t7"
                mount_path = "/t7"
              }
            }

            volume {
              name = "t7"
              host_path {
                path = var.t7_path
                type = "DirectoryOrCreate"
              }
            }
          }
        }
      }
    }
  }
}
