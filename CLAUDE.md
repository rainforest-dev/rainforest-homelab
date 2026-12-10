# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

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
- `postgres/`: PostgreSQL from the Docker Official Image (n8n's database); `postgresql/` is the Bitnami release it replaces, see "Postgres"
- `volume-management/`: Docker volume management for persistent storage
- Application modules: `n8n/`, `whisper/`, `personal-calibre/`, `personal-notebook/`, `personal-memories/`, `library-hall/`, `rss-manager/`, `pomodoro/`
- AI/ML services: `whisper/` (Speech-to-Text API using faster-whisper)
- Object storage: `garage/` (S3 for the backups, data on the T7), replacing `minio/` (being retired, see "Object storage: MinIO to Garage")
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
echo $(kubectl get secret --namespace homelab homelab-postgresql -o jsonpath="{.data.postgres-password}" | base64 --decode)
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

### Cloudflare Tunnel Configuration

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

## Docker MCP Gateway (Grafana, GitHub, and more)

The Docker MCP Gateway aggregates many MCP servers (Grafana, GitHub, Obsidian,
Notion, memory, terraform, …) behind one SSE endpoint, exposed at
`https://docker-mcp.rainforest.tools` via the Cloudflare Tunnel + OAuth Worker.

**Architecture: the gateway is a launchd host service, NOT a Terraform container.**
It runs `docker mcp gateway run --profile default --transport streaming --port 3101
--host 127.0.0.1 --allow-unauthenticated`. This is the *managed* gateway — it executes on
the host, so it reads config from the Docker Desktop `default` profile and secrets from
the macOS Keychain (via `docker-credential-desktop`). A plain `docker run` container
cannot reach the Keychain, which is why the retired standalone container had to keep
plaintext secrets in `~/.docker/mcp/config.yaml`.

- **Plist (version-controlled):** `configs/docker-mcp-gateway/com.homelab.docker-mcp-gateway.plist`
- **Install:** `cp` it to `~/Library/LaunchAgents/`, then `launchctl load -w <plist>`
- **Port:** listens on `3101` (host). Tunnel route `docker-mcp-internal` in `locals.tf`
  points at `host.docker.internal:3101`. `--host 127.0.0.1` is enough: Docker Desktop
  forwards `host.docker.internal` to the host's loopback (verified 2026-10-06 from a
  busybox pod in `homelab`), so the tunnel reaches it and the LAN does not.
- **Restart after a profile/Keychain change:** `launchctl kickstart -k gui/$(id -u)/com.homelab.docker-mcp-gateway`
- **Reload after editing the plist:** `kickstart` does **not** re-read the plist from
  disk — it restarts from launchd's in-memory job definition, so the gateway keeps
  running the old arguments while appearing to succeed. Use:
  ```bash
  launchctl bootout gui/$(id -u)/com.homelab.docker-mcp-gateway 2>/dev/null
  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.homelab.docker-mcp-gateway.plist
  ```
  Then confirm with `ps -o command= -p "$(pgrep -f 'mcp gateway run' | head -1)"`.
- **Logs:** `~/Library/Logs/docker-mcp-gateway.log`

### Transport: streamable HTTP only

The gateway serves **streamable HTTP at `/mcp`**. `docker mcp gateway run
--transport` takes a **single** value (`stdio|sse|streaming`) — it is not a
multiplexer, so SSE and streaming cannot coexist on one process. Clients must use
`"type": "http"` with the `/mcp` path.

**Gotcha — the redirect makes failures look like successes.** The redirect is
symmetric: an SSE gateway 307s `/mcp` → `/sse`, and a streaming gateway 307s
`/sse` → `/mcp`. A stale SSE client therefore does *not* get a clean 404. It
follows the redirect into a transport it cannot speak and fails obscurely. When
debugging a client, never read a `307` as "the endpoint works".

**Gotcha — never probe with `"params":{}`.** Gateway v0.43.3 has an upstream bug:
`telemetry.RecordInitialize` (`pkg/telemetry/telemetry.go:549`) dereferences
`clientInfo` without a nil check, so an `initialize` with empty params SIGSEGVs
the gateway process. This was invisible under SSE (the 307 fires before the body
is parsed) but crashes the streaming server, and `KeepAlive` restarts it — which
looks exactly like "streaming is broken". Always send a full `protocolVersion` +
`capabilities` + `clientInfo`. Real clients do. Unauthenticated internet requests
cannot reach this: the OAuth Worker returns 401 first. LAN access to `:3101` can,
which is the pre-existing accepted risk of `--allow-unauthenticated`.

**Gotcha — streaming validates the `Host` header (DNS-rebinding guard).** The
streaming transport accepts only `localhost:<port>` and `127.0.0.1:<port>` as
`Host`; anything else gets `403 Forbidden: invalid Host header "<value>"`.
Measured against `:3101`:

| `Host` | Result |
|---|---|
| `localhost:3101`, `127.0.0.1:3101` | `200` |
| `docker-mcp-internal.rainforest.tools` | `403` |
| `host.docker.internal:3101` | `403` |

cloudflared forwards the public hostname, so the tunnel route **must** rewrite it.
`locals.tf` sets `http_host_header = "localhost:3101"` on `docker-mcp-internal`
for exactly this. SSE had no such check, so this only appears after a cutover to
streaming — and it fires *after* OAuth succeeds, which is why a client like Spark
fails late and opaquely. A `401` from the public endpoint proves only that the
Worker is guarding the route; it does **not** prove the backend is reachable.
Verify the authenticated path separately.

**OAuth Worker discovery (`@cloudflare/workers-oauth-provider` 1.x).** Each host
(`docker-mcp`, `calibre-mcp`, `memories-mcp`) is its own issuer and protected resource
(`https://<host>/mcp`), served by a separate provider instance in one Worker over the shared
`OAUTH_KV`. A token is bound to the host it was issued for and is refused on the others. Each
host serves RFC 8414 metadata at `/.well-known/oauth-authorization-server` and RFC 9728 metadata
at `/.well-known/oauth-protected-resource/mcp` (and at the bare path); the `401` challenge names
it with `resource_metadata=`. PKCE is S256 only, DCR stays at `/register` with no client expiry,
and Client ID Metadata Documents are on, which needs the `global_fetch_strictly_public`
compatibility flag. Only `/mcp` is proxied; `/sse` and `/messages` are gone. Any other hostname,
including `workers.dev`, gets 404. Grants and tokens written by 0.0.6 keep working: an unbound
token is bound to the host it is presented on, at its next refresh.

Gemini Spark never needed PRM: it fell back to `/.well-known/oauth-authorization-server` and DCR
under 0.0.6 (verified 2026-08-01), and both still answer.

**Add to Gemini Spark:** gemini.google.com/apps → Custom apps for Spark → Add a
custom app → `https://docker-mcp.rainforest.tools/mcp`.

### Config and secrets (profile + Keychain, never in git)

Config values live in the `default` profile; secrets live in the Keychain:

```bash
# Config (non-secret) — profile
docker mcp profile config default --set grafana.url=http://<PI_IP>:30080

# Secrets — Keychain (value from stdin, never echoed)
printf '<grafana-viewer-token>' | docker mcp secret set grafana.api_key

# Inspect (secrets show as redacted / not printed)
docker mcp profile config default --get-all
docker mcp secret ls
```

Verify a server end-to-end (host CLI reads the same profile + Keychain):

```bash
docker mcp tools call --gateway-arg="--servers=grafana" list_datasources
```

### n8n is not in the gateway

The catalog `n8n` server (n8n-mcp) was removed from the `default` profile on 2026-12-05: it could
not create workflows (a Zod 4 bug), and the official n8n MCP (see "n8n MCP (official, behind the
OAuth Worker)") replaces it. Its `n8n.api_url` config and `n8n.api_key` Keychain secret went with
it. The `homelab-n8n` Service stays `type = LoadBalancer`: LAN webhooks (`ha-events`,
`inbox-upload`, `home-query`) and `memories-auto-import` reach n8n on the Mac's port 5678.

