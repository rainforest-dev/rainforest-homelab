data "cloudflare_zones" "domain" {
  name = var.domain_suffix
}

locals {
  zone_id    = data.cloudflare_zones.domain.result[0].id
  fqdn       = "${var.hostname}.${var.domain_suffix}"
  name       = "${var.project_name}-vercel-board"
  image_name = "${var.project_name}/vercel-board:local"
  module_dir = abspath(path.module)

  # Whether the API is served on the tailnet (true) or on the host's loopback (false), never both.
  tailnet          = var.tailscale_host != ""
  tailscale_name   = "${local.name}-tailscale"
  cloudflared_name = "${local.name}-cloudflared"

  build_trigger = join(":", [
    var.board_user,
    filemd5("${path.module}/Dockerfile"),
    filemd5("${path.module}/entrypoint.mjs"),
    filemd5("${path.module}/package.json"),
    filemd5("${path.module}/package-lock.json"),
  ])
}

resource "null_resource" "build" {
  triggers = {
    build_trigger = local.build_trigger
  }

  provisioner "local-exec" {
    command = "docker build --build-arg BOARD_USER='${var.board_user}' -t '${local.image_name}' '${local.module_dir}'"
  }
}

resource "docker_image" "vercel_board" {
  name         = local.image_name
  keep_locally = true

  depends_on = [null_resource.build]
}

