# Hindsight: the agents' shared memory (agentmem). One API with one MCP endpoint per bank
# (/mcp/<bank>/), PostgreSQL with pgvector beside it, both on a private network.
#
# Access paths:
#   - external agents: OAuth Worker (agentmem-<bank>-mcp hosts) → tunnel agentmem-internal,
#     whose rule only matches /mcp/<bank>/ → this API, with the Worker sending the API key
#   - Hermes on this Mac: http://127.0.0.1:<api_port> with the same key
#   - the control plane: agentmem.<domain> behind Cloudflare Access
# Both ports bind 127.0.0.1; nothing here answers on the LAN.

locals {
  image_repository    = regex("^(.*):[^:/]+$", var.image)[0]
  db_image_repository = regex("^(.*):[^:/]+$", var.db_image)[0]
  name                = "${var.project_name}-hindsight"
  db_name             = "hindsight"
  db_user             = "hindsight"

  memory_mb    = parseint(regex("([0-9]+)", var.memory_limit)[0], 10) * (can(regex("Gi", var.memory_limit)) ? 1024 : 1)
  db_memory_mb = parseint(regex("([0-9]+)", var.db_memory_limit)[0], 10) * (can(regex("Gi", var.db_memory_limit)) ? 1024 : 1)
}

resource "docker_network" "this" {
  name     = local.name
  internal = false # the API calls the LLM provider on the internet

  labels {
    label = "project"
    value = var.project_name
  }
}

resource "docker_volume" "db" {
  name = "${local.name}-db-data"

  labels {
    label = "project"
    value = var.project_name
  }
  labels {
    label = "service"
    value = "hindsight"
  }
  labels {
    label = "environment"
    value = var.environment
  }
}

# ── PostgreSQL + pgvector ─────────────────────────────────────────────────────

data "docker_registry_image" "db" {
  name = var.db_image
}

resource "docker_image" "db" {
  name         = "${local.db_image_repository}@${data.docker_registry_image.db.sha256_digest}"
  keep_locally = true

  lifecycle {
    create_before_destroy = true
  }
}

resource "docker_container" "db" {
  image   = docker_image.db.image_id
  name    = "${local.name}-db"
  restart = "always"

  memory      = local.db_memory_mb
  memory_swap = -1

  env = [
    "POSTGRES_USER=${local.db_user}",
    "POSTGRES_PASSWORD=${var.db_password}",
    "POSTGRES_DB=${local.db_name}",
  ]

  networks_advanced {
    name = docker_network.this.name
  }

  # PostgreSQL 18 images keep PGDATA in a versioned directory under this path.
  volumes {
    volume_name    = docker_volume.db.name
    container_path = "/var/lib/postgresql"
  }

  healthcheck {
    test     = ["CMD-SHELL", "pg_isready -U ${local.db_user} -d ${local.db_name}"]
    interval = "10s"
    timeout  = "5s"
    retries  = 6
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
    value = "hindsight-db"
  }
  # The nightly docker-volume-backup stops this container while it copies the volume, so the
  # copy is a consistent cold snapshot; restart = always brings it back.
  labels {
    label = "docker-volume-backup.stop-during-backup"
    value = "docker-volume-backup.stop-during-backup"
  }
}

# ── Hindsight API + control plane ─────────────────────────────────────────────

data "docker_registry_image" "this" {
  name = var.image
}

resource "docker_image" "this" {
  name         = "${local.image_repository}@${data.docker_registry_image.this.sha256_digest}"
  keep_locally = true

  lifecycle {
    create_before_destroy = true
  }
}