How it was removed (to redo on a rebuilt Mac, or to check):

```bash
docker mcp profile server remove default --name n8n
docker mcp profile tools default --enable memory.search_nodes
docker mcp secret rm n8n.api_key
launchctl kickstart -k gui/$(id -u)/com.homelab.docker-mcp-gateway
docker mcp profile show default    # n8n is gone; memory lists search_nodes
```

### Grafana specifics

Grafana runs on the Raspberry Pi. Use a **Viewer** (read-only) service-account
token; the gateway exposes all tools including writes, so a read-only token is the
guard against accidental mutation. Never point `grafana.url` at
`gfn.rainforest.tools` — that goes through Cloudflare Access and the MCP server
chokes on the login HTML. The `default` profile holds
`grafana.url = http://<PI_IP>:30080`, pointing straight at the Pi.

#### History: containers could not reach the LAN (2026-05 to 2026-09)

For four months containers on this Mac could not reach any LAN host, so
`grafana.url` had to go through an SSH tunnel on `host.docker.internal` instead of
the Pi's address. The cause was a macOS bug, not Docker Desktop and not this
homelab: [docker/for-mac#7836](https://github.com/docker/for-mac/issues/7836) was
opened as a Docker 4.57.0 regression and closed on 2026-05-01 with that attribution
overturned (26.0.1 fine, 26.2 to 26.3.x broken, 26.4.1 fixed). A host-side capture
settled it: probing `:30080` from the host put 10 packets on `en1`, the same probe
from a container put 0 there, so the drop happened inside the Mac. Downgrading
Docker Desktop did not help and is not worth trying.

**Fixed as of build `26A428`.** Verified 2026-09-18: a container pings the Pi with
0% packet loss and gets `200` from both `:30080` and `:30090`. The workaround was
removed the same day. The launchd agent `com.homelab.grafana-tunnel`,
`configs/grafana-tunnel/`, the `Host rpi5-tunnel` block in `~/.ssh/config`, and the
pinned key on both machines are all gone.

No release note announces this fix, so test it after any macOS update:

```bash
docker run --rm alpine ping -c1 -W2 <a_LAN_host>   # reply = fine, loss = regressed
```

**If it regresses, reach for `ssh -N` under launchd, not a forwarder script.** macOS
Local Network privacy gates generic interpreters: a Python relay under launchd
failed every upstream connect with `[Errno 65] No route to host`, while the same
script from an interactive shell worked. `/usr/bin/ssh` is an Apple-signed platform
binary and is not gated that way — a launchd-spawned ssh got as far as
`Permission denied (publickey)`, and an auth rejection proves the TCP connection
completed.

To re-check whether the container-to-LAN path itself is at fault, capture on the
host while probing once from a container and once from the host:

```bash
sudo tcpdump -i en1 -nn "host <PI_IP> and tcp port 30080"
```

Packets from the host probe and none from the container means the drop is inside
the Mac. The retired tunnel's full recipe (launchd plist, the key pinned to one
forwarded port, the `~/.ssh/config` block) is recoverable with
`git log --all --diff-filter=D -- configs/grafana-tunnel/` (then `git show <commit>^:<path>`). Only
one process may bind `:30080`, so a leftover agent would race a rebuilt tunnel.

**The same gating hits agent sessions, and that part is not fixed.** Measured
2026-09-18 from a process tree without the Local Network grant (a Claude Code
session under tmux): `kubectl` and `helm` against the Pi's `:6443` both fail with
`dial tcp <PI_IP>:6443: connect: no route to host`, and a `terraform apply` whose
kubernetes provider talks to that address fails the same way, while `/usr/bin/curl`
reaches it (`401`, so the API is up) and a container reaches it too. Grant the
terminal app Local Network access to fix it properly, or forward per command —
the API certificate includes `127.0.0.1`, and loopback is never gated:

```bash
ssh -f -N -o ExitOnForwardFailure=yes -L 16443:127.0.0.1:6443 rpi5
sed -E 's#server: https://[^:]+:6443#server: https://127.0.0.1:16443#' \
  ~/.kube/config-raspberrypi-5 >| /tmp/k3s.kubeconfig
# kubectl --kubeconfig /tmp/k3s.kubeconfig get nodes
# terraform apply ... -var "k8s_config_path=/tmp/k3s.kubeconfig"
pkill -f 'L 16443:127.0.0.1:6443'; rm -f /tmp/k3s.kubeconfig
```

### Shared inbox

The iCloud `Inbox/` folder (`inbox_host_path`) is the only iCloud path mounted into n8n; the
`shared-inbox` workflow routes `Inbox/bujo` and `Inbox/voice`, and `Inbox/memories` is the
memories auto-import drop folder. Agents reach it through the official n8n MCP;
there is no inbox-specific MCP server. See `configs/n8n/README.md` (`shared-inbox.json`).

`shared-inbox` runs every 2 minutes and its file nodes store every file they read as n8n binary
data on the T7 (`homelab-data/n8n/binaryData`). With executions never pruned that reached 113 GB
in four days, filled the T7, and turned the Docker VM disk read-only (2026-10-17). The workflow
now saves only failed executions (`saveDataSuccessExecution: none`), and n8n prunes executions
and their binary data after `executions_max_age_hours` (72).

That does not bound it while files sit in `Inbox/`. Every run reads every file there in full
(the ledger filters afterwards), and n8n 2.43 leaves the binary files of an unsaved execution
on disk with no execution row for the prune to find: 47 MB a run, about 34 GB a day, measured
2026-10-19 with three files left in the inbox. The `homelab-n8n-binary-cleanup` CronJob
(`modules/n8n`) deletes execution binary folders older than `binary_data_max_age_minutes` (120)
every hour at :17, which caps the leak at about two hours of runs. Check it with
`kubectl logs -n homelab -l app=n8n-binary-cleanup` and
`du -sh "/Volumes/Samsung T7 Touch/homelab-data/n8n/binaryData"` after touching the workflow.
The live workflow is not deployed from git: compare it with
`n8n export:workflow --id=sharedinbox00001` before assuming the repo's version is running.

### Gotcha: tool-name collisions

The managed gateway refuses to start on a tool-name collision (older gateway versions
silently deduped). `memory` and the old catalog `n8n` server both exposed `search_nodes`, which
was worked around by disabling `memory.search_nodes`; with `n8n` removed (2026-12-05) that is
re-enabled. If two servers collide again, disable one tool with
`docker mcp profile tools default --disable <server>.<tool>`. A `--dry-run` does NOT surface this — the collision
check runs at "loading configuration", after tool listing.

### Adding a new MCP server that needs config or secrets

Recipe for any catalog server (Grafana was done exactly this way):

**1. Find out what it needs.** Two reliable ways to see a server's `config` (non-secret)
and `secrets` keys:
- **Docker Desktop UI** — MCP Toolkit → the server → **Configuration** tab lists
  "Configuration" (config keys) and "Secrets" (secret keys).
- **CLI** — grep the local catalog:
  ```bash
  grep -A30 '^  <server>:' ~/.docker/mcp/catalogs/docker-mcp.yaml | grep -A6 -E 'config:|secrets:'
  ```
  Each `secrets:` entry maps a `name` (e.g. `grafana.api_key`) to an `env` var
  (`GRAFANA_API_KEY`); each `config:` property (e.g. `grafana.url`) becomes an env var too.

**2. Add the server to the profile** (or use the UI "Add to"):
```bash
docker mcp profile server add default --server catalog://mcp/docker-mcp-catalog/<server>
```

**3. Set config values** (non-secret → stored in the profile):
```bash
docker mcp profile config default --set <server>.<key>=<value>
```

**4. Set secrets** (→ macOS Keychain, value via stdin so it is never echoed or shell-logged):
```bash
printf '<secret-value>' | docker mcp secret set <server>.<secret_key>
```

**5. Restart the gateway** to pick up profile/secret changes:
```bash
launchctl kickstart -k gui/$(id -u)/com.homelab.docker-mcp-gateway
```

