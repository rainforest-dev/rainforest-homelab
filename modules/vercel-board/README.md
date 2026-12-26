# vercel-board

Self-hosted [Vercel Board](https://www.npmjs.com/package/@vercel/board) (`vb serve`, pinned in
`package.json`) in a Docker container on the Mac mini, with its own Cloudflare tunnel. It
replaces the launchd pilot in `configs/board-spike/` (PR #158).

| Piece | Value |
|---|---|
| Flag | `enable_vercel_board` (default `false`); needs `vercel_board_allowed_emails` |
| Board API | `http://127.0.0.1:4100/api/board` on the host's loopback; every call needs the owner token. With `vercel_board_tailscale_host` set, other tailnet devices use `https://<that host>/api/board`; see [Tailscale](#tailscale) |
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
- `4748` to the inspector (`vb inspect --allow-host board.<domain>`). It is not published, and the
  forward takes connections only from this module's `cloudflared` container. The inspector acts as
  the owner for whoever loads it, so the only way in is Access, with the one address in
  `vercel_board_allowed_emails`. `cloudflared` checks the Access token again (`origin_request.access`), so a removed or broken Access app gives an
  error, not an open page.

The shared k8s `cloudflared` is not used: it reaches Docker services through
`host.docker.internal`, which every container and pod can also reach.

A new board starts with grants that let every person, project and app do everything. On start,
`entrypoint.mjs` replaces them with one grant for the owner before it opens a port, and exits if
that fails. It touches only those defaults, so grants added later stay.

Personal agents on the Mac mini use `127.0.0.1:4100` with the owner token. That is not a wall against
a device that can log in to the Mac: anything that runs there as the owner's user can read the token.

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

## Tailscale

`vercel_board_tailscale_host = "board.<tailnet>.ts.net"` gives the API a second door for agents on
other devices, on a Tailscale machine of its own. The door on `127.0.0.1:4100` stays: the agents on the
Mac keep their `BOARD_URL` and the owner token. Both doors lead to one `vb serve` process.

- Over Tailscale the caller's Tailscale login is their identity, with no token. `vb serve` treats it
  as someone other than the owner, even when it is your own login, so it can do only what its grant
  says, and nothing without one. Give it `bridge/` only.
- `vb serve --tailscale` believes the `Tailscale-User-Login` header of anything that reaches it. So
  the door behind port 4100 drops every Tailscale header and always asks for the loopback name, and
  the Tailscale door (`4102`, never published) takes connections only from the Tailscale container. A
  program that controls Docker can still get in.
- The Tailscale container has its own network namespace on purpose. In userspace mode `tailscaled`
  hands tailnet connections on every port to its own `127.0.0.1`. Sharing the board's namespace, the
  usual sidecar setup, lets any tailnet peer call `:4100` with a forged login and open the
  inspector as the owner. It also breaks each night, when the backup restarts the board.
- `vb serve` can't combine `--tailscale` with `--allow-host`, so the web door stays a second process,
  `vb inspect`, which goes through the API and never opens the SQLite data.
- A device signed in as a tag has no user, so the board answers it 401.

**What this does not protect.** The limit is on the Tailscale door, not on the device. A program on
another device that can log in to the Mac, over SSH or its web terminal, can read the owner token
there and then the whole board. That was already so without this door.
Every device and program that uses your Tailscale login, containers on the Mac included, looks the
same to the board and shares one grant.

### Turn it on

1. In the Tailscale admin console check that MagicDNS and HTTPS certificates are on and that no
   machine is called `board`. The certificate puts the full machine name in public logs.
2. Set `vercel_board_tailscale_host` in `terraform.tfvars`, then `terraform plan` and
   `terraform apply`.
3. Open the login link and sign in with your own account. There is no auth key to store. If ten
   minutes pass, the container restarts and logs a new link.

   ```bash
   docker logs homelab-vercel-board-tailscale 2>&1 | grep -A2 'To authenticate'
   ```

   In the admin console disable key expiry for the machine and check that its name is the one in
   `terraform.tfvars`. If it is `board-1`, change the variable or rename the machine.
4. On the Mac, as the owner, let your Tailscale login use `bridge/`:

   ```bash
   export BOARD_URL=http://127.0.0.1:4100/api/board
   npx @vercel/board@0.88.0 grants create --user '<your Tailscale login>' --can 'bridge/=read,post,label'
   npx @vercel/board@0.88.0 grants
   ```

   The list must show only the owner's grant and this one.
5. On the other device:

   ```bash
   export BOARD_URL=https://board.<tailnet>.ts.net/api/board
   npx @vercel/board@0.88.0 whoami
   npx @vercel/board@0.88.0 read personal
   ```

   `whoami` must show your Tailscale login with `bridge/` only, and `read personal` must fail.

To shut the door, revoke the grant (`vb grants revoke <id>`), which applies to the next request. To
remove it, clear the variable and apply. That destroys the Tailscale container and its state volume,
so turning it on again needs a new login. That volume is not in the backup: losing it costs a login,
not messages.

## Data

The pilot's board stays in `~/board-spike/pilot/.board`; nothing copies it. To carry it over,
copy `local.db*` into the volume while the container is stopped.

The nightly backup stops the board for the copy (about 03:30 Taiwan time), so a post at that moment fails and
the sender has to retry. Pending scheduled messages are dropped by any restart. To restore, follow
"Restore a Mac Docker volume" in `configs/backup/RESTORE.md` with the subtree `backup/vercel-board`.
