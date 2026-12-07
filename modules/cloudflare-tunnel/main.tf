# Provider configurations inherited from root module

# Get the zone ID for the domain
data "cloudflare_zones" "domain" {
  name = var.domain_suffix
}

locals {
  zone_id = data.cloudflare_zones.domain.result[0].id
  # Hash of the services config — injected into the cloudflared pod template annotation so
  # any service routing change triggers an automatic rolling restart of cloudflared pods.
  services_checksum = sha256(jsonencode(var.services))

  # cloudflared serves the first rule that matches, and iterating var.services yields
  # entries in key order. Group the rules by hostname (in order of first appearance)
  # and put each hostname's path-specific rules before its catch-all, so a path rule
  # is never shadowed by a catch-all on the same hostname whose key sorts first.
  # With one entry per hostname this is exactly key order.
  ingress_rules = flatten([
    for host in distinct([for name, config in var.services : config.hostname]) : concat(
      [for name, config in var.services : config if config.hostname == host && config.path != ""],
      [for name, config in var.services : config if config.hostname == host && config.path == ""],
    )
  ])

  # Access applications cover a whole hostname, every path on it. An internal entry
  # (no DNS record) shares a hostname with another entry, whose application already
  # covers it, so creating one per entry would put two applications on one domain.
  access_services = {
    for name, config in var.services : name => config
    if !config.internal && (config.service_auth_only || (config.enable_auth && length(var.allowed_email_domains) > 0))
  }
}

# Google SSO identity provider (only created when credentials are provided)
resource "cloudflare_zero_trust_access_identity_provider" "google" {
  count      = var.google_oauth_client_id != "" ? 1 : 0
  account_id = var.cloudflare_account_id
  name       = "Google"
  type       = "google"

  config = {
    client_id     = var.google_oauth_client_id
    client_secret = var.google_oauth_client_secret
  }
}

# Create Cloudflare Zero Trust Tunnel
resource "cloudflare_zero_trust_tunnel_cloudflared" "homelab" {
  account_id    = var.cloudflare_account_id
  name          = "${var.project_name}-tunnel"
  tunnel_secret = base64encode(random_password.tunnel_secret.result)
}

resource "random_password" "tunnel_secret" {
  length  = 32
  special = true
}

# Create tunnel configuration for cloudflared
resource "cloudflare_zero_trust_tunnel_cloudflared_config" "homelab" {
  account_id = var.cloudflare_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.homelab.id

  config = {
    # v5 takes the timeouts in seconds (v4 took "1m0s" strings): 1m, 1m, 1m, 1m30s.
    origin_request = {
      connect_timeout          = 60
      tls_timeout              = 60
      tcp_keep_alive           = 60
      no_happy_eyeballs        = false
      keep_alive_connections   = 1024
      keep_alive_timeout       = 90
      no_tls_verify            = false
      disable_chunked_encoding = false
    }

    # NOTE: this remote (API-managed) tunnel configuration is what cloudflared
    # actually serves. It overrides the ingress rules in the cloudflared-config
    # ConfigMap even though the Deployment passes --config, so per-route options
    # MUST be set here. Editing only the ConfigMap silently has no effect.
    ingress = concat(
      [for rule in local.ingress_rules : {
        hostname = "${rule.hostname}.${var.domain_suffix}"
        path     = rule.path != "" ? rule.path : null
        service  = rule.service_url
        origin_request = rule.origin_server_name != "" || rule.no_tls_verify || rule.http_host_header != "" ? {
          origin_server_name = rule.origin_server_name != "" ? rule.origin_server_name : null
          no_tls_verify      = rule.no_tls_verify ? true : null
          http_host_header   = rule.http_host_header != "" ? rule.http_host_header : null
        } : null
      }],
      # Catch-all rule (required)
      [{ hostname = null, path = null, service = "http_status:404", origin_request = null }],
    )
  }
}

# Create DNS records for each service (exclude internal services)
moved {
  from = cloudflare_record.services
  to   = cloudflare_dns_record.services
}

resource "cloudflare_dns_record" "services" {
  for_each = {
    for name, config in var.services : name => config
    if !lookup(config, "internal", false) # Skip services marked as internal
  }

  zone_id = local.zone_id
  name    = "${each.value.hostname}.${var.domain_suffix}" # v5 wants the fully qualified name
  content = "${cloudflare_zero_trust_tunnel_cloudflared.homelab.id}.cfargotunnel.com"
  type    = "CNAME"
  proxied = true
  ttl     = 1 # automatic, required for a proxied record
  comment = "Managed by Terraform - Cloudflare Tunnel"
}

# Each application carries its one policy inline (v5). In v4 the policies were separate
# application-scoped cloudflare_zero_trust_access_policy resources; v5 has no such resource, so
# the removed blocks below drop them from state and the apply re-creates them on the application.
locals {
  service_auth_only = {
    for name, config in local.access_services : name => config
    if config.service_auth_only
  }

  bypass_paths = merge([
    for name, config in var.services : {
      for path in config.bypass_paths : "${name}/${path}" => {
        hostname = config.hostname
        path     = trimprefix(path, "/")
      }
    }
  ]...)
}

resource "cloudflare_zero_trust_access_service_token" "service_auth" {
  count = length(local.service_auth_only) > 0 ? 1 : 0

  account_id = var.cloudflare_account_id
  name       = "${var.project_name}-service-auth"
  duration   = "forever"
}

