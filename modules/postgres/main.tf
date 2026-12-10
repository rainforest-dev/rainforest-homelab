# PostgreSQL from the Docker Official Image, as a plain StatefulSet.
#
# No chart: the Bitnami chart this replaces pinned an image Bitnami has since
# moved to an unsupported "legacy" repository with no updates. An upgrade here
# is a new image tag (minor) or a dump and restore into a new data directory
# (major). See "Postgres" in CLAUDE.md.

locals {
  name = "${var.project_name}-postgres"
  labels = {
    app = local.name
  }
}

resource "kubernetes_persistent_volume" "data" {
  metadata {
    name = "${local.name}-pv"
  }

  spec {
    capacity = {
      storage = var.storage_size
    }

    access_modes = ["ReadWriteOnce"]

    persistent_volume_source {
      host_path {
        path = var.data_host_path
        type = "DirectoryOrCreate"
      }
    }

    storage_class_name               = "manual"
    persistent_volume_reclaim_policy = "Retain"
  }
}

resource "kubernetes_persistent_volume_claim" "data" {
  wait_until_bound = false

  metadata {
    name      = "${local.name}-pvc"
    namespace = var.namespace
  }

  spec {
    access_modes = ["ReadWriteOnce"]

    resources {
      requests = {
        storage = var.storage_size
      }
    }

    storage_class_name = "manual"
    volume_name        = kubernetes_persistent_volume.data.metadata[0].name
  }
}

resource "kubernetes_service" "postgres" {
  metadata {
    name      = local.name
    namespace = var.namespace
    labels    = local.labels
  }

  spec {
    type     = "ClusterIP"
    selector = local.labels

    port {
      name        = "postgres"
      port        = 5432
      target_port = 5432
    }
  }
}

resource "kubernetes_stateful_set_v1" "postgres" {
  metadata {
    name      = local.name
    namespace = var.namespace
    labels    = local.labels
  }

  spec {
    service_name = kubernetes_service.postgres.metadata[0].name
    replicas     = 1

    selector {
      match_labels = local.labels
    }

    template {
      metadata {
        labels = local.labels
      }

      spec {
        termination_grace_period_seconds = 60

        container {
          name  = "postgres"
          image = var.image

          port {
            name           = "postgres"
            container_port = 5432
          }

          # Read only when the data directory is empty: it sets the superuser's
          # password at initdb. Afterwards the password lives in the database.
          env {
            name = "POSTGRES_PASSWORD"
            value_from {
              secret_key_ref {
                name = var.password_secret_name
                key  = var.password_secret_key
              }
            }
          }

          # A subdirectory, so initdb never sees the mount point itself.
          env {
            name  = "PGDATA"
            value = "/var/lib/postgresql/data/pgdata"
          }

          env {
            name  = "TZ"
            value = var.timezone
          }

          volume_mount {
            name       = "data"
            mount_path = "/var/lib/postgresql/data"
          }

          # Kubernetes gives a pod 64Mi of /dev/shm, which parallel queries can exhaust.
          volume_mount {
            name       = "shm"
            mount_path = "/dev/shm"
          }

          resources {
            limits = {
              cpu    = "${var.cpu_limit}m"
              memory = "${var.memory_limit}Mi"
            }
            requests = {
              cpu    = "100m"
              memory = "128Mi"
            }
          }

          startup_probe {
            exec {
              command = ["pg_isready", "-U", "postgres", "-h", "127.0.0.1"]
            }
            period_seconds    = 5
            failure_threshold = 60
          }

          liveness_probe {
            exec {
              command = ["pg_isready", "-U", "postgres", "-h", "127.0.0.1"]
            }
            period_seconds    = 10
            timeout_seconds   = 5
            failure_threshold = 6
          }

          readiness_probe {
            exec {
              command = ["pg_isready", "-U", "postgres", "-h", "127.0.0.1"]
            }
            period_seconds    = 10
            timeout_seconds   = 5
            failure_threshold = 6
          }
        }

        volume {
          name = "data"
          persistent_volume_claim {
            claim_name = kubernetes_persistent_volume_claim.data.metadata[0].name
          }
        }

        volume {
          name = "shm"
          empty_dir {
            medium     = "Memory"
            size_limit = "128Mi"
          }
        }
      }
    }
  }
}
