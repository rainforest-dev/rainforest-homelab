# The OAuth Worker ("homelab-oauth-gateway"): its code, bindings and custom domains.
#
# Terraform uploads the bundle that `wrangler deploy --dry-run` builds; it does not build it.
# Build it first (workers/oauth-gateway/README.md):
#   cd workers/oauth-gateway && npm ci && npx wrangler deploy --dry-run --outdir dist
# Never `wrangler deploy` this Worker: it would upload a version Terraform does not know about.
#
# GITHUB_CLIENT_ID, GITHUB_CLIENT_SECRET and COOKIE_ENCRYPTION_KEY stay `wrangler secret put`
# secrets. The upload names them as `inherit` bindings, which carry each value over from the
# previous version without Terraform ever holding it; `bindings_inherit = "strict"` fails the
# upload instead of dropping one that is missing.

locals {
  worker_name   = "${var.project_name}-oauth-gateway"
  bundle_path   = "${path.root}/${var.bundle_dir}/index.js"
  bundle_exists = fileexists(local.bundle_path)

  # Keep these equal to `vars` in wrangler.jsonc, which `wrangler dev` reads.
  vars = {
    GITHUB_CALLBACK_URL   = "https://docker-mcp.${var.domain_suffix}/callback"
    ALLOWED_GITHUB_LOGINS = var.allowed_github_logins
  }

  inherited_secrets = ["GITHUB_CLIENT_ID", "GITHUB_CLIENT_SECRET", "COOKIE_ENCRYPTION_KEY"]

  gateway_secrets = merge(
    {
      CALIBRE_GATEWAY_SECRET = var.calibre_gateway_secret
      LIBRARY_GATEWAY_SECRET = var.library_gateway_secret
    },
    var.enable_memories_mcp ? { MEMORIES_GATEWAY_SECRET = var.memories_gateway_secret } : {},
    # The n8n MCP access token (n8n → Settings → Instance-level MCP). The Worker sends it as
    # "Authorization: Bearer <token>" to n8n's /mcp-server/http.
    var.enable_n8n_mcp ? { N8N_MCP_TOKEN = var.n8n_mcp_token } : {},
    # The Hindsight API key. The Worker sends it as "Authorization: Bearer <key>" for every
    # agentmem-<bank>-mcp host.
    length(var.agentmem_banks) > 0 ? { AGENTMEM_API_KEY = var.agentmem_gateway_key } : {},
  )

  # Every binding object has the same keys so the list has one element type.
  bindings = concat(
    [{ type = "kv_namespace", name = "OAUTH_KV", namespace_id = var.kv_namespace_id, text = null }],
    [for name, value in local.vars : { type = "plain_text", name = name, namespace_id = null, text = value }],
    [for name in local.inherited_secrets : { type = "inherit", name = name, namespace_id = null, text = null }],
    [for name, value in local.gateway_secrets : { type = "secret_text", name = name, namespace_id = null, text = value }],
  )

  custom_domains = merge(
    {
      oauth_gateway       = "docker-mcp"
      calibre_mcp_gateway = "calibre-mcp"
      library_mcp_gateway = "library-mcp"
    },
    var.enable_memories_mcp ? { memories_mcp_gateway = "memories-mcp" } : {},
    var.enable_n8n_mcp ? { n8n_mcp_gateway = "n8n-mcp" } : {},
    { for bank in var.agentmem_banks : "agentmem_${bank}_mcp_gateway" => "agentmem-${bank}-mcp" },
  )
}

resource "cloudflare_workers_script" "oauth_gateway" {
  account_id  = var.cloudflare_account_id
  script_name = local.worker_name

  main_module    = "index.js"
  content_file   = local.bundle_path
  content_sha256 = local.bundle_exists ? filesha256(local.bundle_path) : "missing" # the precondition explains

  compatibility_date  = var.compatibility_date
  compatibility_flags = ["nodejs_compat", "global_fetch_strictly_public"]

  bindings         = local.bindings
  bindings_inherit = "strict"

  observability = {
    enabled = true
  }

  lifecycle {
    precondition {
      condition     = local.bundle_exists
      error_message = "No Worker bundle at ${local.bundle_path}. Build it: cd workers/oauth-gateway && npm ci && npx wrangler deploy --dry-run --outdir dist"
    }
    precondition {
      condition     = length(var.agentmem_banks) == 0 || var.agentmem_gateway_key != ""
      error_message = "agentmem_banks is set but agentmem_gateway_key is empty: the Worker would answer 503 on every agentmem host."
    }
  }
}

# Custom domains for the OAuth Worker. Creating one is an upsert (PUT /workers/domains), so
# taking over the hostnames the v4 cloudflare_workers_domain resources attached is not an outage.
resource "cloudflare_workers_custom_domain" "this" {
  for_each = local.custom_domains

  account_id = var.cloudflare_account_id
  zone_id    = var.cloudflare_zone_id
  hostname   = "${each.value}.${var.domain_suffix}"
  service    = cloudflare_workers_script.oauth_gateway.script_name
}

# Cloudflare provider v5 has neither cloudflare_workers_domain nor cloudflare_workers_secret.
# Drop them from state without touching Cloudflare: the domains are re-attached above and the
# secrets become secret_text bindings on the script.
removed {
  from = cloudflare_workers_domain.oauth_gateway
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_workers_domain.calibre_mcp_gateway
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_workers_domain.memories_mcp_gateway
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_workers_domain.n8n_mcp_gateway
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_workers_domain.library_mcp_gateway
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_workers_secret.memories_gateway
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_workers_secret.calibre_gateway
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_workers_secret.library_gateway
  lifecycle {
    destroy = false
  }
}

removed {
  from = cloudflare_workers_secret.n8n_mcp_token
  lifecycle {
    destroy = false
  }
}
