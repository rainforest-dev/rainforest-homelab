# Cloudflare Tunnel Module

This Terraform module creates and manages a Cloudflare Zero Trust Tunnel for secure external access to Kubernetes services without exposing your home IP address.

## Overview

The module provides:
- **Cloudflare Tunnel**: Secure outbound-only connection to Cloudflare's edge
- **DNS Records**: Automatic CNAME records for all services
- **Zero Trust Authentication**: Optional email-based access control
- **Kubernetes Deployment**: cloudflared pods running in your cluster
- **SSL Certificates**: Automatic HTTPS certificates from Cloudflare

## Architecture

```
Internet → Cloudflare Edge → Tunnel → cloudflared pods → Kubernetes Services
```

## Features

- ✅ **Zero Trust Security**: Email domain verification for service access
- ✅ **Automatic SSL**: Real certificates with perfect forward secrecy
- ✅ **Hidden IP**: Your home IP is never exposed
- ✅ **Global CDN**: Fast access via Cloudflare's worldwide network
- ✅ **DDoS Protection**: Enterprise-grade protection included
- ✅ **Resource Limits**: CPU/memory constraints for stability

## Requirements

| Name | Version |
|------|---------|
| terraform | >= 1.8 |
| cloudflare | ~> 5.30 |
| kubectl | ~> 1.14 |
| random | ~> 3.0 |

## Providers

| Name | Version |
|------|---------|
| cloudflare | ~> 5.30 |
| kubectl | ~> 1.14 |
| random | ~> 3.0 |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|----------|
| project_name | Project name for resource naming | `string` | n/a | yes |
| domain_suffix | Domain suffix for services | `string` | n/a | yes |
| cloudflare_account_id | Cloudflare account ID | `string` | n/a | yes |
| cloudflare_api_token | Cloudflare API token with appropriate permissions | `string` | n/a | yes |
| kubernetes_namespace | Kubernetes namespace for tunnel deployment | `string` | `"homelab"` | no |
| allowed_email_domains | List of email domains allowed to access services | `list(string)` | `[]` | no |
| allowed_emails | List of specific email addresses allowed to access services | `list(string)` | `[]` | no |

## Outputs

| Name | Description |
|------|-------------|
| tunnel_id | Cloudflare Tunnel ID |
| tunnel_cname | Cloudflare Tunnel CNAME |
| service_urls | Service URLs accessible via Cloudflare Tunnel |
| zero_trust_applications | Zero Trust application IDs |
| dns_records | DNS record IDs created for services |

## Usage

### Basic Usage (No Authentication)

```hcl
module "cloudflare_tunnel" {
  source = "./modules/cloudflare-tunnel"

  project_name          = "homelab"
  domain_suffix         = "example.com"
  cloudflare_account_id = var.cloudflare_account_id
  cloudflare_api_token  = var.cloudflare_api_token

  # No authentication - services publicly accessible
  allowed_email_domains = []
}
```

### With Zero Trust Authentication

```hcl
module "cloudflare_tunnel" {
  source = "./modules/cloudflare-tunnel"

  project_name          = "homelab"
  domain_suffix         = "example.com"
  cloudflare_account_id = var.cloudflare_account_id
  cloudflare_api_token  = var.cloudflare_api_token

  # Email domain authentication
  allowed_email_domains = ["company.com"]
  allowed_emails        = ["admin@company.com"]
}
```

## Service Configuration

The module automatically creates ingress rules and DNS records for these services:

- **homepage**: `https://homepage.yourdomain.com`
- **flowise**: `https://flowise.yourdomain.com`
- **n8n**: `https://n8n.yourdomain.com`

## Cloudflare Permissions Required

Your API token needs these permissions:
- `Zone:Zone:Read`
- `Zone:DNS:Edit`
- `Account:Cloudflare Tunnel:Edit`
- `Account:Access: Apps and Policies:Edit`

## Zero Trust Setup

