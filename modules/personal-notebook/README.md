# personal-notebook

Runs the personal-notebook app (Bullet Journal notebooks at `/notebooks`) with its DB, page images and search index in one Docker volume at `/data`.

With `import_volume` set to personal-calibre's app-data volume, the volume is mounted read-only and the app copies calibre's notebooks on its first start with an empty `/data`. `ollama_url` serves page search embeddings and OCR; `ocr_model` becomes `NOTEBOOK_OCR_MODEL` only when non-empty.

## Personal Notebook (`library.rainforest.tools/notebooks`)

`modules/personal-notebook` runs the notebook app split out of calibre: the notebook DB, page
images, page search index, OCR, the bujo inbox and the notebook MCP tools. It is a Next app with
`basePath: /notebooks`, published on `127.0.0.1:8086` with 256Mi (calibre went from 512Mi to
256Mi in the same change). The tunnel routes `library.rainforest.tools` path `^/notebooks(/|$)`
to it behind Access. The other paths on that hostname are in `modules/library-hall/README.md`.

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
