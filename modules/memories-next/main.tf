data "cloudflare_zones" "domain" {
  name = var.domain_suffix
}

locals {
  zone_id = data.cloudflare_zones.domain.result[0].id
  fqdn    = "${var.hostname}.${var.domain_suffix}"
}

resource "docker_image" "app" {
  name         = var.image
  keep_locally = true
}

resource "docker_container" "app" {
  image   = docker_image.app.image_id
  name    = "${var.project_name}-memories-next"
  restart = "always"

  memory      = var.memory_limit_mb
  memory_swap = -1

  ports {
    internal = 3004
    external = var.external_port
    ip       = var.bind_ip
  }

  env = [
    "NODE_ENV=production",
    "MEMORIES_UI=inside-out",
    "MEMORIES_DATA_DIR=${var.data_dir}",
    "MEMORIES_NOTES_DIR=${var.notes_dir}",
    "MEMORIES_V2_DIR=${var.v2_dir}",
    "MEMORIES_OWNER=${var.owner_names}",
    "MEMORIES_OLLAMA_URL=${var.ollama_url}",
    "MEMORIES_PUBLIC_URL=https://${local.fqdn}",
    "MEMORIES_IDENTITIES=${var.identities}",
  ]

  volumes {
    container_path = var.data_dir
    host_path      = var.data_dir
    read_only      = true
  }

  volumes {
    container_path = var.photos_library_path
    host_path      = var.photos_library_path
    read_only      = true
  }

  volumes {
    container_path = var.notes_dir
    host_path      = var.notes_dir
    read_only      = true
  }

  volumes {
    container_path = var.v2_dir
    host_path      = var.v2_dir
    read_only      = false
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
    value = "memories-next"
  }
}

resource "random_password" "tunnel_secret" {
  length  = 32
  special = false
}

resource "cloudflare_zero_trust_tunnel_cloudflared" "this" {
  account_id    = var.cloudflare_account_id
  name          = "${var.project_name}-memories-next"
  tunnel_secret = base64encode(random_password.tunnel_secret.result)
}

data "cloudflare_zero_trust_tunnel_cloudflared_token" "this" {
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.this.id
}

resource "cloudflare_zero_trust_tunnel_cloudflared_config" "this" {
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.this.id

  config = {
    ingress = [
      {
        hostname = local.fqdn
        service  = "http://host.docker.internal:${var.external_port}"
      },
      {
        hostname = null
        service  = "http_status:404"
      },
    ]
  }
}

moved {
  from = cloudflare_record.this
  to   = cloudflare_dns_record.this
}

resource "cloudflare_dns_record" "this" {
  zone_id = local.zone_id
  name    = local.fqdn
  content = "${cloudflare_zero_trust_tunnel_cloudflared.this.id}.cfargotunnel.com"
  type    = "CNAME"
  proxied = true
  ttl     = 1
  comment = "Managed by Terraform - memories-next review tunnel"

  # The hostname must never resolve before Access guards it: the app mounts the
  # Photos library and notes.
  depends_on = [cloudflare_zero_trust_access_application.this]
}

resource "cloudflare_zero_trust_access_application" "this" {
  zone_id                   = local.zone_id
  name                      = "Memories-Next - ${var.project_name}"
  domain                    = local.fqdn
  type                      = "self_hosted"
  session_duration          = "24h"
  auto_redirect_to_identity = false

  # v5 keeps the policy on the application; the v4 standalone one is dropped from state below.
  policies = [{
    name       = "Allow the two of us"
    decision   = "allow"
    precedence = 1
    include    = [for e in var.allowed_emails : { email = { email = e } }]
  }]
}

removed {
  from = cloudflare_zero_trust_access_policy.two_people
  lifecycle {
    destroy = false
  }
}

resource "docker_image" "cloudflared" {
  name         = "cloudflare/cloudflared:${var.cloudflared_version}"
  keep_locally = true
}

resource "docker_container" "cloudflared" {
  image   = docker_image.cloudflared.image_id
  name    = "${var.project_name}-memories-next-cloudflared"
  restart = "always"

  # cloudflared idles at 30-60 MiB; the cap keeps a leak from eating the Docker VM.
  memory      = 128
  memory_swap = -1
  command     = ["tunnel", "--no-autoupdate", "run"]

  env = ["TUNNEL_TOKEN=${data.cloudflare_zero_trust_tunnel_cloudflared_token.this.token}"]

  host {
    host = "host.docker.internal"
    ip   = "host-gateway"
  }

  labels {
    label = "project"
    value = var.project_name
  }
  labels {
    label = "service"
    value = "memories-next"
  }

  # Serve nothing until Access guards the hostname.
  depends_on = [
    cloudflare_zero_trust_tunnel_cloudflared_config.this,
    cloudflare_zero_trust_access_application.this,
  ]
}
