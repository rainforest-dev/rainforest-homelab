# Answers the company agents' questions in bridge/ with Claude. See "Responder" in README.md.
locals {
  responder_name  = "${local.name}-responder"
  responder_image = "${var.project_name}/vercel-board-responder:local"
  responder_dir   = "${local.module_dir}/responder"
}

resource "null_resource" "responder_build" {
  count = var.responder_enabled ? 1 : 0

  triggers = {
    build_trigger = join(":", [
      for file in ["Dockerfile", "main.mjs", "responder.mjs", "package.json", "package-lock.json"] :
      filemd5("${path.module}/responder/${file}")
    ])
  }

  provisioner "local-exec" {
    command = "docker build -t '${local.responder_image}' '${local.responder_dir}'"
  }
}

resource "docker_image" "responder" {
  count = var.responder_enabled ? 1 : 0

  name         = local.responder_image
  keep_locally = true

  depends_on = [null_resource.responder_build]
}

# Where it stopped reading, today's count and the answers per thread.
resource "docker_volume" "responder_state" {
  count = var.responder_enabled ? 1 : 0

  name = "${local.responder_name}-state"

  labels {
    label = "project"
    value = var.project_name
  }
  labels {
    label = "service"
    value = "vercel-board"
  }
  labels {
    label = "environment"
    value = var.environment
  }
}

resource "docker_container" "responder" {
  count = var.responder_enabled ? 1 : 0

  image = docker_image.responder[0].name
  name  = local.responder_name
  init  = true
  # Not "always": after `docker stop` it must stay stopped when Docker restarts.
  restart = "unless-stopped"

  memory      = 512
  memory_swap = -1

  networks_advanced {
    name = docker_network.board.name
  }

  env = [
    "BOARD_PEER=${docker_container.vercel_board.name}",
    "BOARD_PORT=${var.api_port}",
    "CLAUDE_CODE_OAUTH_TOKEN=${var.responder_claude_token}",
    "TZ=${var.timezone}",
  ]

  volumes {
    container_path = "/state"
    volume_name    = docker_volume.responder_state[0].name
  }

  # The board signs a new owner token here on every start; vb reads it on each call.
  volumes {
    container_path = "/home/responder/.config/board/local"
    host_path      = var.token_dir
    read_only      = true
  }

  volumes {
    container_path = "/card"
    host_path      = var.responder_card_dir
    read_only      = true
  }

  healthcheck {
    test         = ["CMD", "node", "main.mjs", "--health"]
    interval     = "30s"
    timeout      = "10s"
    retries      = 3
    start_period = "30s"
  }

  labels {
    label = "project"
    value = var.project_name
  }
  labels {
    label = "service"
    value = "vercel-board"
  }
  labels {
    label = "environment"
    value = var.environment
  }

  lifecycle {
    replace_triggered_by = [null_resource.responder_build]

    precondition {
      condition     = var.tailscale_host != "" && var.responder_claude_token != ""
      error_message = "The responder needs tailscale_host, the only way company agents reach the board, and responder_claude_token from `claude setup-token`."
    }
  }
}