**6. Verify it loaded and authenticated** (the dry-run log reads the same profile + Keychain
and tolerates unrelated broken servers, unlike a full `tools call`):
```bash
docker mcp gateway run --profile default --dry-run --verbose 2>&1 | grep -iE '<server>:|api_key_set|401|Invalid'
```
Then confirm from a client (Claude Code's `MCP_DOCKER`) by calling one of its tools.

**Networking rule of thumb** for the `*.url` / `*.api_url` config value — the gateway spawns
each server as a container, so the value is resolved *from inside a container*:
- Service on **this Mac's host** (a `docker run -p` container, or a K8s `LoadBalancer`
  service Docker Desktop binds to localhost) → `http://host.docker.internal:<port>`.
  K8s `ClusterIP` is NOT reachable — switch it to `LoadBalancer` first.
- Service on **another machine** (e.g. the Pi) → use its LAN address,
  `http://<PI_IP>:<port>`. This works again as of macOS `26A428`; see
  "Grafana specifics" for the one-liner to re-run after an OS update.
- **Never** point at a `*.rainforest.tools` tunnel URL for the API — Cloudflare Access will
  302-redirect and the MCP server will choke on the HTML.

**Two traps** (both bit us): a full `docker mcp tools call --profile default` fails with
`initialize: EOF` if any profile server is broken (e.g. an unauthorized remote) — isolate
with `--gateway-arg="--servers=<name>"` or use the dry-run above; and `--servers=<name>`
reads `config.yaml`, not the profile, so it won't see profile-set config — the dry-run with
`--profile default` is the faithful check.

## MCP Client Authentication

MCP clients sign in through the OAuth Worker (`workers/oauth-gateway`): they register themselves
with Dynamic Client Registration at `/register`, then the user signs in with GitHub. Only the
logins in `ALLOWED_GITHUB_LOGINS` get a token. Nothing to configure in the client beyond the URL:

```json
{ "mcpServers": { "docker-remote": { "type": "http", "url": "https://docker-mcp.rainforest.tools/mcp" } } }
```

For local development, `http://localhost:3101/mcp` reaches the gateway directly. Never put a
client ID or secret in this file: the repo is public.

### OAuth Worker deploy

`modules/oauth-worker` owns the Worker `homelab-oauth-gateway`: its code
(`cloudflare_workers_script`), bindings and custom domains. Terraform uploads a bundle; it does not
build one, so build before every plan that should ship code changes:

```bash
cd workers/oauth-gateway && npm ci && npx wrangler deploy --dry-run --outdir dist && cd -
terraform plan
```

The plan fails with the build command if `dist/index.js` is missing. `content_sha256` is the
bundle's hash, so an unchanged bundle plans no change.

- **Never `wrangler deploy`** this Worker. It would upload a version Terraform does not know about,
  and the next apply would replace it. `wrangler dev` is fine.
- **Bindings:** `OAUTH_KV`, the `vars` (`GITHUB_CALLBACK_URL`, `ALLOWED_GITHUB_LOGINS`), and the
  gateway secrets as `secret_text` (`CALIBRE_`, `LIBRARY_`, `MEMORIES_GATEWAY_SECRET`,
  `N8N_MCP_TOKEN`). `wrangler.jsonc` keeps the same KV id, vars, compatibility date and flags for
  `wrangler dev`; change both together.
- **GitHub secrets** (`GITHUB_CLIENT_ID`, `GITHUB_CLIENT_SECRET`, `COOKIE_ENCRYPTION_KEY`) stay
  `wrangler secret put` secrets, outside Terraform. The upload names them as `inherit` bindings,
  which carry each value from the previous version; `bindings_inherit = "strict"` fails the upload
  (error 10057) rather than silently dropping one. To rotate one, `wrangler secret put` it.
- **Provider v5** (since 2026-12): requires Terraform 1.8 or later (`moved` across resource
  types, `removed`).
