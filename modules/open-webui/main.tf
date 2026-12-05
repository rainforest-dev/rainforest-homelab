terraform {
  required_providers {
    docker = {
      source  = "kreuzwerker/docker"
      version = "~> 3.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.0"
    }
  }
}

locals {
  # Environment variables for Open WebUI
  common_env_vars = concat(
    [
      "WEBUI_NAME=Open WebUI",
      "ENABLE_SIGNUP=true",
      "ENABLE_LOGIN_FORM=true",
      "ENABLE_WEBSOCKET=true"
    ],
    var.ollama_base_url != "" ? ["OLLAMA_BASE_URL=${var.ollama_base_url}"] : [],
    var.database_url != "" ? ["DATABASE_URL=${var.database_url}"] : [],
    var.whisper_stt_url != "" ? [
      "AUDIO_STT_ENGINE=openai",
      "AUDIO_STT_OPENAI_API_BASE_URL=${var.whisper_stt_url}/v1"
    ] : []
  )
}

# Docker deployment for Open WebUI with PostgreSQL
resource "docker_network" "open_webui_network" {
  count = var.deployment_type == "docker" ? 1 : 0
  name  = "${var.project_name}-open-webui-network"

  labels {
    label = "project"
    value = var.project_name
  }
}

# Volume management for Open WebUI data
module "open_webui_data_volume" {
  count = var.deployment_type == "docker" && var.enable_persistence ? 1 : 0

  source = "../volume-management"

  project_name         = var.project_name
  service_name         = "open-webui"
  volume_name          = "data"
  environment          = var.environment
  volume_type          = "data"
  use_external_storage = true
}

# Open WebUI Docker container
resource "docker_container" "open_webui" {
  count = var.deployment_type == "docker" ? 1 : 0

  image   = "ghcr.io/open-webui/open-webui:${var.image_version}"
  name    = "${var.project_name}-open-webui"
  restart = "unless-stopped"

  # Network configuration
  networks_advanced {
    name = docker_network.open_webui_network[0].name
  }

  # Connect to PostgreSQL network if database is configured
  dynamic "networks_advanced" {
    for_each = var.database_url != "" ? [1] : []
    content {
      name = "${var.project_name}-postgres-network"
    }
  }

  # Port mapping for Tailscale access
  ports {
    internal = 8080
    external = 8080
  }

  # Environment variables
  env = local.common_env_vars

  # Volume mounts for persistence
  dynamic "volumes" {
    for_each = var.enable_persistence ? [1] : []
    content {
      container_path = "/app/backend/data"
      volume_name    = module.open_webui_data_volume[0].volume_name
    }
  }

  # Health check
  healthcheck {
    test         = ["CMD", "curl", "-f", "http://localhost:8080/health"]
    interval     = "30s"
    timeout      = "10s"
    retries      = 3
    start_period = "60s"
  }

  # Resource limits (convert from Kubernetes format)
  memory = tonumber(replace(replace(var.memory_limit, "Gi", ""), "Mi", "")) * (
    strcontains(var.memory_limit, "Gi") ? 1024 : 1
  )

  # Labels
  labels {
    label = "project"
    value = var.project_name
  }

  labels {
    label = "service"
    value = "open-webui"
  }

  labels {
    label = "environment"
    value = var.environment
  }
}

# The data volume on the T7, like n8n's and Postgres's: a PVC from the Docker Desktop
# provisioner lives inside the VM disk, which a Kubernetes reset empties.
resource "kubernetes_persistent_volume" "open_webui" {
  count = var.deployment_type == "helm" && var.use_external_storage ? 1 : 0

  metadata {
    name = "${var.project_name}-open-webui-pv"
    labels = {
      app     = "open-webui"
      project = var.project_name
    }
  }

  spec {
    capacity = {
      storage = var.storage_size
    }
    access_modes                     = ["ReadWriteOnce"]
    storage_class_name               = "manual"
    persistent_volume_reclaim_policy = "Retain"

    persistent_volume_source {
      host_path {
        path = "${var.external_storage_path}/open-webui"
        type = "DirectoryOrCreate"
      }
    }
  }
}