resource "docker_container" "hindsight" {
  image   = docker_image.this.image_id
  name    = local.name
  restart = "always"

  memory       = local.memory_mb
  memory_swap  = -1
  stop_timeout = 75 # upstream: outlasts start-all.sh's 60 s shutdown wait

  ports {
    internal = 8888
    external = var.api_port
    ip       = var.bind_ip
  }
  ports {
    internal = 9999
    external = var.ui_port
    ip       = var.bind_ip
  }

  networks_advanced {
    name = docker_network.this.name
  }

  env = concat(
    [
      "HINDSIGHT_API_DATABASE_URL=postgresql://${local.db_user}:${var.db_password}@${docker_container.db.name}:5432/${local.db_name}",

      # Every API and MCP request needs "Authorization: Bearer <api_key>"; without it, 401.
      "HINDSIGHT_API_TENANT_EXTENSION=hindsight_api.extensions.builtin.tenant:ApiKeyTenantExtension",
      "HINDSIGHT_API_TENANT_API_KEY=${var.api_key}",
      # The control plane in the same container calls the API with it.
      "HINDSIGHT_CP_DATAPLANE_API_KEY=${var.api_key}",

      "HINDSIGHT_API_LLM_PROVIDER=${var.llm_provider}",
      "HINDSIGHT_API_LLM_MODEL=${var.llm_model}",
      "HINDSIGHT_API_DEFAULT_TIMEZONE=${var.timezone}",
    ],
    var.llm_api_key != "" ? ["HINDSIGHT_API_LLM_API_KEY=${var.llm_api_key}"] : [],
    # A CLI-driven provider takes 15-30 s a turn; upstream raises these for the same reason.
    var.llm_provider == "claude-code" ? [
      "HINDSIGHT_API_LLM_TIMEOUT=300",
      "HINDSIGHT_API_REFLECT_LLM_TIMEOUT=180",
    ] : [],
  )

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
    value = "hindsight"
  }

  lifecycle {
    # A precondition, not a variable validation: one that reads another variable needs
    # Terraform 1.9, and the root allows 1.8.
    precondition {
      condition     = var.llm_api_key != "" || !contains(["claude-code", "anthropic", "openai"], var.llm_provider)
      error_message = "llm_api_key is required for this provider (for claude-code: run `claude setup-token` and put the token in terraform.tfvars as hindsight_llm_api_key)."
    }
  }
}

# Terraform destroys the container before creating its new image; this dependent's destroy runs first, so the pull goes here.
resource "terraform_data" "pull_before_replace" {
  input = {
    image       = var.image
    docker_host = var.docker_host
  }
  triggers_replace = docker_container.hindsight.id

  provisioner "local-exec" {
    when    = destroy
    command = "docker pull \"$IMAGE\""
    environment = {
      IMAGE       = self.input.image
      DOCKER_HOST = self.input.docker_host
    }
  }
}

# ── Banks ─────────────────────────────────────────────────────────────────────
# Creates each bank (PUT is create-or-update) and sets its config overrides (PATCH only
# changes the keys sent). Runs from this Mac against the loopback port, so it needs the
# container up; it waits for /health first. A bank that is removed from var.banks is left in
# Hindsight with its memories: delete it in the control plane if that is what you want.
resource "terraform_data" "bank" {
  for_each = var.banks

  triggers_replace = {
    container = docker_container.hindsight.id
    config    = sha256(jsonencode(each.value))
  }

  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    environment = {
      API     = "http://127.0.0.1:${var.api_port}"
      API_KEY = var.api_key
      BANK    = each.key
      CONFIG = jsonencode({
        updates = merge(
          {
            retain_mission          = each.value.retain_mission
            mcp_server_instructions = each.value.mcp_server_instructions
            mcp_enabled_tools       = each.value.mcp_enabled_tools
          },
          each.value.observations_mission != null ? { observations_mission = each.value.observations_mission } : {},
        )
      })
    }
    command = <<-BASH
      set -euo pipefail
      ok=no
      for i in $(seq 1 60); do
        if curl -fsS -o /dev/null "$API/health"; then ok=yes; break; fi
        sleep 5
      done
      if [ "$ok" != yes ]; then
        echo "hindsight: $API/health did not answer in 300 s; check docker logs ${local.name}" >&2
        exit 1
      fi
      auth="Authorization: Bearer $API_KEY"
      curl -fsS -o /dev/null -X PUT -H "$auth" -H 'Content-Type: application/json' \
        -d '{}' "$API/v1/default/banks/$BANK"
      curl -fsS -o /dev/null -X PATCH -H "$auth" -H 'Content-Type: application/json' \
        --data-binary "$CONFIG" "$API/v1/default/banks/$BANK/config"
      echo "hindsight: bank $BANK configured"
    BASH
  }
}