- **Migrating a v4 state to v5** (done 2026-12-05; only a state restored from before that needs
  it): the `removed` blocks cannot run on their own. Terraform still decodes each old instance
  first, and v5 refuses them: zone-scoped `cloudflare_zero_trust_access_policy` ("Cannot migrate
  zone-scoped Access policy without account_id") and `cloudflare_workers_domain` /
  `cloudflare_workers_secret` ("no schema available"). Back up the state and drop them by hand,
  which forgets them without touching Cloudflare, exactly what the `removed` blocks intend:
  ```bash
  cp terraform.tfstate terraform.tfstate.pre-v5-$(date +%Y%m%d-%H%M%S)
  terraform state list \
    | grep -E 'cloudflare_zero_trust_access_policy\.|cloudflare_workers_domain\.|cloudflare_workers_secret\.' \
    | tr '\n' '\0' | xargs -0 terraform state rm
  terraform plan
  ```

## Memories MCP (read-only, behind the OAuth Worker)

Clients connect at `https://memories-mcp.rainforest.tools/mcp`. The Worker routes that
hostname (never `?backend=`) to `https://memories-mcp-internal.rainforest.tools`, whose tunnel
rule matches only `^/mcp$`, so pages, `/media` and `/thumb` stay behind Access on `memories`.

The Worker sends the backend `x-memories-gateway: <secret>` and `X-Forwarded-Login`, and drops
`X-GitHub-Token`, `X-GitHub-User` and `X-Forwarded-User`. The app returns 404 on `/mcp` when
`MEMORIES_MCP_SECRET` is unset and 401 without the right header or a login.

- **Secret:** `random_password.memories_mcp_secret` in the root module. Terraform writes it to
  the Worker as `MEMORIES_GATEWAY_SECRET` (a `secret_text` binding of the Worker script in
  `modules/oauth-worker`) and to the container as `MEMORIES_MCP_SECRET`. Do not
  `wrangler secret put` it by hand. Read it with `terraform output -raw memories_mcp_secret`.
- **Rotate:** `terraform apply -replace='random_password.memories_mcp_secret[0]'` updates both
  sides in one apply (the container is recreated).
- **Port:** the container publishes `3004` on `127.0.0.1` only. A loopback publish is still
  reachable from the cloudflared pod at `host.docker.internal:3004` on Docker Desktop
  (measured 2026-10-04: a pod got `200` from a `127.0.0.1`-published port, the LAN address got
  no answer).
- **Worker routing** lives in `workers/oauth-gateway/src/backends.ts`. After changing it,
  rebuild the bundle and apply (see "OAuth Worker deploy").

### Auto-import (launchd, host)

`modules/memories-auto-import` installs `tools.rainforest.memories-auto-import`, which runs the
monorepo's `auto-import.ts` nightly at 03:30 and on every drop into the iCloud `Inbox/memories` folder.
It runs from a sparse runner checkout pinned to `memories_runner_ref`, never a working copy.
Enable with `enable_memories_auto_import = true` plus the SHA. It needs a one-time Full Disk
Access grant for `node` and the uv Python; the setup and verification steps are in
`modules/memories-auto-import/README.md`.

## Calibre MCP (behind the OAuth Worker)

Clients connect at `https://calibre-mcp.rainforest.tools/mcp`. The Worker routes that hostname
(never `?backend=`) to `https://personal-calibre-internal.rainforest.tools/books/mcp`, under
calibre's base path, whose tunnel rule matches only `^(/books)?/mcp$`; the library UI, `/files`,
`/opds` and `/api/*` stay behind Access. The app also serves `/books/api/mcp`, which no client
uses through the Worker. `/mcp` answers `308` to `/books/mcp`, so a Worker deployed before this
change still reaches it, one redirect later.

The Worker sends `x-calibre-gateway: <secret>` and `X-Forwarded-Login`, and drops
`X-GitHub-Token`, `X-GitHub-User` and `X-Forwarded-User`; calibre never read them. An image that
enforces the header answers 404 on its MCP routes when `CALIBRE_MCP_SECRET` is unset and 401
without the right header or a login. An older image ignores both, so the homelab side can be
applied first.

- **Secret:** `random_password.calibre_mcp_secret`, written to the Worker as
  `CALIBRE_GATEWAY_SECRET` and to the container as `CALIBRE_MCP_SECRET`. Read it with
  `terraform output -raw calibre_mcp_secret`. Rotate with
  `terraform apply -replace='random_password.calibre_mcp_secret'`.
- **Port:** `8082` is published on `127.0.0.1` only, like memories.
- **Semantic search:** embeds through the host's Ollama at `CALIBRE_OLLAMA_URL`
  (`host.docker.internal:11434`, module var `ollama_url`). The app's default model must be pulled
  on the host; with the URL unset, search stays lexical-only.
- **Order:** none since the Worker moved into Terraform: one apply uploads the code and
  `CALIBRE_GATEWAY_SECRET` together. A Worker that routes calibre with a gateway but has no
  `CALIBRE_GATEWAY_SECRET` answers 503.
- **Notebook tools:** calibre still lists the nine notebook tools, but forwards each call to
  personal-notebook (see below) with `x-notebook-gateway` and the caller's login. Without
  `NOTEBOOK_INTERNAL_URL` the tools stay listed and every call says why it cannot run.

- **Readwise Books:** with `readwise_token` set in `terraform.tfvars`, a book page's Readwise Books
  row gets a "Send EPUB" button: calibre uploads the book's EPUB through the Books API
  (`POST /uploads`, PUT, `POST /uploads/complete`, 10 uploads an hour) and logs the delivery.
  Without the token the button answers 503. Nothing is read back from Readwise.

## Library MCP (behind the OAuth Worker)

Clients connect at `https://library-mcp.rainforest.tools/mcp`. The Worker routes that hostname
(never `?backend=`) to `https://library-mcp-internal.rainforest.tools/api/mcp`, whose tunnel rule
matches only `^/api/mcp$`; the hall's pages stay behind Access on `library`. It serves
`search_library`, the hall's merged search over books, notebooks, the rack and the KB, and lists
calibre's book tools and the notebook tools, forwarding each call to `<collection url>/mcp` with
that app's own gateway secret and the caller's login. `calibre-mcp` keeps working for clients
that have not moved.

- **Secret:** `random_password.library_mcp_secret`, written to the Worker as
  `LIBRARY_GATEWAY_SECRET` and to the hall as `LIBRARY_MCP_SECRET`. The hall also gets
  `LIBRARY_BOOKS_MCP_SECRET` (calibre's secret) and `LIBRARY_NOTEBOOKS_MCP_SECRET`. Read it with
  `terraform output -raw library_mcp_secret`.
- **Order:** the hall image with `/api/mcp` (monorepo release), then rebuild the Worker bundle
  and `terraform apply`. A Worker that routes library-mcp with no `LIBRARY_GATEWAY_SECRET`
  answers 503.

## Library (`library.rainforest.tools`)

One hostname, one app per path, one Access application (owned by the `library` entry in
`locals.tf`; the path entries set `internal = true`):

| Path | App | Port |
|---|---|---|
| `^/(books\|opds)(/\|$)` | personal-calibre (Next `basePath: /books`) | 8082 |
| `^/notebooks(/\|$)` | personal-notebook (`basePath: /notebooks`) | 8086 |
| `^/(rack\|kb)(/\|$)` | reading-room (`modules/rss-manager`) | 8084 |
| everything else | library-hall, the 3D hall at `/`, and `/_shell/*` | 8087 |

- **Hall:** `modules/library-hall`, 256Mi, no volume. Its page is static and `/api/items`
  gathers each collection's `/api/hall-items` server-side through `LIBRARY_<NAME>_URL`
  (`host.docker.internal:<port>/<base>`), never through Cloudflare. A collection that is down is
  named on the page and the other shelves still load.
- **Topics:** the hall renames every item's topics through the vault's `_system/Topic-Map.md`,
  mounted read-only with the rest of `_system` at `/vault-system`. Edit the map in Obsidian; the
  hall rereads it when it changes, with no apply or restart.
- **Old hostnames:** `calibre.rainforest.tools` and `rss.rainforest.tools` keep their routes.
  Both apps answer an old page URL with a permanent redirect to the same page in the library,
  and keep serving feeds, APIs and MCP on the old hostname. Calibre answers nothing outside
  `/books`, so `/opds`, `/api/*`, `/files/*` and `/mcp` answer `308` to the same path under it
  on any hostname; an OPDS reader that does not follow redirects needs its URL changed to
  `/books/opds`.
- **Order:** the `library-hall` image must exist in GHCR before the plan: the module resolves
  its digest at plan time, so a missing image fails the whole plan. It is published by the
  monorepo release, with the calibre image that serves `/books`.
- **Check after an apply:** `curl -sI https://library.rainforest.tools/` is a `302` to Access, and
  `docker logs homelab-library-hall` is quiet. The hall names any shelf it could not load.

## Personal Notebook (`library.rainforest.tools/notebooks`)

`modules/personal-notebook` runs the notebook app split out of calibre: the notebook DB, page
images, page search index, OCR, the bujo inbox and the notebook MCP tools. It is a Next app with
`basePath: /notebooks`, published on `127.0.0.1:8086` with 256Mi (calibre went from 512Mi to
256Mi in the same change). The tunnel routes `library.rainforest.tools` path `^/notebooks(/|$)`
to it behind Access. The other paths on that hostname are in "Library" above.

- **Data move:** the container mounts calibre's app-data volume read-only at
  `/calibre-app-data` (`NOTEBOOK_IMPORT_FROM`). On the first start with an empty
  `homelab-personal-notebook-data` volume it copies the notebook tables, page images and page
  index, keeping ids, and logs `notebook import: copied N notebooks, P pages (T transcribed)`.
  After that it never reads the source. Calibre's DB keeps its old notebook tables untouched.
  Compare the counts with `docker logs homelab-personal-notebook | grep 'notebook import'`.
- **Order:** the notebook image must exist in GHCR before the plan (it is published by the
  monorepo release). Calibre's new image, which no longer has notebooks, and this module go out
  in the same apply.
- **MCP:** clients keep `calibre-mcp`; calibre forwards to
  `http://host.docker.internal:8086/notebooks/mcp` with `random_password.notebook_mcp_secret`.
  The notebook app answers 404 there without `NOTEBOOK_MCP_SECRET` and 401 without the header.
- **Inbox:** `configs/n8n/workflows/shared-inbox.json` posts bujo scans straight to
  `http://host.docker.internal:8086/notebooks/api/inbox/bujo`, which checks `inbox_secret`. The
  live workflow is not deployed from git, so change its `Send to calibre` node by hand (or through
  the official n8n MCP) after the apply. Until then scans still go to calibre's `/api/inbox/bujo`,
  which answers `308` to `/books/api/inbox/bujo` and passes them through.
- **OCR:** a worker sends each untranscribed page to the host's Ollama with the vision model in
  `notebook_ocr_model` (default `qwen3-vl:8b-instruct`, formerly `calibre_ocr_model`), one page
  at a time, 20–50 s a page. Pull it on the host first (`ollama pull qwen3-vl:8b-instruct`).
  Until it is pulled the worker logs `[ocr] … is not ready` once and waits; no page is charged.
  Use the instruct tag: the default `qwen3-vl:8b` thinks first and ran out of output on a page.
  Set the variable to `""` to turn OCR off. Restarting calibre no longer touches OCR.

## n8n MCP (official, behind the OAuth Worker)

n8n ships its own MCP server at `/mcp-server/http` (n8n 2.14+; Settings → Instance-level
MCP). Clients connect at `https://n8n-mcp.rainforest.tools/mcp`. The Worker routes that
hostname (never `?backend=`) to `https://n8n-mcp-internal.rainforest.tools/mcp-server/http`,
whose tunnel rule matches only `^/mcp-server/http$`; the n8n UI and API stay behind Access on
`n8n`. The Worker drops the client's own OAuth token and sends `Authorization: Bearer
<n8n MCP token>` instead, so n8n's own token check is the backend guard. Every other request
header passes through, which n8n needs (`MCP-Protocol-Version`, `Mcp-Method`, `Mcp-Name`).

- **Token:** created in n8n → Settings → Instance-level MCP, by you, never in an agent
  session. Put it in `terraform.tfvars` as `n8n_mcp_token` and set `enable_n8n_mcp = true`.
  Terraform writes it to the Worker as `N8N_MCP_TOKEN`; do not `wrangler secret put` it.
  Rotating it in n8n means updating tfvars and applying again.
- **Order:** none: one `terraform apply` sets the route, DNS, Worker domain, code and token. A
  Worker that routes n8n-mcp but has no `N8N_MCP_TOKEN` answers 503.
- **Scope:** n8n only exposes workflows you opt in per workflow (or with "MCP access for new
  workflows"). Narrow "Allowed callback URLs" from All while you are there.
- This is the only n8n MCP. The older catalog `n8n` server in the Docker MCP gateway
  (n8n-mcp 2.22.17, could not create workflows) was removed on 2026-12-05.

## Object storage: MinIO to Garage

Community MinIO and `minio/mc` are no longer maintained, so the backup buckets move to Garage
(`modules/garage`), installed from Garage's **official Helm chart** (repo
`https://garagehq.deuxfleurs.fr/_helm`, chart `0.10.7` = Garage v2.6.0) with `singleNode: true`.
Stick to documented chart values; the three departures from its defaults are each forced by this
Mac:

- `image.repository = dxflrs/garage`: the chart defaults to the amd64-only image.
- `deployment.kind = DaemonSet` with `persistence.*.hostPath` on the T7 (`homelab-data/garage/`):
  the default StatefulSet keeps its PVCs inside the Docker Desktop VM, which a reset or the switch
  to Docker VMM wipes. MinIO's data sits on such a PVC, which is why it goes first.
- `dbEngine = sqlite`: Garage's docs recommend it for durability; the default LMDB can corrupt on
  an unclean shutdown, and one node has no peer to rebuild from.

| | MinIO (retiring) | Garage |
|---|---|---|
| S3 port on the host | `9000` (all interfaces) | `9002`, kept after cutover (LoadBalancer; the chart's web port `3902` is bound too, unused) |
| Region clients must send | `minio` (ignored) | `garage` (required) |
| Credentials | k8s secret `homelab-minio` | `terraform output garage_access_key` / `-raw garage_secret_key` |
| Admin API, `/metrics` | console `:9001` | in the pod only (the chart does not expose `:3903`) |

- **Keys:** one shared key, `GK` + 24 hex, imported by the `bootstrap` null_resource (the
  quick-start CLI steps, since the chart creates no keys or buckets), which also creates every
  bucket in `module.garage`'s `buckets` and grants the key read/write (not owner: the chart always
  publishes the web port `3902`, and owner could turn on website mode). It re-runs only when the
  Helm revision, the bucket list or the key changes, not on a pod restart or a reinstall back at
  revision 1. If Garage ever loses its metadata, get the buckets back with
  `terraform apply -replace=module.garage.null_resource.bootstrap` (the 2026-07 MinIO outage was
  buckets silently lost on reinstall). Garage cannot take MinIO's `admin` key: clients switch
  credentials at cutover, not only the endpoint.
- **Durability:** SQLite metadata, `metadata_fsync` and `data_fsync` on, metadata snapshots every
  6 h. One node means no replica to repair a lost block from, so every write is fsynced.
- **Cluster-wide side effects of the chart:** it always enables `kubernetes_discovery`, installs a
  ClusterRole that can create CRDs, and leaves the `garagenodes.deuxfleurs.fr` CRD behind on
  uninstall. Harmless on this single-node cluster.
- **CLI:** the image has no shell. `kubectl -n homelab exec ds/homelab-garage -c garage -- /garage status`
  (`bucket list`, `bucket info <b>`). The chart generates its RPC secret into the
  `homelab-garage-rpc-secret` Secret.
- **Clients:** always path-style and region `garage`. rclone: `provider = Other`,
  `force_path_style = true`.

### Cutover (stage 1 of the Mac mini migration)

1. **Apply** `module.garage` (alongside MinIO). The `bucket list` above shows the buckets.
2. **Copy** every MinIO bucket with rclone and check it (MinIO stays live, nothing is deleted):
   ```bash
   RU=$(kubectl get secret homelab-minio -n homelab -o jsonpath='{.data.rootUser}' | base64 -d)
   RP=$(kubectl get secret homelab-minio -n homelab -o jsonpath='{.data.rootPassword}' | base64 -d)
   GK=$(terraform output -raw garage_access_key); GS=$(terraform output -raw garage_secret_key)
   rc() { docker run --rm \
     -e RCLONE_CONFIG_M_TYPE=s3 -e RCLONE_CONFIG_M_PROVIDER=Minio \
     -e RCLONE_CONFIG_M_ENDPOINT=http://host.docker.internal:9000 \
     -e RCLONE_CONFIG_M_ACCESS_KEY_ID="$RU" -e RCLONE_CONFIG_M_SECRET_ACCESS_KEY="$RP" \
     -e RCLONE_CONFIG_G_TYPE=s3 -e RCLONE_CONFIG_G_PROVIDER=Other -e RCLONE_CONFIG_G_REGION=garage \
     -e RCLONE_CONFIG_G_FORCE_PATH_STYLE=true -e RCLONE_CONFIG_G_ENDPOINT=http://host.docker.internal:9002 \
     -e RCLONE_CONFIG_G_ACCESS_KEY_ID="$GK" -e RCLONE_CONFIG_G_SECRET_ACCESS_KEY="$GS" \
     rclone/rclone:1 "$@"; }
   rc lsd m:                      # every bucket here must be in module.garage's buckets
   for b in default velero pi5-docker-backup mac-docker-backup; do
     # An empty source would make sync empty Garage too, and check would then pass.
     [ -n "$(rc lsf --max-depth 1 m:$b | head -1)" ] || { echo "m:$b is empty, skipped"; continue; }
     rc sync m:$b g:$b && rc check --download m:$b g:$b
   done
   ```
   `sync`, not `copy`, so a re-run also drops what MinIO's retention has pruned since, and the
   `check` that follows does not fail on files only Garage still has. `--download` compares
   contents: Velero and offen upload multipart, whose ETags are not MD5, so a plain `check`
   would compare sizes only.
   A bucket that `lsd` lists and `buckets` does not: add it to `buckets`, apply, then copy it.
3. **Test the clients that cannot set much** before switching any of them: one manual offen
   docker-volume-backup run against `:9002` (offen has no region setting, and Garage requires
   `garage`), and a Velero BackupStorageLocation with `region: garage` and `s3ForcePathStyle`
   (try without `checksumAlgorithm: ""` first; the AWS plugin lists it for Ceph and B2, not Garage).
4. **PR 2** (this state) points every client at Garage, which **stays on `:9002`** (every client
   changes key and region anyway, so moving ports buys nothing and would race MinIO's
   LoadBalancer for `:9000`): the Mac's docker-volume-backup and `backup-t7-sync` (formerly
   `minio-t7-sync`; `mc mirror` replaced by `rclone sync` with the empty-source guard and
   `--max-delete` and `--modify-window 1s`: the T7 keeps whole seconds, Garage milliseconds), and the Pi's Velero (BSL and VSL region `garage`) and docker-volume-backup in
   `rainforest-iot` (new endpoint port and key in its tfvars). `backup-monitor` only reads files
   on the T7 and did not change. Tested 2026-12-04: offen v2.43.0 uploads to Garage with no
   region setting, and Velero 1.18 with the AWS plugin 1.14.1 needs `region: garage` and
   `s3ForcePathStyle` but no `checksumAlgorithm`.
   Re-run the step 2 sync right before the apply, to pick up the night's backups. The public
   `s3.` tunnel hostname, an unauthenticated route to MinIO's S3 API that no client used, is gone.
5. **Verify:** one Velero backup, one Mac and Pi docker-volume-backup, then the T7 sync
   (`kubectl -n homelab create job --from=cronjob/backup-t7-sync t7-sync-check`), and
   `backup-monitor` passes. MinIO keeps running, unused, for a week as the way back, then
   `modules/minio` and its `minio.` console route are removed.

A one-off offen run needs `--entrypoint /usr/bin/backup`: the image's default entrypoint is the
cron daemon, so `docker run … backup` just stays up.

Garage's `status` and `stats` report the free space of the Mac's internal disk, not the T7's:
Docker Desktop's file sharing answers `statfs` for `/Volumes` with the internal disk's numbers.
Writes land on the T7, and Garage does not refuse writes on that figure, so it is display-only.
Garage also will not stop by itself when the T7 fills; watch the T7 in node_exporter.

## Postgres

Postgres holds n8n's database (`n8n_db`, about 42 MB) and nothing else that is live. It runs from
the Docker Official Image as a plain StatefulSet (`modules/postgres`, `homelab-postgres`), with
its data on the T7 at `homelab-data/postgres17`. No chart: the Bitnami chart it replaces
(`modules/postgresql`, `homelab-postgresql`) pins `bitnamilegacy/postgresql:16.2.0`, which Bitnami
no longer updates and may delete.

- **Minor upgrade:** change `image` in `modules/postgres/variables.tf` and apply.
- **Major upgrade:** a new `data_host_path` (name it after the major), then dump and restore as
  below. Never start a new major on an old data directory.
- **Password:** `POSTGRES_PASSWORD` is read only at the first start on an empty directory.
- **Not carried over:** `pg_cron` and `pgaudit` were preloaded by the Bitnami setup and never
  used (no `cron` schema in any database, checked 2026-12-05).

### Cutover from the Bitnami release (once)

Both run side by side until `postgres_cutover = true`. The first apply only adds the new, empty
Postgres; n8n keeps using the old one.

1. Apply, then check the new pod is `Running` and owns its directory:
   `kubectl -n homelab logs homelab-postgres-0 | tail -5` ends with
   `database system is ready to accept connections`.
2. Stop n8n so nothing writes during the copy: `kubectl -n homelab scale deploy homelab-n8n --replicas=0`.
   Stay clear of the nightly dump (`postgres-backup`, 11:15 Taiwan time).
3. Copy everything, roles and passwords included:
   ```bash
   kubectl -n homelab exec homelab-postgres-0 -- sh -c \
     'PGPASSWORD="$POSTGRES_PASSWORD" pg_dumpall -h homelab-postgresql -U postgres | psql -U postgres -d postgres' \
     2>&1 | grep -i error
   ```
   The only expected error is `role "postgres" already exists`.
4. Compare both sides; the counts must match:
   ```bash
   for h in homelab-postgresql 127.0.0.1; do
     kubectl -n homelab exec homelab-postgres-0 -- sh -c \
       "PGPASSWORD=\"\$POSTGRES_PASSWORD\" psql -h $h -U postgres -d n8n_db -Atc 'select count(*) from workflow_entity; select count(*) from credentials_entity; select count(*) from execution_entity'"
   done
   ```
5. Set `postgres_cutover = true` in `terraform.tfvars` and apply. n8n, its database job and the
   nightly `postgres-backup` now use `homelab-postgres`, and the apply starts n8n again.
   The plan should change only the n8n Deployment, its `database_init` job (replaced) and status
   ConfigMap, and the CronJob's `PGHOST`. Run it from the usual checkout: a worktree elsewhere
   also plans every resource that holds an absolute path for replacement.
6. Open n8n, check the workflows and one credential, and run the dump once:
   `kubectl -n homelab create job --from=cronjob/postgres-backup pg-dump-check`.

**Way back:** set `postgres_cutover = false` and apply. The Bitnami release and its data directory
(`homelab-data/postgresql`) are untouched by all of this. Anything n8n wrote after step 5 exists
only in the new Postgres. Remove `modules/postgresql` a week after the cutover.

## Where Kubernetes data lives

Every stateful Kubernetes workload keeps its data on a fixed T7 path under `homelab-data/`,
through a manual PV (`storageClassName: manual`, `Retain`) or a hostPath: Postgres, n8n, Garage
and Teleport (`teleport/`). A PVC from Docker Desktop's own
provisioner lives inside the VM disk at `/var/lib/k8s-pvs`, and its reclaim policy is `Delete`.

**Changing Docker Desktop's Virtual Machine Manager resets Kubernetes** (2026-12-04, both
directions): the backend logs `resetting host state` and runs a fresh `kubeadm init`, so every
namespace is gone and etcd cannot be recovered. A normal restart or reboot does not. Recovery is
a full `terraform apply`; workloads on T7 paths find their data again, VM-internal PVCs come
back empty. Docker VMM was tested the same day and rejected: it cannot mount the T7 into
containers, and Postgres on a bind mount failed with `unexpected data beyond EOF`.

