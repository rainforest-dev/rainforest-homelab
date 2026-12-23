# Docker MCP Gateway (Grafana, GitHub, and more)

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

## Transport: streamable HTTP only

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
(`docker-mcp`, `calibre-mcp`, `memories-mcp`, `agentmem-*-mcp`, …) is its own issuer and protected resource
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

## Config and secrets (profile + Keychain, never in git)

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

## n8n is not in the gateway

The catalog `n8n` server (n8n-mcp) was removed from the `default` profile on 2026-12-05: it could
not create workflows (a Zod 4 bug), and the official n8n MCP (see `modules/n8n/README.md`, "n8n MCP (official, behind the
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

## Grafana specifics

Grafana runs on the Raspberry Pi. Use a **Viewer** (read-only) service-account
token; the gateway exposes all tools including writes, so a read-only token is the
guard against accidental mutation. Never point `grafana.url` at
`gfn.rainforest.tools` — that goes through Cloudflare Access and the MCP server
chokes on the login HTML. The `default` profile holds
`grafana.url = http://<PI_IP>:30080`, pointing straight at the Pi.

### History: containers could not reach the LAN (2026-05 to 2026-09)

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

## Gotcha: tool-name collisions

The managed gateway refuses to start on a tool-name collision (older gateway versions
silently deduped). `memory` and the old catalog `n8n` server both exposed `search_nodes`, which
was worked around by disabling `memory.search_nodes`; with `n8n` removed (2026-12-05) that is
re-enabled. If two servers collide again, disable one tool with
`docker mcp profile tools default --disable <server>.<tool>`. A `--dry-run` does NOT surface this — the collision
check runs at "loading configuration", after tool listing.

## Adding a new MCP server that needs config or secrets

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