1. **Enable Cloudflare Access** at https://dash.cloudflare.com/ → Zero Trust → Settings
2. **Configure email domains** in your terraform variables
3. **Deploy**: `terraform apply`
4. **Test**: Visit any service URL and complete email verification

## Troubleshooting

### Check Tunnel Status
```bash
kubectl logs -n homelab -l app=cloudflared --tail=20
```

### View Configuration
```bash
kubectl get configmap -n homelab cloudflared-config -o yaml
```

### Restart Tunnel
```bash
kubectl rollout restart deployment/cloudflared -n homelab
```

### Common Issues

**"Email verification not working"**
- Check that Zero Trust is enabled in Cloudflare dashboard
- Verify email domain is correctly configured
- Ensure API token has Access permissions

**"Service not accessible"**
- Check ingress rules in tunnel configuration
- Verify DNS records are created
- Confirm Kubernetes service is running

**"Tunnel not connecting"**
- Check cloudflared pod logs
- Verify credentials secret exists
- Confirm Cloudflare account has tunnel quota

## Security Considerations

- **API tokens are sensitive** - mark as `sensitive = true` in variables
- **Email domains control access** - use specific domains for production
- **Tunnel secrets are encrypted** - stored securely in Kubernetes secrets
- **Resource limits prevent abuse** - CPU/memory constraints applied

## Cost Considerations

- **Cloudflare Tunnel**: Free for personal use
- **Zero Trust**: Free for up to 50 users
- **DNS**: Included with domain registration
- **SSL Certificates**: Free via Cloudflare

## Maintenance

### Update cloudflared Image
```bash
kubectl set image deployment/cloudflared cloudflared=cloudflare/cloudflared:latest -n homelab
kubectl rollout status deployment/cloudflared -n homelab
```

### Rotate Tunnel Secret
```bash
terraform taint random_password.tunnel_secret
terraform apply -target="module.cloudflare_tunnel"
```

### Add New Service
1. Add ingress rule to `cloudflare_zero_trust_tunnel_cloudflared_config`
2. Add to DNS records `for_each` list
3. Add to Zero Trust applications (if authentication needed)
4. Run `terraform apply`</content>
<parameter name="filePath">/Users/rainforest/Repositories/rainforest-homelab/modules/cloudflare-tunnel/README.md

## Cloudflare Tunnel Configuration

**IMPORTANT**: The repository uses a **centralized service configuration pattern** via `locals.tf`. All service configurations are defined in one place and automatically propagate to tunnel ingress, DNS records, and Zero Trust policies.

**To add a new service:**

1. **Add service configuration to `locals.tf`**:
```hcl
services = merge(
  # ... existing services ...

  var.enable_my_service ? {
    "my-service" = {
      hostname    = "my-service"
      service_url = "http://my-service.homelab.svc.cluster.local:8080"
      enable_auth = true  # Enable Zero Trust authentication
      type        = "kubernetes"  # or "docker" for Docker containers
    }
  } : {},
)
```

2. **The `cloudflare-tunnel` module automatically creates**:
   - Tunnel ingress rules (from `service_url`)
   - DNS CNAME records (from `hostname`)
   - Zero Trust applications (when `enable_auth = true` and email domains configured)

**Service Configuration Options:**
- `hostname`: Subdomain for the service (e.g., "my-service" → "my-service.yourdomain.com")
- `service_url`: Internal service URL (Kubernetes service or Docker host)
- `enable_auth`: Enable/disable Zero Trust authentication
- `type`: "kubernetes" or "docker" (for documentation)
- `internal`: Set to `true` to skip DNS record creation and the Access application (for OAuth Worker proxy pattern)
- `path`: Regex the request path must match. Several entries may share a `hostname`: each
  hostname's path rules are emitted before its catch-all (no `path`), whatever their key order.
  Give every entry after the first on a hostname `internal = true`, so the hostname gets one DNS
  record and one Access application, which covers all its paths.

**For Docker containers**, use `host.docker.internal` to route to Docker host:
```hcl
service_url = "http://host.docker.internal:8083"  # For Docker containers
```