**Moving a workload from a chart-made PVC to a T7 path** (done for Teleport and the since-removed Open WebUI on
2026-12-05): Helm deletes the old PVC in the apply that switches the claim, and the directory
in the VM goes with it. So before that apply:

1. Rename any stale directory of the same name on the T7; do not delete and recreate it.
   virtiofs caches the old entry and the hostPath then fails with `no such file`.
2. Scale the workload to 0.
3. Copy `/var/lib/k8s-pvs/<claim>/pvc-<uid>/` to the T7 directory with numeric owners (a
   container with both paths mounted), and compare file counts and sizes.
4. Full plan and apply, then check the pod mounts the T7 path and the app has its data.

Keep Unix sockets off T7 paths. Binding one works, but a socket left behind by an earlier pod
could not be stat'd or deleted from the VM afterwards (`Operation not supported`), which kept
Teleport's auth pod in `Init:CrashLoopBackOff` for two days (2026-12-08). Teleport now runs with
its debug service off, so it makes none there.

`fsync` on the T7 through virtiofs is probably best effort (500 `synchronous=FULL` SQLite commits
took 0.12 s), so a power cut can lose the last writes of any database there.

## Whisper Speech-to-Text Service

The homelab includes a self-hosted **Whisper STT API** for speech-to-text transcription using OpenAI's Whisper model.

