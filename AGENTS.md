# AGENTS.md

Project instructions for every coding agent (Claude Code, Codex, Antigravity, Hermes). `CLAUDE.md`
only imports this file. Keep it to what every task needs; runbooks live beside the code they
describe, in the files below.

## Read before you change

Read the file for the area you touch before editing it or advising on it.

| Area | Runbook |
|---|---|
| Tunnel routes, hostnames, Zero Trust | `modules/cloudflare-tunnel/README.md` |
| Docker MCP Gateway: transport, `Host` header, profile, secrets, adding a server | `configs/docker-mcp-gateway/README.md` |
| OAuth Worker: build, bindings, MCP client sign-in | `workers/oauth-gateway/README.md` |
| MCP backends behind the Worker | `modules/personal-memories/`, `modules/personal-calibre/`, `modules/library-hall/`, `modules/hindsight/`, `modules/n8n/` (`README.md` in each) |
| Library site and its paths; notebooks | `modules/library-hall/README.md`, `modules/personal-notebook/README.md` |
| n8n shared inbox and T7 growth; workflows | `modules/n8n/README.md`, `configs/n8n/README.md` |
| Garage (S3 for backups); Postgres | `modules/garage/README.md`, `modules/postgres/README.md` |
| Where Kubernetes data lives, moving a PVC | `docs/kubernetes-data.md` |
| Whisper and Qwen3-ASR (`asr-mlx`) | `modules/whisper/README.md` |
| Monitoring: Mac, Kubernetes, Windows PC | `modules/grafana-alloy/README.md`, `modules/k8s-monitoring/README.md`, `modules/windows-alloy/README.md` |
| Windows GPU services; Teleport; tbot | `modules/windows-gpu-services/README.md`, `modules/teleport/README.md`, `modules/tbot-agent/README.md` |

## Traps that fail silently or lose data

- **Tunnel:** the API-managed `cloudflare_zero_trust_tunnel_cloudflared_config` is authoritative.
  Editing only the `cloudflared-config` ConfigMap does nothing.
- **MCP gateway:** streamable HTTP at `/mcp` only, and it answers 403 unless `Host` is
  `localhost:3101` or `127.0.0.1:3101`, so its route needs `http_host_header`. A `307` or `401` does
  not prove that the backend works. Never probe `initialize` with empty `params`: it crashes the gateway.
- **launchd:** `kickstart` does not re-read an edited plist; use `bootout` then `bootstrap`.
- **OAuth Worker:** Terraform uploads it. Never `wrangler deploy`; build `dist/` before the plan.
- **Backends on `127.0.0.1`:** keep container ports published on loopback; the tunnel still reaches them.
- **Docker Desktop:** changing the Virtual Machine Manager wipes Kubernetes. Stateful data belongs
  on a T7 path, never in a provisioner-made PVC, and without Unix sockets.
- **Postgres:** never replace `random_password.postgres_password`, and never start a new major
  version on an old data directory.
- **shared-inbox:** after touching the workflow, check that n8n's `binaryData` on the T7 stops growing.

## Repository Overview

This is a Terraform-based homelab infrastructure repository that deploys various self-hosted applications to a Kubernetes cluster using Helm charts and custom manifests. The setup uses Docker Desktop as the local Kubernetes environment with **Cloudflare Tunnel** for secure external access with automatic SSL certificates and optional Zero Trust authentication.

## Architecture

### Core Components
- **Terraform**: Infrastructure as Code for managing Kubernetes resources
- **Helm**: Package manager for Kubernetes applications
- **Cloudflare Tunnel**: Secure external access with automatic SSL certificates
- **cloudflared**: Tunnel client running in Kubernetes for secure connectivity
- **Docker Desktop**: Local Kubernetes cluster (context: `docker-desktop`)
- **Docker Volumes**: Managed persistent storage for applications

