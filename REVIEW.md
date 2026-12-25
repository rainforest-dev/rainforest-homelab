# Review guide

Pull requests here are reviewed by the subagents in `.claude/agents/review-*.md`.
The `Claude Review` workflow runs the ones the changed paths call for, checks their
findings and posts them as inline comments plus one summary. The loop runs the same
subagents before it opens a PR.

| Reviewer | Runs when the PR changes | Asks |
|---|---|---|
| `review-correctness` | anything | Does the change do what it says without breaking what it touches? |
| `review-exposure` | `*.tf`, `modules/**`, `workers/**`, `configs/**`, `scripts/**`, any docs or example file | After apply, can anyone reach something new? Does a secret land in this public repo? |
| `review-apply-safety` | `*.tf`, `.terraform.lock.hcl`, `modules/**`, `workers/**`, `configs/**`, `docs/**`, `AGENTS.md`, `CLAUDE.md`, module READMEs | What will apply really do to running services and data, and is the runbook still true? |
| `review-spec` | a head branch starting with `loop/` | Does it meet the task's acceptance criteria, and are its claims backed? |

## Rules reviewers cite

- `modules/cloudflare-tunnel/README.md` "Cloudflare Tunnel Configuration", including "The remote tunnel config
  overrides the ConfigMap"
- `configs/docker-mcp-gateway/README.md` (loopback binding, Host header rewrite, reload with
  `bootout`/`bootstrap`, not `kickstart`)
- `modules/personal-memories/README.md` and `modules/personal-calibre/README.md` (`^/mcp$` tunnel rules, gateway secret,
  `127.0.0.1` publishing) and `workers/oauth-gateway/README.md` "OAuth Worker deploy" (Terraform uploads the Worker; never `wrangler deploy`)
- AGENTS.md "Traps that fail silently or lose data" and "Security Considerations"

## Severity

`🔴 blocking`: a new unauthenticated path from the internet, a secret in the repo, data
loss on apply, a change that silently does nothing, or a runbook made wrong.
`🟡 optional`: everything else.

## Merging and when the owner is needed

[.claude/review/merge-policy.md](.claude/review/merge-policy.md) says when a PR needs the owner
and when an agent may merge it. It is shared by every repo and rendered by
`scripts/sync-review-agents.py` in the vault; edit the source, never the copy.

The branch rule on `main` requires `Claude Review`. Renaming a required check, or changing when it
runs, changes what a merge requires. GitHub does not require the other checks, but the merge policy
still wants them green.

Here, "delete or lose data" includes replacing a PVC, a Docker volume, the PostgreSQL release or
a `random_password` that feeds live secrets, and "a new way in" includes a tunnel route.

### Also needs the owner

Nothing beyond the policy.

## Not worth a comment

`terraform fmt` style, provider version taste, and anything in code the PR did not
change. Placeholders such as `<PI_IP>` are intentional.