### **Architecture**
- **Deployment**: Docker container (simple, like Calibre Web)
- **Engine**: faster-whisper (4-5x faster than vanilla Whisper)
- **API**: OpenAI-compatible endpoint (`/v1/audio/transcriptions`)
- **Model Cache**: Persistent Docker volume (~1-2GB)
- **Access**: HTTPS via Cloudflare Tunnel with optional Zero Trust auth

### **Features**
- ✅ **OpenAI API Compatible** - Works with n8n and Hermes (`stt.provider: openai`)
- ✅ **Fast CPU Performance** - Optimized for Docker Desktop (no GPU required)
- ✅ **GPU Ready** - Set `enable_gpu = true` if GPU available later
- ✅ **Automatic Language Detection** - Supports 99+ languages
- ✅ **Voice Activity Detection** - Filters silence for better accuracy
- ✅ **Built with UV** - Fast Python package management

### **Enabling Whisper**

**1. Enable in `terraform.tfvars`:**
```hcl
enable_whisper = true
```

**2. Deploy:**
```bash
terraform apply
```

**3. First start downloads the default model (~1.6GB for `large-v3-turbo`).** The server
preloads it before it starts listening, so callers get connection errors until the download
finishes:
```bash
# Check logs to see model download progress
docker logs -f homelab-whisper
```

### **Model Selection**

**Default Configuration** (`large-v3-turbo` since 2026-10-14):
```hcl
module "whisper" {
  model_size = "large-v3-turbo"  # large-v3 encoder, 4-layer decoder
  enable_gpu = false             # Set true for PC with GPU
}
```

`base` was the default until 2026-10-14. On Mandarin voice memos it misheard ordinary words
(胃食道 came out as 胃脂道) and an 18 MB meeting recording ended in thousands of repeated
`像`. Two server settings caused the loop, and both are now fixed in `app/main.py`:

