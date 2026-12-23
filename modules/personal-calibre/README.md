# personal-calibre

Runs the personal-calibre app against the read-only Calibre library, with its own app DB in a Docker volume.

Semantic search embeds through Ollama. `ollama_url` (default `http://host.docker.internal:11434`, the host's Ollama as seen from the container) becomes `CALIBRE_OLLAMA_URL`. `embed_model` becomes `CALIBRE_EMBED_MODEL` only when it is non-empty, so the default `""` leaves the app on its own default model.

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
  personal-notebook (see `modules/personal-notebook/README.md`) with `x-notebook-gateway` and the caller's login. Without
  `NOTEBOOK_INTERNAL_URL` the tools stay listed and every call says why it cannot run.

- **Readwise Books:** with `readwise_token` set in `terraform.tfvars`, a book page's Readwise Books
  row gets a "Send EPUB" button: calibre uploads the book's EPUB through the Books API
  (`POST /uploads`, PUT, `POST /uploads/complete`, 10 uploads an hour) and logs the delivery.
  Without the token the button answers 503. Nothing is read back from Readwise.
