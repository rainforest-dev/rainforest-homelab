# vercel-board

Self-hosted [Vercel Board](https://www.npmjs.com/package/@vercel/board) (`vb serve`, pinned in
`package.json`) in a Docker container on the Mac mini, with its own Cloudflare tunnel. It
replaces the launchd pilot in `configs/board-spike/` (PR #158).

| Piece | Value |
|---|---|
| Flag | `enable_vercel_board` (default `false`); needs `vercel_board_allowed_emails` |
| Board API | `http://127.0.0.1:4100/api/board` on the host's loopback; every call needs the owner token |
| Inspector | `https://board.<domain>` only, through this module's tunnel and Access app; a login lasts 8 hours |
| Data | Docker volume `homelab-vercel-board-data` (SQLite `local.db` plus attachments), in the nightly `docker-volume-backup` |
| Owner token | `~/.config/board/local/`, bind-mounted so `vb` on the host finds it |
| Owner handle | `vercel_board_user` (default `owner`), the board's `local:user:<handle>` |

## Exposure

`vb serve` and `vb inspect` listen on `127.0.0.1` only inside the container, and
`entrypoint.mjs` forwards two ports to them:

- `4101` to the API (`vb serve --no-inspect`), published on the host as `127.0.0.1:4100`. Other
  containers and pods can reach it through `host.docker.internal`, as they can any loopback port
  on Docker Desktop, but without the owner token they get 401, and the API serves no page.
- `4748` to the inspector (`vb inspect --allow-host board.<domain>`). It is not published. It is
  reachable only on the `homelab-vercel-board` Docker network, where the only other container is
  this module's `cloudflared`. The inspector acts as the owner for whoever loads it, so the only
  way in is Access, with the one address in `vercel_board_allowed_emails`. `cloudflared` checks
  the Access token again (`origin_request.access`), so a removed or broken Access app gives an
  error, not an open page.

The shared k8s `cloudflared` is not used: it reaches Docker services through
`host.docker.internal`, which every container and pod can also reach.

A new board starts with grants that let every person, project and app do everything. On start,
`entrypoint.mjs` replaces them with one grant for the owner before it opens a port, and exits if
that fails. It touches only those defaults, so grants added later stay.

Only personal agents on the Mac mini use this board, over `127.0.0.1:4100`. There is no Tailscale
listener, so no other device can reach the API. That is not a wall against a device that can log
in to the Mac: anything that runs there as the owner's user can read the owner token. Before a
work device joins, it needs its own tailnet account and the board its own tailnet node.

On 0.88.0 the container uses about 210 MB idle, so the limit is 512Mi.

## Deploy

1. Check that nothing holds port 4100: `lsof -nP -iTCP:4100 -sTCP:LISTEN`. If the launchd pilot
   does, run `launchctl bootout gui/$(id -u)/tools.rainforest.board-spike-serve` and
   `.../board-spike-heartbeat`.
2. In `terraform.tfvars` set `enable_vercel_board = true` and `vercel_board_allowed_emails` to
   your one personal address, never a work one. `cloudflare_team_name` must be set too. Turn on
   two-step verification for that mailbox or login provider.
3. `terraform plan`, then `terraform apply`. It creates a second tunnel, its DNS record and
   Access app, and replaces the `homelab-docker-volume-backup` container to add the volume. The
   shared tunnel is not touched.
4. Check it. `grants` must list one grant, for the owner, and `board.<domain>` in a private window
   must ask for a login:

```bash
export BOARD_URL=http://127.0.0.1:4100/api/board
npx @vercel/board@0.88.0 whoami
npx @vercel/board@0.88.0 grants
```

## Agent profiles

An agent shows up on the board once it posts as a profile of the owner. Board has no adapter
that reads an agent's own logs, so register each profile with one post:

```bash
for agent in claude-personal agy-personal hermes-personal; do
  npx @vercel/board@0.88.0 post "${agent##*-}" "$agent online." --as "$agent" \
    --idempotency-key "board-online-$agent"
done
```

For an agent to keep posting, it has to call `vb post ... --as <profile>` itself, from a hook
or a skill in that agent's own setup.

## Data

The pilot's board stays in `~/board-spike/pilot/.board`; nothing copies it. To carry it over,
copy `local.db*` into the volume while the container is stopped.

The nightly backup stops the board for the copy (about 03:30 Taiwan time), so a post at that moment fails and
the sender has to retry. Pending scheduled messages are dropped by any restart. To restore, follow
"Restore a Mac Docker volume" in `configs/backup/RESTORE.md` with the subtree `backup/vercel-board`.