- The API always passed `temperature=0.0`, which turned off faster-whisper's temperature
  fallback. That fallback is what re-decodes a repetitive segment. Omit `temperature` and the
  server uses the library's default schedule (`0.0, 0.2, … 1.0`).
- `condition_on_previous_text` defaulted to `True`, so one bad segment was fed into every
  segment after it. The server now sets it to `False`.

A prompt only steers the first 30-second window, so long Mandarin recordings drifted into
Simplified Chinese partway through. The server runs OpenCC `s2twp` on every `zh` result, so
the text comes back in Traditional Chinese with Taiwan phrasing.

Identical requests (same audio, model, language, prompt and temperature) share one
transcription. A long file outlasts n8n's 2-minute schedule, so the next run sends it again;
that request waits for the first and gets its result.

**Model Performance Comparison** (Tested on Mac CPU):
| Model | Size | Speed (39min audio) | CPU | Memory | Quality | Use Case |
|-------|------|---------------------|-----|--------|---------|----------|
| tiny | 39MB | 61s (38x) | 606% | 500MB | 96% conf | Ultra-fast drafts |
| base | 74MB | 65s (36x) | 606% | 750MB | 97% conf | Quick drafts; weak on Mandarin |
| small | 244MB | 312s (7.5x) | 476% | 1.5GB | 99% conf | Important meetings |
| medium | 769MB | ~600s (4x) | 500% | 2GB | 99% conf | Production quality |
| large-v3 | 1.5GB | ~900s (2.5x) | 500% | 3GB | 99% conf | Maximum accuracy |
| **large-v3-turbo** | **1.6GB** | **~7 min (5.4x, from 207 s for 18:36)** | | **2.72 GiB peak** | | **✓ Default** |

**Recommendations:**
- **Mac**: `large-v3-turbo` for anything you will read later; `base` only for quick drafts
- **PC with RTX 5070**: Use `medium` or `large-v3` with GPU - 10-20x faster than CPU

### **Dynamic Model Selection** (New Feature)

Override default model per request:
```bash
curl -X POST "https://whisper.yourdomain.com/v1/audio/transcriptions" \
  -F "file=@audio.mp3" \
  -F "whisper_model=small"  # Use specific model for this request
```

Available models: `tiny`, `base`, `small`, `medium`, `large-v2`, `large-v3`, `large-v3-turbo`, plus
`qwen3-asr` when `enable_asr_mlx` is on

The container holds one model at a time, so a request for a different model unloads the current
one and the next request for it pays the load again.

### **Fun-ASR-Nano** (tried and removed, 2026-10-16)