**For Kubernetes services**, use the internal DNS format:
```hcl
service_url = "http://service-name.homelab.svc.cluster.local:port"
```

This pattern ensures consistency and eliminates the need to update multiple locations when adding services.

- `http_host_header`: Rewrite the `Host` sent to the origin. Needed by origins that
  reject unexpected `Host` values — see the Docker MCP Gateway's DNS-rebinding guard.
- `origin_server_name`: SNI and certificate name for an `https://` origin. cloudflared verifies
  every HTTPS origin, and it dials the cluster DNS name, which is not on the certificate, so set
  the public hostname here (Teleport's `tp` entry does). Never set `noTLSVerify` instead.
- `no_tls_verify`: skip that check. Only `tp` uses it, and only with `teleport_direct_access = false`,
  when Teleport has no cert-manager certificate and serves a self-signed one. With direct access on,
  the tunnel path to Teleport depends on that Certificate being Ready: a failed DNS-01 issuance or
  renewal makes `tp` 502 through Cloudflare too (`kubectl get certificate -n homelab`).

**⚠️ The remote tunnel config overrides the ConfigMap — edit the right one.**

Ingress is defined in **two** places in `modules/cloudflare-tunnel/main.tf`:

| Resource | Authoritative? |
|---|---|
| `cloudflare_zero_trust_tunnel_cloudflared_config.homelab` (API-managed) | **YES** |
| `kubectl_manifest.cloudflared_config` (the `cloudflared-config` ConfigMap) | No |

The Deployment passes `--config /etc/cloudflared/config/config.yaml`, which makes
the ConfigMap *look* authoritative. It is not: this tunnel has a remote
configuration, and cloudflared fetches and applies that instead, logging
`Updated to new configuration ... version=N` at startup. **Editing only the
ConfigMap silently does nothing** — a live `kubectl patch` of it was verified to
have zero effect. Per-route options must go in the remote config resource, which
means a `terraform apply`. Both are kept in sync so the local file is correct if
the remote config is ever removed.

To see what cloudflared is actually serving:
```bash
kubectl logs -n homelab -l app=cloudflared --tail=100 | grep -o "Updated to new configuration.*version=[0-9]*"
```

**Cloudflare Tunnel Features:**
- **Automatic SSL**: Real certificates from Cloudflare for all services
- **Zero Trust Ready**: Email authentication for sensitive services  
- **Global CDN**: Fast access via Cloudflare's global network
- **DDoS Protection**: Enterprise-grade security included
- **Hidden Infrastructure**: Home IP never exposed
- **High Availability**: Multiple tunnel connections for redundancy


## Zero Trust Authentication (2-Step Deployment)

**Step 1: Basic deployment** (no authentication required)
- Deploy with empty `allowed_email_domains = []` in `terraform.tfvars`
- Services are publicly accessible via HTTPS with real SSL certificates
- Perfect for testing and initial setup

**Step 2: Enable authentication** (optional but recommended)
1. **Enable Cloudflare Access**:
   - Go to https://dash.cloudflare.com/ → Zero Trust → Settings
   - Enable "Access" (requires billing info, but Zero Trust is free for up to 50 users)
2. **Configure authentication** in `terraform.tfvars`:
   ```hcl
   # Option A: Domain-specific (recommended for security)
   allowed_email_domains = ["yourdomain.com"]  # Only allow emails from your domain
   allowed_emails        = []                  # Or specific emails if needed
   
   # Option B: Public email providers (less secure)
   allowed_email_domains = ["gmail.com"]       # Allow any Gmail addresses
   allowed_emails        = ["user@domain.com"] # Specific emails
   ```
3. **Deploy authentication**: `terraform apply`

**Zero Trust Features:**
- **Email Verification**: Users must verify their email before accessing services
- **Session Management**: 24-hour sessions (configurable)
- **CORS Support**: Modern web applications work properly
- **Domain Restrictions**: Limit access by email domain or specific addresses
- **Access Policies**: Granular control per service