resource "kubernetes_persistent_volume_claim" "open_webui" {
  count = var.deployment_type == "helm" && var.use_external_storage ? 1 : 0

  metadata {
    name      = "${var.project_name}-open-webui-pvc"
    namespace = var.namespace
    labels = {
      app     = "open-webui"
      project = var.project_name
    }
  }

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = "manual"
    volume_name        = kubernetes_persistent_volume.open_webui[0].metadata[0].name

    resources {
      requests = {
        storage = var.storage_size
      }
    }
  }
}

# Helm deployment
resource "helm_release" "open-webui" {
  count = var.deployment_type == "helm" ? 1 : 0

  name             = "${var.project_name}-open-webui"
  repository       = var.chart_repository
  chart            = var.chart_name
  version          = var.chart_version
  create_namespace = var.create_namespace
  namespace        = var.namespace

  values = [
    yamlencode({
      # Chart 10.x named every object after the chart ("open-webui"), chart 11+ after
      # fullnameOverride. Keeping the old names keeps the chart's PVC open-webui-pipelines
      # (empty, reclaimPolicy Delete): any other name makes Helm delete it on upgrade. The
      # data itself is on the manual PV above when use_external_storage is on.
      fullnameOverride = "open-webui"

      pipelines = {
        fullnameOverride = "open-webui-pipelines"
        resources = {
          requests = { memory = "64Mi" }
          limits   = { memory = "512Mi" }
        }
      }

      ollama = {
        enabled = var.ollama_enabled
      }

      # Configure external Ollama URLs for automatic connection
      ollamaUrls = var.ollama_base_url != "" ? [var.ollama_base_url] : []

      # Environment variables for Open WebUI configuration
      extraEnvVars = concat(
        var.ollama_base_url != "" ? [
          {
            name  = "OLLAMA_BASE_URL"
            value = var.ollama_base_url
          }
        ] : [],
        var.database_url != "" ? [
          {
            name  = "DATABASE_URL"
            value = var.database_url
          }
        ] : [],
        var.whisper_stt_url != "" ? [
          {
            name  = "AUDIO_STT_ENGINE"
            value = "openai"
          },
          {
            name  = "AUDIO_STT_OPENAI_API_BASE_URL"
            value = "${var.whisper_stt_url}/v1"
          }
        ] : [],
        var.image_gen_url != "" ? [
          {
            name  = "ENABLE_IMAGE_GENERATION"
            value = "true"
          },
          {
            name  = "IMAGE_GENERATION_ENGINE"
            value = "openai"
          },
          {
            name  = "IMAGES_OPENAI_API_BASE_URL"
            value = "${var.image_gen_url}/v1"
          },
          {
            name  = "IMAGES_OPENAI_API_KEY"
            value = var.image_gen_api_key != "" ? var.image_gen_api_key : "homelab-internal"
          }
        ] : []
      )

      # WebSocket support
      websocket = {
        enabled = true
      }

      resources = {
        limits = {
          cpu    = var.cpu_limit
          memory = var.memory_limit
        }
        requests = {
          cpu    = "100m"
          memory = "128Mi"
        }
      }

      # Persistence: with external storage, the manual PV below (a hostPath on the T7) through
      # the chart's documented `persistence.existingClaim`. Both branches have the same
      # attribute types on purpose: a ternary between differently shaped objects is unified to
      # strings, and the chart reads enabled: "false" as true. The chart has no
      # extraVolumes/extraVolumeMounts values, so the hostPath that used to be passed that way
      # was ignored and the data stayed on a PVC inside the Docker VM (emptied by the
      # 2026-12-04 Kubernetes reset).
      persistence = {
        enabled       = var.use_external_storage ? true : var.enable_persistence
        existingClaim = var.use_external_storage ? kubernetes_persistent_volume_claim.open_webui[0].metadata[0].name : ""
        size          = var.storage_size
      }
    })
  ]
}