`fun-asr-nano` (FunASR's `FunAudioLLM/Fun-ASR-Nano-2512`) was a selectable model from #109 to
its removal. It caught 12 of 14 medical terms in a Mandarin clinic recording where
`large-v3-turbo` caught 7, but in this container it cannot run usefully:

- At full precision it was OOM-killed at the 4 GiB limit.
- Loaded in bf16 (#112) it fit at about 3.1-3.5 GiB, but on CPU a 6-minute clinic recording was
  still unfinished after 28 minutes at ~400% CPU. Turbo does it in 60 s. While it ran, every
  other transcription queued behind it.
- FunASR needs `torch`, and PyPI's Linux arm64 `torch` is the CUDA build (about 2.9 GiB of
  `nvidia-*` and `triton` wheels); the CPU index had to be pinned to build at all.

Running it with MLX on the Mac host took 18 s for the same recording. If it comes back, it
belongs there, not in this container. The code is recoverable from `git show e18ba76`.

### **Qwen3-ASR on the host** (`enable_asr_mlx`)

With `enable_asr_mlx = true` the default model is `qwen3-asr`, which runs outside the container:
Qwen3-ASR 1.7B 8-bit on the Mac's GPU through mlx-audio. Clients and n8n still call whisper; the
container forwards the audio and applies the same OpenCC `s2twp`, repeat collapsing and dedupe
to the result.

```
n8n → whisper :9090 → host.docker.internal:9191 llama-swap → mlx-audio (Qwen3-ASR)
```

- **On demand:** `modules/asr-mlx` runs llama-swap under launchd (`tools.rainforest.asr-mlx`,
  `127.0.0.1:9191`). It starts mlx-audio on the first request and stops it after `ttl_seconds`
  (600) idle, so the model's ~3 GB exists only while transcribing; llama-swap itself is ~18 MB.
  The first request after an idle period pays a few seconds of load.
- **Measured 2026-10-16 through the container path:** the 6-minute clinic recording took 25 s
  cold, the 18:36 meeting 53 s; 11 of 14 clinic medical terms against turbo's 6-7.
- **Fallback:** if the host request fails (llama-swap down, load error), the container
  transcribes the file with `large-v3-turbo` instead, loading it on demand. The response says
  `"model_used": "large-v3-turbo"`, and a fallback result is not cached, so n8n's retry of the
  same file tries the host again.
- **Audio format:** the container converts every upload to 16 kHz mono WAV with ffmpeg before
  forwarding. mlx-audio 0.5.9 answers an `.m4a` upload with 500 (`Unsupported output format:
  m4a`, from writing its temp file), and m4a bytes under another name decode to near silence.
  Until 2026-10-19 every Voice Memos file failed this way and was quietly transcribed by the
  turbo fallback, which the container cannot hold for long recordings: a 1h24m memo
  OOM-killed whisper at its 4Gi limit.
- **Quirks:** Qwen3-ASR writes Simplified Chinese whatever the prompt says, hence the OpenCC
  step. `prompt` is not forwarded: mlx-audio passes it as `context`, which Qwen3-ASR's
  `generate()` does not take. `language` is mapped from ISO codes to the names the model knows
  (`zh` → `Chinese`); an unmapped code is dropped and the model detects the language.
  mlx-audio's server truncates long transcripts unless `max_tokens` is raised; the container
  sends 16384. launchd starts processes in `/`, and mlx-audio's server creates a relative
  `logs` directory unless given `--log-dir`, so the llama-swap command passes one. A forward gives up after 900 s, under n8n's 30-minute HTTP timeout, so the turbo
  fallback still has time to answer.
- **Prerequisite:** llama-swap from its author's tap, installed by you:
  `brew trust --formula mostlygeek/llama-swap/llama-swap && brew install llama-swap`.
  Without `/opt/homebrew/bin/llama-swap` the apply stops in `module.asr_mlx`, and `module.whisper`
  waits on it, so whisper keeps its previous default.
- **Install:** the apply puts the venv in `~/Library/Application Support/asr-mlx/venv`, outside
  any checkout, and downloads the model (~2 GB) before launchd starts, so the first request does
  not wait on Hugging Face.
- **Auth:** llama-swap requires `random_password.asr_mlx_api_key`, which Terraform writes into
  its config (`~/Library/Application Support/asr-mlx/llama-swap.yaml`, mode 0600) and into the
  whisper container as `REMOTE_API_KEY`. Without it any container could reach mlx-audio's full
  API through llama-swap's `/upstream/` passthrough and make the host download arbitrary models.
- **Logs:** `~/Library/Logs/asr-mlx/llama-swap.log`. Model state:
  `curl -s -H "Authorization: Bearer $(terraform output -raw asr_mlx_api_key)" localhost:9191/v1/models`
  (`status.value` is `ready` or `unloaded`). Remote responses carry no `duration`; mlx-audio does
  not report one.

### **API Usage**

**Direct API call:**
```bash
curl -X POST "https://whisper.yourdomain.com/v1/audio/transcriptions" \
  -F "file=@audio.mp3" \
  -F "model=whisper-1"
```

**Response:**
```json
{
  "text": "This is the transcribed text from your audio file.",
  "language": "en",
  "duration": 12.5,
  "language_probability": 0.98
}
```

### **Service Integration**

**Hermes** (host, since 2026-12-05):
- `~/.hermes/config.yaml` has `stt.provider: openai` with `stt.openai.base_url: http://127.0.0.1:9090/v1`,
  so Discord voice messages are transcribed by this service (Qwen3-ASR when `enable_asr_mlx` is on)
- That file is not managed by this repo; Open WebUI, the earlier consumer, was removed

**n8n** (Manual configuration):
1. Add OpenAI node to workflow
2. Set custom base URL: `https://whisper.yourdomain.com/v1`
3. Use "Create Transcription" operation
4. Upload audio file via workflow

**Flowise** (Manual configuration):
1. Add "OpenAI Whisper" node to flow
2. Configure custom endpoint: `https://whisper.yourdomain.com/v1`
3. Connect to your workflow

### **Local Development**

**Test without Cloudflare Tunnel:**
```bash
# Internal URL (no auth required)
curl -X POST "http://localhost:9000/v1/audio/transcriptions" \
  -F "file=@test.mp3"
```

**Health check:**
```bash
curl http://localhost:9000/health
# {"status": "healthy", "default_model": "large-v3-turbo", "device": "cpu", "compute_type": "int8", ...}
```

### **Performance Optimization**

**CPU (Current Setup):**
- Model: `large-v3-turbo`, int8. Measured 2026-10-14: an 18:36 meeting took 207 s (5.4x
  realtime) and peaked at 2.72 GiB; a 6-minute memo took 67 s
- Memory: container limit 4Gi, raised from 3Gi after that peak

**GPU (Future):**
```hcl
module "whisper" {
  enable_gpu = true  # Requires NVIDIA GPU + drivers
  model_size = "large-v3"  # Can use larger models
}
```

### **Troubleshooting**

**View logs:**
```bash
docker logs -f homelab-whisper
```

**Rebuild after code changes:** a change to `Dockerfile`, `app/main.py` or `app/pyproject.toml`
re-runs the build, and `replace_triggered_by` then recreates the container on the new image:
```bash
terraform apply -target=module.whisper
```

**Clear model cache:**
```bash
docker volume rm homelab-whisper-models-data
terraform apply  # Will re-download models
```

**Check container status:**
```bash
docker ps --filter "name=homelab-whisper"
```

## Grafana Alloy (Observability Agent)

Grafana Alloy runs as a Docker container on the Mac Mini, shipping Docker container logs to Loki and container metrics (cAdvisor) to Prometheus on the Pi at <PI_IP>.

**Module:** `modules/grafana-alloy/` — managed by Terraform via the kreuzwerker/docker provider.

**Config file:** `modules/grafana-alloy/alloy.river` — bind-mounted into the container. Edit this file and restart the container (`docker restart homelab-alloy`) to apply config changes without a full `terraform apply`.

### node_exporter (Mac Mini host metrics)

`node_exporter` must be installed natively on macOS — it cannot run in Docker because Docker Desktop on Mac runs containers inside a Linux VM, so a containerized exporter reports VM metrics rather than actual Mac Mini CPU/memory/disk/network.

**This is a manual prerequisite — not managed by Terraform:**

```bash
brew install node_exporter
brew services start node_exporter
```

Once running, Alloy scrapes it at `host.docker.internal:9100` and pushes metrics to Prometheus with `job="mac-mini-node"`.

**To check status:**
```bash
brew services info node_exporter
curl http://localhost:9100/metrics | grep node_cpu_seconds_total | head -3
```

**SMART of the internal SSD:** the `docker-stats-metrics` job (`modules/docker-stats-metrics/collect.sh`)
also writes `smart.prom` to the textfile collector every 15 minutes, with smartctl_exporter's metric
names (`smartctl_device_percentage_used`, `_available_spare`, `_media_errors`, …) for `device="disk0"`,
so the SMART alerts of rainforest-iot's `modules/smartctl-exporter` cover it. It needs
`brew install smartmontools` (a manual prerequisite, like node_exporter); without it the step is
skipped. Temperature is left out: the Apple SSD idles near 60°C, the chart's alert threshold. The T7
has no SMART here: macOS smartctl cannot read it through the USB bridge, so watch its free space.

### Kubernetes on this Mac (`modules/k8s-monitoring`)

Grafana's official `k8s-monitoring` chart (4.6.2) runs in `homelab` and remote-writes to the Pi's
Prometheus with `cluster="rainforest-mini"`: kube-state-metrics, kubelet, cAdvisor, and a
node-exporter that reports the Docker Desktop VM (its memory, not the Mac's). It deploys the Alloy
Operator, one Alloy collector (`small`, `singleton` presets), kube-state-metrics and node-exporter;
nothing is published on the host. Jobs are named `integrations/kubernetes/*` and
`integrations/node_exporter`, so they never match the Pi's kube-prometheus-stack selectors.

- **Alerts** live in the Pi's Prometheus (rainforest-iot `modules/prometheus-stack`, group
  `rainforest-mini-k8s.rules`): metrics missing, OOM-killed pod, crash loop, workload short of
  replicas. The VM's memory uses the fleet's `HighMemoryUsage`.
- **Remote write** goes to the Pi's IP, not `raspberrypi-5.local`: a pod cannot resolve mDNS.
- **Check:** `kubectl get pods -n homelab | grep k8s-monitoring` and, on the Pi's Prometheus,
  `up{cluster="rainforest-mini"}`.

### Windows PC (`modules/windows-alloy`)

`enable_windows_monitoring = true` installs native Alloy on the Windows PC over SSH, with the same
push to the Pi as the Mac Mini: `job="windows-node"`, `machine="rainforest-windows"`, plus Windows
events (Warning and above, `job="windows-events"`) and ComfyUI's log (`job="comfyui"`) in Loki. Alloy
has no GPU collector, so the `HomelabGpuMetrics` startup task writes `nvidia_gpu_*` through the
textfile collector every 30 s, the way `docker-stats-metrics` does on the Mac.

- **Apply:** the PC must be awake, or the apply fails at `ssh`. Only a changed trigger touches it.
- **Asleep or off:** the PC pushes, so its series just stop. No alert keys on `windows-node`, and
  none should: the PC is on-demand, and a stale `up` is expected.
- **Upgrade:** set `windows_alloy_version` and `windows_alloy_sha256` from the release's `SHA256SUMS`.
- **Check:** `sc query Alloy` on the PC; `up{job="windows-node"}` in Prometheus.

### Windows PC GPU services (`modules/windows-gpu-services`)

`enable_windows_gpu_services = true` runs three services on the PC as startup tasks under `rainf`,
with no sign-in needed: ComfyUI `:8188`, Ollama `:11434` and Whisper `:8000`. The firewall allows them
from the local subnet on the Private profile only, and none has authentication.

- **Whisper:** the same `modules/whisper/app` code as the container, with its `uv.lock`. faster-whisper
  1.2 breaks on PyAV 17, so never install it from `pyproject.toml` alone. It finds CUDA libraries in
  ComfyUI's `torch\lib`, so a ComfyUI venv rebuild affects it.
- **VRAM:** the three share 12 GB. Whisper keeps its model loaded, and `qwen3:14b` takes about 9.7 GB,
  so a large ComfyUI job can fail while Ollama holds a model. Ollama unloads after 5 idle minutes.
- **Not wired in:** nothing routes to these yet. The Mac's n8n and adapter still use their
  own backends, and the PC sleeps after 30 idle minutes.
- **Apply:** the PC must be awake. A long ComfyUI, Whisper or Ollama job may be cut by that sleep.
- **Logs:** `%USERPROFILE%\homelab-services\*.log`.

## Security Considerations

- **Cloudflare API Credentials**: The `cloudflare_api_token` and `cloudflare_account_id` variables are marked as sensitive in Terraform
- **Tunnel Security**: Runs with minimal privileges, non-root user, and read-only filesystem
- **Network Isolation**: Home IP address is completely hidden from the internet
- **HTTPS Everywhere**: All traffic encrypted end-to-end through Cloudflare tunnels with automatic SSL termination
- **Zero Trust Ready**: Optional email authentication for additional security layers
- **DDoS Protection**: Enterprise-grade protection via Cloudflare's global network
- **Whisper API Access**: Protected by Cloudflare Zero Trust authentication (recommended for production)