resource "docker_volume" "data" {
  name = "${local.name}-data"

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

resource "docker_network" "board" {
  name   = local.name
  driver = "bridge"

  labels {
    label = "project"
    value = var.project_name
  }
  labels {
    label = "service"
    value = "vercel-board"
  }
}

# Only the board and its Tailscale node are on this network, so neither can be reached from the other
# door's containers.
resource "docker_network" "tailnet" {
  count = local.tailnet ? 1 : 0

  name   = local.tailscale_name
  driver = "bridge"

  labels {
    label = "project"
    value = var.project_name
  }
  labels {
    label = "service"
    value = "vercel-board"
  }
}

resource "docker_container" "vercel_board" {
  image   = docker_image.vercel_board.name
  name    = local.name
  restart = "always"

  memory      = parseint(regex("([0-9]+)", var.memory_limit)[0], 10) * (can(regex("Gi", var.memory_limit)) ? 1024 : 1)
  memory_swap = -1

  networks_advanced {
    name = docker_network.board.name
  }

  dynamic "networks_advanced" {
    for_each = docker_network.tailnet[*].name
    content {
      name = networks_advanced.value
    }
  }

  # With --tailscale the API believes the login header of whoever reaches it, so a port on the host
  # would let any local program act as any Tailscale user.
  dynamic "ports" {
    for_each = local.tailnet ? [] : [var.api_port]
    content {
      internal = 4101
      external = ports.value
      ip       = "127.0.0.1"
    }
  }

  env = concat([
    "BOARD_PORT=${var.api_port}",
    "BOARD_URL=http://127.0.0.1:${var.api_port}/api/board",
    "BOARD_ALLOW_HOSTS=${local.fqdn}",
    "BOARD_INSPECT_PEER=${local.cloudflared_name}",
    ], local.tailnet ? [
    "BOARD_TAILSCALE_HOST=${var.tailscale_host}",
    "BOARD_TAILSCALE_PEER=${local.tailscale_name}",
  ] : [])

  volumes {
    container_path = "/data"
    volume_name    = docker_volume.data.name
  }

  # The owner token is only useful on the host while the host has a port to use it on.
  dynamic "volumes" {
    for_each = local.tailnet ? [] : [var.token_dir]
    content {
      container_path = "/home/board/.config/board/local"
      host_path      = volumes.value
    }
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
  # The nightly docker-volume-backup stops this container while it copies the volume, so the
  # SQLite copy is consistent. The restart also signs a new owner token, which lasts 30 days.
  labels {
    label = "docker-volume-backup.stop-during-backup"
    value = "docker-volume-backup.stop-during-backup"
  }

  lifecycle {
    replace_triggered_by = [null_resource.build]
  }

  depends_on = [docker_image.vercel_board]
}

resource "random_password" "tunnel_secret" {
  length  = 32
  special = false
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "board" {
  account_id    = var.cloudflare_account_id
  name          = local.name
  tunnel_secret = base64encode(random_password.tunnel_secret.result)
}

data "cloudflare_zero_trust_tunnel_cloudflared_token" "board" {
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.board.id
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "board" {
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.board.id

  config = {
    ingress = [
      {
        hostname = local.fqdn
        service  = "http://${docker_container.vercel_board.name}:4748"
        # cloudflared checks the Access token itself, so the inspector stays closed if the
        # Access app is ever removed or misconfigured.
        origin_request = {
          access = {
            required  = true
            team_name = var.cloudflare_team_name
            aud_tag   = [cloudflare_zero_trust_access_application.board.aud]
          }
        }
      },
      {
        hostname       = null
        service        = "http_status:404"
        origin_request = null
      },
    ]
  }
}

resource "cloudflare_dns_record" "board" {
  zone_id = local.zone_id
  name    = local.fqdn
  content = "${cloudflare_zero_trust_tunnel_cloudflared.board.id}.cfargotunnel.com"
  type    = "CNAME"
  proxied = true
  ttl     = 1
  comment = "Managed by Terraform - vercel-board tunnel"

  depends_on = [cloudflare_zero_trust_access_application.board]
}

resource "cloudflare_zero_trust_access_application" "board" {
  zone_id                   = local.zone_id
  name                      = "Vercel Board - ${var.project_name}"
  domain                    = local.fqdn
  type                      = "self_hosted"
  session_duration          = var.session_duration
  auto_redirect_to_identity = false

  policies = [{
    name       = "Allow the board owner"
    decision   = "allow"
    precedence = 1
    include    = [for e in var.allowed_emails : { email = { email = e } }]
  }]
}

resource "docker_image" "cloudflared" {
  name         = "cloudflare/cloudflared:${var.cloudflared_version}"
  keep_locally = true
}

resource "docker_container" "cloudflared" {
  image   = docker_image.cloudflared.image_id
  name    = local.cloudflared_name
  restart = "always"
  command = ["tunnel", "--no-autoupdate", "run"]

  env = ["TUNNEL_TOKEN=${data.cloudflare_zero_trust_tunnel_cloudflared_token.board.token}"]

  networks_advanced {
    name = docker_network.board.name
  }

  labels {
    label = "project"
    value = var.project_name
  }
  labels {
    label = "service"
    value = "vercel-board"
  }

  depends_on = [
    cloudflare_zero_trust_tunnel_cloudflared_config.board,
    cloudflare_zero_trust_access_application.board,
  ]
}

resource "docker_image" "tailscale" {
  count = local.tailnet ? 1 : 0

  name         = "tailscale/tailscale:${var.tailscale_version}"
  keep_locally = true
}

# The node's identity. Losing it means a new login and sharing the machine again, not lost messages.
resource "docker_volume" "tailscale_state" {
  count = local.tailnet ? 1 : 0

  name = "${local.tailscale_name}-state"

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

# The board's own machine on the tailnet. It must not share the board's network namespace: in
# userspace mode tailscaled hands every tailnet connection on any port to 127.0.0.1, which would
# expose the API and the inspector without `tailscale serve` in front.
resource "docker_container" "tailscale" {
  count = local.tailnet ? 1 : 0

  image   = docker_image.tailscale[0].image_id
  name    = local.tailscale_name
  restart = "always"

  memory      = 256
  memory_swap = -1

  networks_advanced {
    name = docker_network.tailnet[0].name
  }

  env = [
    "TS_HOSTNAME=${split(".", var.tailscale_host)[0]}",
    "TS_STATE_DIR=/var/lib/tailscale",
    "TS_USERSPACE=true",
    "TS_AUTH_ONCE=true",
    # No auth key: the first start prints a login link in the log and waits this long for it.
    "TS_BOOT_TIMEOUT=10m",
    "TS_SERVE_CONFIG=/config/serve.json",
  ]

  volumes {
    container_path = "/var/lib/tailscale"
    volume_name    = docker_volume.tailscale_state[0].name
  }

  upload {
    file = "/config/serve.json"
    content = jsonencode({
      TCP = { "443" = { HTTPS = true } }
      Web = {
        "$${TS_CERT_DOMAIN}:443" = {
          Handlers = { "/" = { Proxy = "http://${docker_container.vercel_board.name}:4101" } }
        }
      }
    })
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
}