### Module Structure
Each service is organized as a Terraform module in `modules/`:
- `cloudflare-tunnel/`: Cloudflare Tunnel for secure external access with SSL certificates
- `postgres/`: PostgreSQL from the Docker Official Image (n8n's database)
- `volume-management/`: Docker volume management for persistent storage
- Application modules: `n8n/`, `whisper/`, `personal-calibre/`, `personal-notebook/`, `personal-memories/`, `library-hall/`, `rss-manager/`, `pomodoro/`
- AI/ML services: `whisper/` (Speech-to-Text API using faster-whisper)
- Shared agent memory: `hindsight/` (Hindsight, agentmem)
- Object storage: `garage/` (S3 for the backups, data on the T7)
- Teleport Machine ID: `tbot-agent/` (launchd tbot; agent identity that reaches only the Tainan NAS, see its README)
- Windows PC: `windows-alloy/` (native Grafana Alloy), `windows-gpu-services/` (ComfyUI, Ollama, GPU Whisper), both installed over SSH

### Standardized Module Structure
All modules follow a consistent structure:
- `main.tf`: Main resource definitions
- `variables.tf`: Input variables with defaults
- `outputs.tf`: Output values for resource information
- `versions.tf`: Provider version constraints (where needed)

### Service Architecture
- All services run in the `homelab` namespace 
- Services use configurable domain suffix (example: `rainforest.tools`)
- Cloudflare Tunnel handles SSL termination and routing via tunnel configuration
- cloudflared pods provide secure connectivity between Cloudflare Edge and Kubernetes services
- Docker proxy container provides secure Docker socket access
- Docker volumes provide managed persistent storage

### Cloudflare Tunnel Flow
1. **Client Request**: Device queries `homepage.yourdomain.com`
2. **Cloudflare DNS**: Resolves to Cloudflare Edge servers
3. **Cloudflare Edge**: Routes to your Cloudflare Tunnel
4. **cloudflared pods**: Receive tunnel traffic and route to Kubernetes services
5. **Service Response**: Returns through encrypted tunnel with automatic SSL

## Common Commands

### Terraform Operations (2-Step Deployment)

**Step 1: Basic Cloudflare Tunnel setup**
```bash
# Initialize and deploy basic tunnel (no authentication)
terraform init
terraform plan
terraform apply
```

**Step 2: Enable Zero Trust authentication (optional)**
```bash
# After enabling Access in Cloudflare dashboard and configuring allowed_email_domains
terraform plan
terraform apply
```

**General operations**
```bash
# Destroy infrastructure
terraform destroy

# Format and validate
terraform fmt
terraform validate
```

### Kubernetes Operations
```bash
# Check cluster context (should be docker-desktop)
kubectl config current-context

# View running services
kubectl get pods -n homelab
kubectl get services -n homelab

# Check cloudflared tunnel status  
kubectl get pods -n homelab -l app=cloudflared
kubectl logs -n homelab -l app=cloudflared

# Get PostgreSQL password
echo $(kubectl get secret --namespace homelab homelab-postgresql-auth -o jsonpath="{.data.postgres-password}" | base64 --decode)
```

### Cloudflare Tunnel Operations
```bash
# Check tunnel connectivity
kubectl logs -n homelab -l app=cloudflared --tail=20

# View tunnel configuration
kubectl get configmap -n homelab cloudflared-config -o yaml

# Test internal service connectivity
kubectl run test-pod --rm -it --restart=Never --image=curlimages/curl -- curl -I http://homelab-homepage.homelab.svc.cluster.local:3000

# Check tunnel credentials
kubectl get secret -n homelab cloudflare-tunnel-credentials

# View tunnel metrics (if enabled)
kubectl port-forward -n homelab -l app=cloudflared 2000:2000
# Then visit http://localhost:2000/metrics

# Test external DNS resolution
dig homepage.yourdomain.com
nslookup homepage.yourdomain.com 8.8.8.8
```

### Docker Volume Operations
```bash
# List all project volumes
docker volume ls --filter label=project=homelab

# Inspect a specific volume
docker volume inspect homelab-personal-calibre-app-data

# Backup a volume
docker run --rm -v homelab-personal-calibre-app-data:/data -v $(pwd):/backup alpine tar czf /backup/calibre-backup.tar.gz -C /data .

# Restore a volume
docker run --rm -v homelab-personal-calibre-app-data:/data -v $(pwd):/backup alpine tar xzf /backup/calibre-backup.tar.gz -C /data
```

### Service Access
Services are available at (using `rainforest.tools` domain):

**All Services (via Cloudflare Tunnel with HTTPS):**
- `https://homepage.yourdomain.com` - Homepage dashboard with all services
- `https://flowise.yourdomain.com` - Flowise AI workflows
- `https://n8n.yourdomain.com` - n8n automation platform
- `https://library.yourdomain.com` - Library (calibre, notebooks, reading room)
- `https://whisper.yourdomain.com` - Whisper STT (Speech-to-Text) API
- `https://docker-mcp.yourdomain.com` - Docker MCP Gateway (managed gateway via launchd, host port 3101)

**Local Development Access:**
- Use `kubectl port-forward` for internal service access during development

**Cloudflare Tunnel Benefits:**
- Real SSL certificates from Cloudflare (trusted by all browsers)
- Global CDN access via Cloudflare's network
- Hidden home IP address (enhanced security)
- DDoS protection and enterprise-grade security
- Optional Zero Trust authentication
- Works from any internet connection worldwide

Note: Domain suffix is configurable via `domain_suffix` variable in `terraform.tfvars`

## Development Patterns

### Adding New Services
1. Create new module directory in `modules/[service-name]/`
2. Create standardized module files:
   - `main.tf`: Main resource definitions
   - `variables.tf`: Standard variables (project_name, environment, etc.)
   - `outputs.tf`: Resource outputs including service_url
   - `versions.tf`: Provider constraints (if needed)
3. Add service to main `main.tf` as a module with standard variables
4. **Add ingress rule in `modules/cloudflare-tunnel/main.tf`** to tunnel configuration
5. **Add DNS record in `modules/cloudflare-tunnel/main.tf`** to services list
6. **Add Zero Trust app in `modules/cloudflare-tunnel/main.tf`** for authentication (optional)
7. For persistent storage, use the `volume-management` module
8. Run `terraform plan` and `terraform apply`

Note: New services automatically get SSL certificates and DNS records via Cloudflare

### Configuration Management
- **Centralized Variables**: Common settings defined in root `variables.tf`
- **Environment Configuration**: Use `terraform.tfvars` for environment-specific values
- **Module Variables**: Each module has standardized variables for consistency
- **Feature Flags**: Enable/disable services using `enable_*` variables
- **Resource Sizing**: Standardized CPU, memory, and storage limits
- **Sensitive Data**: Use Terraform sensitive variables for secrets

## Important Notes

- The repository uses Docker Desktop's local Kubernetes cluster
- All HTTP traffic is automatically redirected to HTTPS via Cloudflare
- Cloudflare Tunnel provides secure external access with real SSL certificates
- Global CDN access enables fast connectivity from anywhere
- Docker socket access is secured through a proxy container
- PostgreSQL service provides shared database functionality
- Docker volumes provide persistent storage with backup/restore capabilities
- All modules follow standardized variable and output patterns
- Feature flags allow selective service deployment

## Security Considerations

- **Cloudflare API Credentials**: The `cloudflare_api_token` and `cloudflare_account_id` variables are marked as sensitive in Terraform
- **Tunnel Security**: Runs with minimal privileges, non-root user, and read-only filesystem
- **Network Isolation**: Home IP address is completely hidden from the internet
- **HTTPS Everywhere**: All traffic encrypted end-to-end through Cloudflare tunnels with automatic SSL termination
- **Zero Trust Ready**: Optional email authentication for additional security layers
- **DDoS Protection**: Enterprise-grade protection via Cloudflare's global network
- **Whisper API Access**: Protected by Cloudflare Zero Trust authentication (recommended for production)
