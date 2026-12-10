# Teleport Module

Deploys [Teleport OSS](https://goteleport.com/) via Helm for secure access to homelab infrastructure (SSH, Kubernetes, databases).

## Quick Start

### 1. Enable and Deploy

```hcl
# terraform.tfvars
enable_teleport = true
```

```bash
terraform apply
```

### 2. Install Client

```bash
brew install teleport
```

### 3. Create Admin User

```bash
kubectl exec -n homelab -it deploy/homelab-teleport-auth -- \
  tctl users add admin --roles=editor,access --logins=root
```

This outputs a signup URL. Open it in your browser to set your password.

### 4. Login

```bash
tsh login --proxy=tp.rainforest.tools:443 --user=admin
```

### 5. Access Kubernetes

```bash
tsh kube login docker-desktop
kubectl get pods -n homelab
```

## Architecture

```
Internet -> Cloudflare Tunnel -> Teleport Proxy (tp.rainforest.tools)
                                       |
                           Teleport Auth Server
                                       |
              +------------------------+-------------------+
              |                        |                   |
        SSH Nodes               Kubernetes           PostgreSQL
        (future)             (docker-desktop)     (homelab database)
```

All protocols are multiplexed on a single port via `proxyListenerMode: multiplex`, which is required for Cloudflare Tunnel routing.

## Direct access (skip Cloudflare)

From HiNet, `tp.rainforest.tools` is served by Cloudflare's San Jose edge (`/cdn-cgi/trace` shows
`colo=SJC`). Every connection through the tunnel goes to California and back, about 300 ms each way.
The Teleport UI showed 289 ms from you to the proxy and 308 ms from the proxy to the server, 597 ms
in total. Agents that join through `tp.rainforest.tools:443` pay the same cost even when they run on
the Mac itself.

With `teleport_direct_access = true` (plus `acme_email`):

- cert-manager issues a Let's Encrypt cert for `tp.<domain>` and `*.tp.<domain>` (DNS-01 via Cloudflare).
  It reuses `cloudflare_api_token`, which must have `Zone:DNS:Edit`. The apply does not wait for the
  Certificate: if the challenge fails, Terraform still succeeds and the new proxy pod waits on
  `teleport-tls`. Check with `kubectl get certificate -n homelab` (READY should be True).
- The proxy Service becomes `LoadBalancer`, so Docker Desktop binds `:443` on the Mac's LAN and tailnet
  addresses. Nothing else may hold host :443 first. ttyd's `tailscale serve` was moved
  to :8443 on 2026-10-19 for this.
- Cloudflare Tunnel keeps working unchanged, as a fallback for devices that are off the tailnet.

Then point clients at the Mac when they can reach it directly. The hostname stays `tp.<domain>`, so the
cert matches:

| Who | How it resolves `tp.rainforest.tools` |
|-----|----------------------------------------|
| The Mac's own agent (`scripts/enroll-teleport-node.sh`) | `/etc/hosts`: `127.0.0.1 tp.rainforest.tools` |
| Pi agent | `extra_hosts` in rainforest-iot (`teleport_proxy_direct_ip`) |
| Laptop/phone on Tailscale | Pi-hole record → `<MAC_TAILNET_IP>`, and in the Tailscale admin console under DNS, a split-DNS entry for `tp.rainforest.tools` → Pi-hole (`<PIHOLE_TAILNET_IP>`) |
| Anything else | Public DNS → Cloudflare (unchanged) |

### On a phone

Teleport has no mobile app, so a phone only gets the web UI. Before direct access, the admin apps
(Pi-hole, Homebridge, ntopng) could not be opened from it at all. Teleport serves each app at
`<app>.tp.rainforest.tools`, and those names have no public DNS record (checked 2026-10-19: no
answer for `pihole.tp.rainforest.tools`). Cloudflare's free Universal SSL also covers only one
level of `*.rainforest.tools`, so routing them through the tunnel would fail TLS. On a desktop,
`tsh proxy app` hides this.

