variable "project_name" {
  description = "Project name for resource naming"
  type        = string
}

variable "environment" {
  description = "Environment name"
  type        = string
}

variable "cloudflare_account_id" {
  description = "Cloudflare account ID"
  type        = string
  sensitive   = true
}

variable "cloudflare_zone_id" {
  description = "Cloudflare zone ID"
  type        = string
}

variable "cloudflare_team_name" {
  description = "Cloudflare Zero Trust team name"
  type        = string
}

variable "domain_suffix" {
  description = "Domain suffix for the OAuth worker"
  type        = string
}
variable "enable_memories_mcp" {
  description = "Route memories-mcp.<domain> through the Worker and give it the memories gateway secret"
  type        = bool
  default     = false
}

variable "memories_gateway_secret" {
  description = "Value the Worker sends as x-memories-gateway; must equal the container's MEMORIES_MCP_SECRET"
  type        = string
  default     = null
  sensitive   = true
}

variable "calibre_gateway_secret" {
  description = "Value the Worker sends as x-calibre-gateway; must equal the container's CALIBRE_MCP_SECRET"
  type        = string
  sensitive   = true
}

variable "library_gateway_secret" {
  description = "Value the Worker sends as x-library-gateway; must equal the library-hall container's LIBRARY_MCP_SECRET"
  type        = string
  sensitive   = true
}

variable "enable_n8n_mcp" {
  description = "Route n8n-mcp.<domain> through the Worker to n8n's instance-level MCP server"
  type        = bool
  default     = false
}

variable "n8n_mcp_token" {
  description = "n8n MCP access token the Worker sends as a Bearer token; required when enable_n8n_mcp is true"
  type        = string
  default     = ""
  sensitive   = true
}

variable "bundle_dir" {
  description = "Directory, relative to the root module, holding the Worker bundle (index.js) that `wrangler deploy --dry-run --outdir` wrote"
  type        = string
  default     = "workers/oauth-gateway/dist"
}

variable "compatibility_date" {
  description = "Workers runtime compatibility date; keep it equal to wrangler.jsonc so `wrangler dev` runs what is deployed"
  type        = string
  default     = "2025-03-10"
}

variable "kv_namespace_id" {
  description = "ID of the OAUTH_KV namespace (grants and tokens); keep it equal to wrangler.jsonc"
  type        = string
  default     = "fcb86910d1474fe2b79f9466cb25025b"
}

variable "allowed_github_logins" {
  description = "Comma-separated GitHub logins that may sign in (ALLOWED_GITHUB_LOGINS); keep it equal to wrangler.jsonc"
  type        = string
  default     = "rainforest-dev"
}

variable "agentmem_banks" {
  description = "Hindsight banks to publish as agentmem-<bank>-mcp.<domain>; each must have a matching entry in workers/oauth-gateway/src/backends.ts. Empty turns agentmem off"
  type        = list(string)
  default     = []
}

variable "agentmem_gateway_key" {
  description = "Hindsight API key the Worker sends as \"Authorization: Bearer <key>\" to agentmem-internal; required when agentmem_banks is not empty"
  type        = string
  default     = ""
  sensitive   = true
}
