# n8n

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


## Shared inbox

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