With direct access, Tailscale on the phone fixes it. The split-DNS entry and the Pi-hole wildcard
(rainforest-iot `local_dns_hosts`) resolve `tp.rainforest.tools` and every `*.tp.rainforest.tools`
to the Mac, and the Let's Encrypt cert covers both. Log in once at `https://tp.rainforest.tools`
with a passkey, then tap an app.

To check: `curl -so /dev/null -w '%{time_total}\n' https://tp.rainforest.tools/webapi/ping`
should drop from ~0.3 s to a few ms, and the "Network Connection" panel in the Teleport UI should show
both legs well under 50 ms.

## Upgrading

Teleport supports upgrading the cluster one major version at a time: 15 to 18 is three applies
(16, 17, 18), never one. Change `teleport_version` in the root `main.tf`, `git pull`,
`terraform apply`, and check before the next step:

```bash
kubectl get pods -n homelab -l app.kubernetes.io/instance=homelab-teleport
kubectl exec -n homelab deploy/homelab-teleport-auth -- tctl status
tsh login --proxy=tp.rainforest.tools --user=rainforest
```

Back up the auth data first. With `use_external_storage = true` (the root module's setting) it is
a hostPath PV on the T7 at `<external_storage_path>/teleport`, which the NAS copy of
`homelab-data` covers but no backup bucket does. It holds the cluster CA, users and MFA devices,
and Teleport cannot be downgraded:

The Teleport image has no shell or `tar`, so a `kubectl exec ... tar` writes only the exec error
into the archive (this happened on 2026-12-08). Archive the T7 directory from the Mac instead, and
take a consistent copy of the SQLite backend alongside it. The terminal needs macOS access to
removable volumes: without it `tar` prints `Couldn't visit directory: Operation not permitted`
and still writes an empty archive, so check the listing at the end:

```bash
T="/Volumes/Samsung T7 Touch/homelab-data/teleport"
B=~/Backups/teleport/$(date +%F); mkdir -p "$B" && chmod 700 "$B"
tar czf "$B/var-lib-teleport.tgz" --exclude debug.sock -C "$T" .
sqlite3 "$T/backend/sqlite.db" ".backup '$B/sqlite.db'"
kubectl exec -n homelab deploy/homelab-teleport-auth -- tctl get all --with-secrets > "$B/tctl-get-all.yaml"
chmod 600 "$B"/*
tar tzf "$B/var-lib-teleport.tgz" | grep backend/sqlite.db && sqlite3 "$B/sqlite.db" "pragma integrity_check"
```

`tctl-get-all.yaml` holds the CA private keys: keep it off the repo and cloud. To restore after
a failed upgrade, set `teleport_version` back, apply, scale `homelab-teleport-auth` to 0, unpack
`var-lib-teleport.tgz` into the T7 directory (then put `sqlite.db` over `backend/sqlite.db`), and
scale back to 1.

Teleport agents must be the cluster's major or one below. Before each apply, check
`/opt/homebrew/bin/teleport version` on the Mac, whose node agent (a LaunchDaemon) is not managed
here, and upgrade it with sudo to at least the target major minus one. The NAS is an agentless
OpenSSH node and has no agent to upgrade.

Keep `tsh` within one major of the cluster, and never ahead of it: the cluster refuses a client
on a newer major. On 2026-11-08 a Homebrew `tsh` 18 against the 15 cluster wrote an empty key
file and `tsh login` failed with `ssh: no key found`; the matching 15.x `tsh` worked.

`tsh` comes from Homebrew, which always installs the latest release, so keep it pinned. After a
cluster apply, check that Homebrew's version is not a newer major than the cluster before
upgrading; if it is, leave the pin until the cluster catches up:

```bash
brew pin teleport                      # once
brew info teleport | head -1           # stable version must be <= the cluster's major
brew unpin teleport && brew upgrade teleport && brew pin teleport
```

### Staying current

Renovate (`renovate.json`) opens a PR for each new `teleport-cluster` chart release, one major
per PR, never automerged. The order per release is: merge the PR, back up, apply, check, then
upgrade the Mac's agent and `tsh`.

## Configuration

| Variable | Description | Default |
|----------|-------------|---------|
| `project_name` | Project name for resource naming | (required) |
| `public_hostname` | Public FQDN (used as cluster name) | (required) |
| `namespace` | Kubernetes namespace | `homelab` |
| `kubernetes_cluster_name` | Kubernetes cluster name | `docker-desktop` |
| `teleport_version` | Helm chart version | `15.4.22` |
| `memory_limit` | Memory limit | `1Gi` |
| `storage_size` | PV size for session data | `10Gi` |
| `use_external_storage` | Use a hostPath PV at `<external_storage_path>/teleport` (the root module sets `true`: the T7) | `false` |
| `external_storage_path` | Parent directory for the hostPath PV | `/var/lib/teleport` |
| `direct_access` | Expose the proxy on host port 443 (LoadBalancer) | `false` |
| `cert_manager_issuer_name` | cert-manager issuer for the proxy cert; empty = self-signed | `""` |
| `cert_manager_issuer_kind` | `Issuer` or `ClusterIssuer` | `ClusterIssuer` |

## Outputs

| Output | Description |
|--------|-------------|
| `service_name` | Helm release name |
| `web_service_url` | Internal K8s service URL |
| `public_url` | Public HTTPS URL |
| `admin_token` | Initial admin token (sensitive) |
| `connection_instructions` | Setup steps |

## Database Access

Register PostgreSQL with Teleport:

```bash
kubectl exec -n homelab -it deploy/homelab-teleport-auth -- tctl create <<'EOF'
kind: db
version: v3
metadata:
  name: homelab-postgres
spec:
  protocol: postgres
  uri: homelab-postgresql.homelab.svc.cluster.local:5432
  admin_user:
    name: postgres
EOF
```

Connect:

```bash
tsh db login homelab-postgres --db-user=postgres --db-name=postgres
tsh db connect homelab-postgres
```

## User Management

```bash
# Add user
kubectl exec -n homelab -it deploy/homelab-teleport-auth -- \
  tctl users add alice --roles=access --logins=ubuntu

# Reset password
kubectl exec -n homelab -it deploy/homelab-teleport-auth -- \
  tctl users reset admin

# Check cluster status
kubectl exec -n homelab -it deploy/homelab-teleport-auth -- \
  tctl status
```

## Security

Teleport does **not** use Cloudflare Zero Trust authentication. This is intentional — Teleport is itself an authentication gateway with its own auth system. Placing Zero Trust in front would cause double authentication, break `tsh` CLI flows, and interrupt OAuth/SAML.

Cloudflare Tunnel still provides HTTPS/SSL, hidden IP, DDoS protection, and CDN access.

## Troubleshooting

```bash
# Pod status
kubectl get pods -n homelab -l app.kubernetes.io/name=teleport-cluster

# Auth logs
kubectl logs -n homelab -l app.kubernetes.io/component=auth --tail=50

# Proxy logs
kubectl logs -n homelab -l app.kubernetes.io/component=proxy --tail=50

# Local access (bypass Cloudflare)
kubectl port-forward -n homelab svc/homelab-teleport-web 3080:3080
# Then open http://localhost:3080
```

### Auth stuck in `Init:CrashLoopBackOff` (2026-12-08 to 12-10)

Up to 19.0.2 the auth pod had a `remove-stale-socket` init container that ran
`rm -f /var/lib/teleport/debug.sock` before every start. Once the data moved to the T7 (#176),
the socket left by the previous pod could no longer be stat'd from the Docker VM, and the init
container failed on every start with `rm: can't stat '/var/lib/teleport/debug.sock': Operation not
supported`. Auth stayed down, so the proxies waited on it and `tp.rainforest.tools` was down too.

The debug service is now off (`debug_service.enabled: false`), so Teleport makes no socket in the
data directory and nothing needs deleting. The cost is `teleport debug` (changing the log level
without a restart); set `log.severity` and restart instead. Never add a Unix socket under a T7
path again. A leftover `debug.sock` from before the fix is harmless; delete it from the Mac
(not from a pod) if it is there:

```bash
T="/Volumes/Samsung T7 Touch/homelab-data/teleport"
ls -l "$T/debug.sock" && rm "$T/debug.sock"
```
