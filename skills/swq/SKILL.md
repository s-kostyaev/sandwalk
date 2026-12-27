---
name: swq
description: Run quick, stateless web, local-document, or GNU Info searches and single-page fetches via the `swq` CLI over Sandwalk adapters (SearXNG by default, or Exa/Tavily/Serper/ddgr/texiq/ugrep+/qmd). Use for ad-hoc lookup and page reading when you do NOT need a durable `deep-research` workspace, provenance database, or reviewed report.
---

# swq

Use `swq` for stateless discovery and fetching without initializing a Sandwalk
workspace or SQLite database. `swq` reuses the same versioned JSON adapters as
`sandwalk` and returns bounded JSON envelopes.

Do **not** use `swq` while `deep-research` is active. Inside `deep-research`,
use `sandwalk search` and `sandwalk fetch` exclusively so hits and snapshots are
recorded in the workspace.

## Search

```console
swq search "<query>" [--limit 10] [--adapter <executable>]
```

Adapter resolution matches `sandwalk`:

1. Explicit `--adapter <executable>`
2. `--source-index <dir>` → `sandwalk-search-qmd`
3. `--source-root <dir>` → `sandwalk-search-ugrep`
4. `SANDWALK_SEARCH_ADAPTER` (if non-empty)
5. Default: `sandwalk-search-searxng`

Common overrides:

- **Exa** (requires `EXA_API_KEY`; optional `SANDWALK_EXA_TYPE`, default `auto`,
  accepts `auto`, `lite`, `neural`, `keyword`, `fast`, `deep`):
  `SANDWALK_SEARCH_ADAPTER=sandwalk-search-exa swq search "<query>"` or
  `swq search "<query>" --adapter sandwalk-search-exa`
- **Tavily / Serper**: set `TAVILY_API_KEY` / `SERPER_API_KEY` and select
  `sandwalk-search-tavily` / `sandwalk-search-serper`.
- **GNU Info (`texiq`)**: `swq search "<query>" --adapter sandwalk-search-texiq`
  (add `--source-root <info-dir>` only when an explicit Info directory is
  needed).
- **Local files**: `swq search "<query>" --source-root <dir>` (never pass both
  `--source-root` and `--source-index`).
- **Explicit ddgr fallback**: `swq search "<query>" --adapter sandwalk-search-ddgr`

`--limit` must be an integer from `1` to `25` (default `10`).

Treat returned `snippet` text as discovery metadata only—never cite or rely on
it as the full content of a page.

## Fetch and inspect

```console
swq fetch "<url-or-locator>" [--out-dir <empty-or-new-dir>] [--source-root <dir>] [--adapter <executable>] [--browser-session <slug>] [--headed]
```

Without `--adapter`, `swq fetch` routes by scheme just like `sandwalk`:

- `info://texiq/...` → `sandwalk-fetch-texiq`
- `qmd://...` → `sandwalk-fetch-qmd`
- `file://...` → `sandwalk-fetch-file`
- YouTube URLs → `sandwalk-fetch-youtube`
- `http://` / `https://` → `sandwalk-fetch-web` (curl/pandoc with bounded
  `ixprobe` JS fallback, and Docling for PDFs; `--adapter sandwalk-fetch-scrim`
  remains available explicitly for browserless environments)

When a page requires user login or blocks headless browsers (for example
returning HTTP `403` / `bot-challenge` or `login-wall`):

- For bot-sensitive public pages, retry with `--headed`:
  `swq fetch "<url>" --headed`
- For authenticated pages, first let the user sign in via
  `ixprobe handoff --session <slug> --url "<login-url>"` and confirm, then
  fetch with that persistent session:
  `swq fetch "<url>" --browser-session <slug> [--headed]`
- Passing `--browser-session` or `--headed` routes directly to
  `sandwalk-fetch-ixprobe` (skipping static `curl`/`scrim`). Inside a sandbox
  (such as `srt`), make sure the user started `ixprobe serve` on the host.

When `--out-dir` is omitted, artifacts are written to a fresh directory under
`SWQ_CACHE_DIR`, `XDG_CACHE_HOME/swq`, or the platform cache directory
(`~/Library/Caches/swq` on macOS, `~/.cache/swq` on Linux).

`swq fetch` verifies the manifest and primary document SHA-256 and returns
pointers rather than printing the document body to stdout:

- `document_path`: path to the normalized primary document
- `document_media_type`: `text/markdown` or `text/plain`
- `document_bytes`, `document_sha256`, `final_url`, `manifest_path`,
  `structure_path`

Inspect the returned file according to its declared media type:

- `text/markdown`: inspect headings and narrow sections with `mq` before
  reading bounded ranges.
- `text/plain`: search with `rg -n`, then read only bounded line ranges around
  matches. Do not run `mq` on plain text or load a long document whole.

## Handle errors

`swq` prints `{"ok":false,"error":{"code":"...","message":"..."}}` (with an
optional `next` command) and exits with status `1`.

- `SEARCH_SERVICE_FAILED` (managed/external SearXNG unavailable): run
  `sandwalk search-service status`, or explicitly retry with another configured
  adapter such as `sandwalk-search-exa` (never switch silently without reason).
- `SEARCH_ADAPTER_FAILED` / `FETCH_ADAPTER_FAILED`: read the domain tag
  (`[contract]`, `[environment]`, `[target]`, `[timeout]`, `[protocol]`). Fix
  missing keys (for example `EXA_API_KEY`), invalid limits, missing binaries, or
  blocked targets before retrying.
- `INVALID_OUTPUT_DIRECTORY`: pass a new or empty `--out-dir`, or omit it to
  use a fresh cache directory.
- `FETCH_ARTIFACT_ERROR` / `FETCH_PROTOCOL_ERROR`: the adapter omitted or
  corrupted its manifest or primary document; do not use partial output from
  that directory.