# Create Zero Trust Application for each service (only if email domains are configured)
resource "cloudflare_zero_trust_access_application" "services" {
  for_each = local.access_services

  zone_id          = local.zone_id
  name             = "${title(each.value.hostname)} - ${var.project_name}"
  domain           = "${each.value.hostname}.${var.domain_suffix}"
  type             = "self_hosted"
  session_duration = "24h"

  # Enable automatic HTTPS
  auto_redirect_to_identity = false

  # CORS settings for modern web apps
  cors_headers = {
    allowed_methods   = ["GET", "POST", "OPTIONS", "PUT", "DELETE"]
    allowed_origins   = ["https://${each.value.hostname}.${var.domain_suffix}"]
    allow_credentials = true
    max_age           = 86400
  }

  policies = [{
    name       = each.value.service_auth_only ? "Service auth ${each.key}" : "Allow ${each.key} access"
    decision   = each.value.service_auth_only ? "non_identity" : "allow"
    precedence = 1
    # Cloudflare stores one include rule set; v5 takes one object per rule. A service-auth-only
    # application admits only the service token, every other one the email rules.
    include = concat(
      each.value.service_auth_only ? [{ service_token = { token_id = cloudflare_zero_trust_access_service_token.service_auth[0].id } }] : [],
      each.value.service_auth_only ? [] : [for d in var.allowed_email_domains : { email_domain = { domain = d } }],
      each.value.service_auth_only ? [] : [for e in distinct(concat(var.allowed_emails, each.value.allowed_emails)) : { email = { email = e } }],
      each.value.service_auth_only ? [] : [for t in var.service_token_ids : { service_token = { token_id = t } }],
    )
  }]
}

resource "cloudflare_zero_trust_access_application" "bypass" {
  for_each = local.bypass_paths

  zone_id                   = local.zone_id
  name                      = "${title(each.value.hostname)} /${each.value.path} (bypass) - ${var.project_name}"
  domain                    = "${each.value.hostname}.${var.domain_suffix}/${each.value.path}"
  type                      = "self_hosted"
  session_duration          = "24h"
  auto_redirect_to_identity = false

  policies = [{
    name       = "Bypass ${each.key}"
    decision   = "bypass"
    precedence = 1
    include    = [{ everyone = {} }]
  }]
}

removed {
  from = cloudflare_zero_trust_access_policy.email_policy
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_zero_trust_access_policy.service_auth_policy
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_zero_trust_access_policy.bypass
  lifecycle {
    destroy = false
  }
}

# Create Kubernetes secret for tunnel credentials
resource "kubectl_manifest" "tunnel_credentials" {
  yaml_body = <<YAML
apiVersion: v1
kind: Secret
metadata:
  name: cloudflare-tunnel-credentials
  namespace: ${var.kubernetes_namespace}
type: Opaque
stringData:
  credentials.json: |
    {
      "AccountTag": "${var.cloudflare_account_id}",
      "TunnelSecret": "${base64encode(random_password.tunnel_secret.result)}",
      "TunnelID": "${cloudflare_zero_trust_tunnel_cloudflared.homelab.id}"
    }
YAML
}

# Deploy cloudflared as a Kubernetes deployment
resource "kubectl_manifest" "cloudflared_deployment" {
  depends_on = [kubectl_manifest.tunnel_credentials]

  yaml_body = <<YAML
apiVersion: apps/v1
kind: Deployment
metadata:
  name: cloudflared
  namespace: ${var.kubernetes_namespace}
  labels:
    app: cloudflared
spec:
  replicas: 1
  strategy:
    type: RollingUpdate
    rollingUpdate:
      maxSurge: 1
      maxUnavailable: 0
  selector:
    matchLabels:
      app: cloudflared
  template:
    metadata:
      labels:
        app: cloudflared
      annotations:
        checksum/config: "${local.services_checksum}"
    spec:
      containers:
      - name: cloudflared
        image: cloudflare/cloudflared:${var.cloudflared_version}
        args:
        - tunnel
        - --config
        - /etc/cloudflared/config/config.yaml
        - run
        livenessProbe:
          httpGet:
            path: /ready
            port: 2000
          failureThreshold: 5
          initialDelaySeconds: 30
          periodSeconds: 10
        readinessProbe:
          httpGet:
            path: /ready
            port: 2000
          periodSeconds: 5
        volumeMounts:
        - name: config
          mountPath: /etc/cloudflared/config
          readOnly: true
        - name: creds
          mountPath: /etc/cloudflared/creds
          readOnly: true
        resources:
          limits:
            cpu: 200m
            memory: 256Mi
          requests:
            cpu: 100m
            memory: 128Mi
      volumes:
      - name: creds
        secret:
          secretName: cloudflare-tunnel-credentials
      - name: config
        configMap:
          name: cloudflared-config
          items:
          - key: config.yaml
            path: config.yaml
YAML
}

# Create ConfigMap for cloudflared configuration
resource "kubectl_manifest" "cloudflared_config" {
  yaml_body = <<YAML
apiVersion: v1
kind: ConfigMap
metadata:
  name: cloudflared-config
  namespace: ${var.kubernetes_namespace}
data:
  config.yaml: |
    tunnel: ${cloudflare_zero_trust_tunnel_cloudflared.homelab.id}
    credentials-file: /etc/cloudflared/creds/credentials.json
    metrics: 0.0.0.0:2000
    no-autoupdate: true
    
    ingress:
%{for config in local.ingress_rules~}
      - hostname: ${config.hostname}.${var.domain_suffix}
%{if config.path != ""~}
        path: '${config.path}'
%{endif~}
        service: ${config.service_url}
%{if config.origin_server_name != "" || config.no_tls_verify || config.http_host_header != ""~}
        originRequest:
%{if config.origin_server_name != ""~}
          originServerName: ${config.origin_server_name}
%{endif~}
%{if config.no_tls_verify~}
          noTLSVerify: true
%{endif~}
%{if config.http_host_header != ""~}
          httpHostHeader: ${config.http_host_header}
%{endif~}
%{endif~}
%{endfor~}
      - service: http_status:404
YAML
}
