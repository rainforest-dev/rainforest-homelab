# Hindsight (shared agent memory, "agentmem")

Hindsight ([vectorize-io/hindsight](https://github.com/vectorize-io/hindsight), MIT) from its
published image, with PostgreSQL + pgvector beside it. Agents keep facts here that they pick up
in conversation; Obsidian stays the place for reviewed notes.

| Piece | Where |
|---|---|
| API + MCP | `127.0.0.1:8888`, one MCP endpoint per bank at `/mcp/<bank>/` |
| Control plane (UI) | `127.0.0.1:9999`, and `https://agentmem.<domain>` behind Access |
| PostgreSQL 18 + pgvector | container `homelab-hindsight-db`, volume `homelab-hindsight-db-data`, no published port |
| Public MCP | `https://agentmem-<bank>-mcp.<domain>/mcp` through the OAuth Worker |

## Banks

| Bank | Who connects | MCP tools |
|---|---|---|
| `personal` | claude.ai, Claude Code (personal), Hermes (REST on loopback) | read + `retain` |
| `shared` | every agent | read only (`recall`, `reflect`, …); you promote memories into it in the UI |
| `work` | only with `enable_agentmem_work = true` | read + `retain` |

Each bank's `mcp_enabled_tools` is Hindsight's own allowlist: any other tool returns an error,
so agents cannot delete memories, clear a bank, or edit its config or mission. The control plane
and Hermes use the REST API, which the allowlist does not cover; neither is reachable from
outside (the tunnel rule matches only `/mcp/<bank>/`).

The banks and their missions are in the root `main.tf` (`local.agentmem_banks`). Terraform
creates them and sets `retain_mission`, `mcp_server_instructions` and `mcp_enabled_tools` with
the REST API from this Mac (`terraform_data.bank`), so the apply needs the container up.

## Authentication

`HINDSIGHT_API_TENANT_EXTENSION=...ApiKeyTenantExtension` makes every API and MCP request need
`Authorization: Bearer <key>` (`terraform output -raw agentmem_api_key`); without it, `401`.
The OAuth Worker sends the key for every `agentmem-*-mcp` host and drops the client's own
token, as it does for `n8n-mcp`. `/health` answers without a key.

## LLM

Retain (fact extraction), consolidation and reflect call an LLM. The default is the
`claude-code` provider on your Claude subscription with `claude-haiku-5-5`. In Docker on a Mac
the host's `claude auth login` cannot be used: the container runs the Linux CLI bundled with
`claude-agent-sdk`, so give it a long-lived token instead:

```bash
claude setup-token        # prints sk-ant-oat01-...; put it in terraform.tfvars as hindsight_llm_api_key
```

Upstream calls this provider personal-use only and documents it for Linux hosts; Docker on a
Mac with the bundled CLI is not an upstream recipe, so check the first retain (below). Usage
counts against the subscription. One LLM serves every bank: Hindsight has no per-bank provider
without a custom image (its `bank-llm-routing` extension is not on PyPI).

Embeddings and reranking run inside the image (the full image), so nothing else is called.

## Memory

Upstream: API 1.5 GB minimum, 2 GB recommended (idle 0.8-1.0 GB, 1.2-1.5 GB under load);
PostgreSQL 512 MB minimum, 1 GB recommended. Limits are 2Gi and 1Gi, all inside the Docker
Desktop VM. Measure after a week with `docker stats --no-stream homelab-hindsight homelab-hindsight-db`.

## Backups

`docker-volume-backup` stops `homelab-hindsight-db` while it copies the volume at 03:30 (label
`docker-volume-backup.stop-during-backup`), then starts it again. The archive goes to Garage and
the T7 like the other volumes. The T7 is not encrypted.

## Check after an apply

```bash
KEY=$(terraform output -raw agentmem_api_key)
curl -s localhost:8888/health                                              # 200, database ok
curl -s -o /dev/null -w '%{http_code}\n' localhost:8888/v1/default/banks   # 401 without the key
curl -s -H "Authorization: Bearer $KEY" localhost:8888/v1/default/banks    # personal, shared
# one retain end to end (exercises the LLM):
curl -s -H "Authorization: Bearer $KEY" -H 'Content-Type: application/json' \
  -d '{"items":[{"content":"Rainforest prefers Traditional Chinese replies."}]}' \
  localhost:8888/v1/default/banks/personal/memories
docker logs --tail 50 homelab-hindsight                                    # no LLM errors
curl -sI https://agentmem-personal-mcp.<domain>/mcp                        # 401 from the Worker
```

Then add `https://agentmem-personal-mcp.<domain>/mcp` as a connector in a client and call
`recall`; on the shared host, `retain` must be refused.

## Hermes

Hermes runs on this Mac and talks to the API directly (no OAuth), with the official plugin:

```bash
hermes plugins install hindsight      # answer "no" to "use as memory provider now?"
```

`~/.hermes/hindsight/config.json`:

```json
{ "mode": "local_external", "api_url": "http://127.0.0.1:8888", "bank_id": "personal",
  "auto_retain": true, "auto_recall": true }
```

```bash
printf 'HINDSIGHT_API_KEY=%s\n' "$(terraform output -raw agentmem_api_key)" >> ~/.hermes/.env
hermes config set memory.provider hindsight
launchctl kickstart -k gui/$(id -u)/ai.hermes.gateway
```

The plugin retains each turn's user and assistant text plus one line per tool call, never tool
output. The `personal` mission keeps only what Rainforest says; other people's Discord messages
are covered by the same mission, not by a filter.
