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

## Human needed

Every summary carries `<!-- claude-review-human-needed: yes|no -->` and a one-line
`<!-- claude-review-reason: ... -->`. Answer `yes` when any of these holds, and `no` only when
none does:

- applying it can delete or lose data: a stateful resource destroyed or replaced, a volume,
  database, bucket or backup removed;
- it opens a new way in from outside: a new public hostname, tunnel route or port, or
  authentication removed or loosened on an existing one;
- it changes the review rules themselves: this file, `.claude/agents/review-*.md`, the
  `Claude Review` workflow, or which checks a merge requires;
- it changes what agents are told to do: `AGENTS.md`, `CLAUDE.md`, or a skill;
- you cannot tell whether one of these holds.

An ordinary Terraform, infrastructure or CI change is `no`: the review covers it, and the
owner still runs the apply.

## Merging

An agent may merge a PR without asking the owner when all of these hold on the PR's
current head:

- every CI check is green;
- Claude Review reports no blocking finding;
- its verdict is `claude-review-human-needed: no`, and `claude-review-head` names that commit.

On `yes`, or when there is no verdict, leave the PR open and tell the owner the reason. A
`yes` does not fail the `Claude Review` check, so do not turn on GitHub auto-merge before
reading the verdict. A loop PR (head branch `loop/`) is merged only by the owner or by the
loop's dispatcher under its own gates.

Merging is not applying: only the owner runs `terraform apply`.

## Not worth a comment

`terraform fmt` style, provider version taste, and anything in code the PR did not
change. Placeholders such as `<PI_IP>` are intentional.
