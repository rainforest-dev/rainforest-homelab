# Teleport Machine ID (tbot) for agent sessions on this Mac: a bot that can only log in to
# the nodes matching var.node_labels, with short certificates that tbot renews by itself.
# Your own tsh login keeps its 12 h TTL and editor rights; agents use the bot instead.
locals {
  label      = "tools.rainforest.tbot-${var.name}"
  state_dir  = pathexpand("~/Library/Application Support/tbot/${var.name}")
  out_dir    = pathexpand("~/.tbot/${var.name}")
  log_dir    = pathexpand("~/Library/Logs/tbot")
  config     = "${local.state_dir}/tbot.yaml"
  secret     = "${local.state_dir}/registration-secret"
  plist_path = pathexpand("~/Library/LaunchAgents/${local.label}.plist")

  role = yamlencode({
    kind     = "role"
    version  = "v7"
    metadata = { name = var.name }
    spec = {
      allow = {
        logins      = var.logins
        node_labels = var.node_labels
      }
      options = { max_session_ttl = "2h" }
    }
  })

  bot = yamlencode({
    kind     = "bot"
    version  = "v1"
    metadata = { name = var.name }
    spec     = { roles = [var.name] }
  })
}

# Single-use secret for the bot's first join; after it, the bot proves itself with the
# keypair tbot generated (bound_keypair, Teleport's join method for non-cloud hosts).
resource "random_password" "registration_secret" {
  length  = 40
  special = false
}

locals {
  token = yamlencode({
    kind     = "token"
    version  = "v2"
    metadata = { name = var.name }
    spec = {
      roles       = ["Bot"]
      bot_name    = var.name
      join_method = "bound_keypair"
      bound_keypair = {
        onboarding = { registration_secret = random_password.registration_secret.result }
        recovery   = { limit = var.recovery_limit, mode = "standard" }
      }
    }
  })
}

# tctl reads the resource from stdin, so neither the secret nor a temp file reaches the pod's
# command line or disk.
resource "null_resource" "role_and_bot" {
  triggers = {
    role       = sha256(local.role)
    bot        = sha256(local.bot)
    name       = var.name
    namespace  = var.namespace
    deployment = var.auth_deployment
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -e
      printf '%s' "$ROLE" | kubectl exec -i -n ${var.namespace} deploy/${var.auth_deployment} -- tctl create -f
      printf '%s' "$BOT"  | kubectl exec -i -n ${var.namespace} deploy/${var.auth_deployment} -- tctl create -f
    EOT
    environment = {
      ROLE = local.role
      BOT  = local.bot
    }
  }

  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
      kubectl exec -n ${self.triggers.namespace} deploy/${self.triggers.deployment} -- tctl rm bot/${self.triggers.name} || true
      kubectl exec -n ${self.triggers.namespace} deploy/${self.triggers.deployment} -- tctl rm role/${self.triggers.name} || true
    EOT
  }
}

# Created once. Re-creating the token would reset its bound keypair and recovery count, so
# a change to recovery_limit is made with `tctl edit token/<name>`, not here.
resource "null_resource" "token" {
  triggers = {
    secret     = sha256(random_password.registration_secret.result)
    name       = var.name
    namespace  = var.namespace
    deployment = var.auth_deployment
  }

  provisioner "local-exec" {
    command     = "printf '%s' \"$TOKEN\" | kubectl exec -i -n ${var.namespace} deploy/${var.auth_deployment} -- tctl create -f"
    environment = { TOKEN = local.token }
  }

  provisioner "local-exec" {
    when    = destroy
    command = "kubectl exec -n ${self.triggers.namespace} deploy/${self.triggers.deployment} -- tctl rm token/${self.triggers.name} || true"
  }

  depends_on = [null_resource.role_and_bot]
}

resource "local_sensitive_file" "registration_secret" {
  filename        = local.secret
  content         = random_password.registration_secret.result
  file_permission = "0600"
}

resource "local_file" "config" {
  filename        = local.config
  file_permission = "0600"
  content = yamlencode({
    version      = "v2"
    proxy_server = "${var.proxy_address}:443"
    onboarding = {
      join_method   = "bound_keypair"
      token         = var.name
      bound_keypair = { registration_secret_path = local.secret }
    }
    storage = { type = "directory", path = "${local.state_dir}/storage" }
    services = [{
      type       = "identity"
      ssh_config = "on"
      destination = {
        type = "directory"
        path = local.out_dir
      }
    }]
  })
}

resource "local_file" "plist" {
  filename = local.plist_path
  content = templatefile("${path.module}/launchd.plist.tftpl", {
    label    = local.label
    tbot     = var.tbot_bin
    config   = local.config
    log_file = "${local.log_dir}/${var.name}.log"
    home_dir = pathexpand("~")
  })
}

resource "null_resource" "launchd" {
  triggers = {
    plist_md5  = local_file.plist.content_md5
    config_md5 = local_file.config.content_md5
    plist_path = local.plist_path
    label      = local.label
  }

  provisioner "local-exec" {
    command = <<-EOT
      set -e
      test -x "${var.tbot_bin}"
      mkdir -p "${local.log_dir}" "${local.out_dir}"
      chmod 700 "${local.out_dir}"
      launchctl bootout "gui/$(id -u)/${self.triggers.label}" 2>/dev/null || true
      launchctl bootstrap "gui/$(id -u)" "${self.triggers.plist_path}"
    EOT
  }

  provisioner "local-exec" {
    when    = destroy
    command = "launchctl bootout \"gui/$(id -u)/${self.triggers.label}\" 2>/dev/null || true"
  }

  depends_on = [null_resource.token, local_sensitive_file.registration_secret]
}
