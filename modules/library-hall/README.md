# library-hall

Runs the library hall, the 3D hall at `/` of `library.rainforest.tools`. It keeps no data: the page is static, and `/api/items` gathers every collection's hall items server-side.

`collection_urls` gives each collection as the container reaches it, base path included (`books = "http://host.docker.internal:8082/books"`); each becomes `LIBRARY_<NAME>_URL`, and the hall reads `<url>/api/hall-items` with a 5 s timeout. A collection with no URL is left off the shelves, and one that is down is named on the page while the others still load.

`vault_system_path` is the vault's `_system` folder, mounted read-only at `/vault-system`. The hall reads `Topic-Map.md` there (`LIBRARY_TOPIC_MAP`) and renames each item's topics through it, so a book, an article, a wiki page and a notebook on one subject share a bookcase. It reads the file again whenever it changes, so an edit in Obsidian shows on the next load without a restart. The folder is mounted rather than the file because Obsidian and iCloud save by replacing the file, which a single-file bind mount would not follow. Empty, nothing is mounted and every collection's topics stay as they are.

## Library (`library.rainforest.tools`)

One hostname, one app per path, one Access application (owned by the `library` entry in
`locals.tf`; the path entries set `internal = true`):

| Path | App | Port |
|---|---|---|
| `^/(books\|opds)(/\|$)` | personal-calibre (Next `basePath: /books`) | 8082 |
| `^/notebooks(/\|$)` | personal-notebook (`basePath: /notebooks`) | 8086 |
| `^/(rack\|kb)(/\|$)` | reading-room (`modules/rss-manager`) | 8084 |
| everything else | library-hall, the 3D hall at `/`, and `/_shell/*` | 8087 |

- **Hall:** `modules/library-hall`, 256Mi, no volume. Its page is static and `/api/items`
  gathers each collection's `/api/hall-items` server-side through `LIBRARY_<NAME>_URL`
  (`host.docker.internal:<port>/<base>`), never through Cloudflare. A collection that is down is
  named on the page and the other shelves still load.
- **Topics:** the hall renames every item's topics through the vault's `_system/Topic-Map.md`,
  mounted read-only with the rest of `_system` at `/vault-system`. Edit the map in Obsidian; the
  hall rereads it when it changes, with no apply or restart.
- **Old hostnames:** `calibre.rainforest.tools` and `rss.rainforest.tools` keep their routes.
  Both apps answer an old page URL with a permanent redirect to the same page in the library,
  and keep serving feeds, APIs and MCP on the old hostname. Calibre answers nothing outside
  `/books`, so `/opds`, `/api/*`, `/files/*` and `/mcp` answer `308` to the same path under it
  on any hostname; an OPDS reader that does not follow redirects needs its URL changed to
  `/books/opds`.
- **Order:** the `library-hall` image must exist in GHCR before the plan: the module resolves
  its digest at plan time, so a missing image fails the whole plan. It is published by the
  monorepo release, with the calibre image that serves `/books`.
- **Check after an apply:** `curl -sI https://library.rainforest.tools/` is a `302` to Access, and
  `docker logs homelab-library-hall` is quiet. The hall names any shelf it could not load.


## Library MCP (behind the OAuth Worker)

Clients connect at `https://library-mcp.rainforest.tools/mcp`. The Worker routes that hostname
(never `?backend=`) to `https://library-mcp-internal.rainforest.tools/api/mcp`, whose tunnel rule
matches only `^/api/mcp$`; the hall's pages stay behind Access on `library`. It serves
`search_library`, the hall's merged search over books, notebooks, the rack and the KB, and lists
calibre's book tools and the notebook tools, forwarding each call to `<collection url>/mcp` with
that app's own gateway secret and the caller's login. `calibre-mcp` keeps working for clients
that have not moved.

- **Secret:** `random_password.library_mcp_secret`, written to the Worker as
  `LIBRARY_GATEWAY_SECRET` and to the hall as `LIBRARY_MCP_SECRET`. The hall also gets
  `LIBRARY_BOOKS_MCP_SECRET` (calibre's secret) and `LIBRARY_NOTEBOOKS_MCP_SECRET`. Read it with
  `terraform output -raw library_mcp_secret`.
- **Order:** the hall image with `/api/mcp` (monorepo release), then rebuild the Worker bundle
  and `terraform apply`. A Worker that routes library-mcp with no `LIBRARY_GATEWAY_SECRET`
  answers 503.
