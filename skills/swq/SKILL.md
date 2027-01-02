---
name: swq
description: Run quick, stateless web, local-document, or GNU Info searches and single-page fetches via the `swq` CLI over Sandwalk adapters (SearXNG by default, or Exa/Brave/Tavily/Serper/Firecrawl/Kagi/ddgr/texiq/ugrep+/qmd; plus Firecrawl/Jina/Tavily/Exa fetch). Use for ad-hoc lookup and page reading when you do NOT need a durable `deep-research` workspace, provenance database, or reviewed report.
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
- **Brave** (requires `BRAVE_API_KEY`; optional `SANDWALK_BRAVE_MODE`: `web`
  default or `llm-context`):
  `swq search "<query>" --adapter sandwalk-search-brave`
- **Tavily / Serper / Kagi**: set `TAVILY_API_KEY` / `SERPER_API_KEY` /
  `KAGI_API_KEY` and select `sandwalk-search-tavily` / `sandwalk-search-serper`
  / `sandwalk-search-kagi`.
- **Firecrawl**: set `FIRECRAWL_API_KEY` (optional when a custom self-hosted
  `SANDWALK_FIRECRAWL_ENDPOINT` is set) and select `sandwalk-search-firecrawl`.
- **SearXNG pacing**: `sandwalk-search-searxng` paces requests by
  `SANDWALK_SEARXNG_MIN_INTERVAL_MS` (default `1000`, `0` disables).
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
swq fetch "<url-or-locator>" [--out-dir <empty-or-new-dir>] [--source-root <dir>] [--adapter <executable>] [--browser-session <slug>] [--headed] [--no-cache] [--cache-ttl <seconds>]
```

Without `--adapter`, `swq fetch` routes by scheme just like `sandwalk`:

- `info://texiq/...` → `sandwalk-fetch-texiq`
- `qmd://...` → `sandwalk-fetch-qmd`
- `file://...` → `sandwalk-fetch-file`
- YouTube URLs → `sandwalk-fetch-youtube`
- `http://` / `https://` → `sandwalk-fetch-web` (per-host pacing & `429`
  cooldowns, native OCaml `sandwalk-fetch-domain-api` fast path for GitHub
  text blobs/READMEs/issues/PRs with optional `GITHUB_TOKEN`, Wikipedia REST
  articles, Hacker News items, and Stack Exchange questions/answers — opt out
  with `SANDWALK_DOMAIN_API=0` — falling back transparently to `curl`/`pandoc`
  with bounded `ixprobe` JS fallback and short non-PDF host JS-shell hints, and
  Docling for PDFs; HTTP `429`/`404`/`410` do not escalate to `ixprobe`;
  explicit `--adapter` options remain available for `sandwalk-fetch-exa`,
  `sandwalk-fetch-firecrawl`, `sandwalk-fetch-jina`, `sandwalk-fetch-tavily`,
  and browserless `sandwalk-fetch-scrim`)

When a page requires user login or blocks headless browsers (for example
returning HTTP `403` / `bot-challenge` or `login-wall`):

- For bot-sensitive public pages, retry with `--headed`:
  `swq fetch "<url>" --headed`
- For authenticated pages, first let the user sign in via
  `ixprobe handoff --session <slug> --url "<login-url>"` and confirm, then
  fetch with that persistent session:
  `swq fetch "<url>" --browser-session <slug> [--headed]`
- For blocked public articles, you can also try explicit remote API fetch
  adapters: `--adapter sandwalk-fetch-jina` (works anonymously or with optional
  `JINA_API_KEY`), `--adapter sandwalk-fetch-exa` (`EXA_API_KEY`, optional
  `SANDWALK_EXA_LIVECRAWL`, default `fallback`),
  `--adapter sandwalk-fetch-firecrawl` (`FIRECRAWL_API_KEY`, optional on custom
  `SANDWALK_FIRECRAWL_ENDPOINT`), or `--adapter sandwalk-fetch-tavily`
  (`TAVILY_API_KEY`, optional `SANDWALK_TAVILY_EXTRACT_DEPTH`: `basic` default
  or `advanced`).
- Passing `--browser-session` or `--headed` routes directly to
  `sandwalk-fetch-ixprobe` (skipping static `curl`/`scrim`). Inside a sandbox
  (such as `srt`), make sure the user started `ixprobe serve` on the host.

When `--out-dir` is omitted, `swq fetch` uses a TTL URL cache (default `1800`s,
configurable via `--cache-ttl <seconds>` or `SWQ_CACHE_TTL`; pass `--no-cache`
or `--cache-ttl 0` to bypass cache reads) stored under
`<swq-cache-dir>/url-cache/` (`SWQ_CACHE_DIR`, `XDG_CACHE_HOME/swq`,
`~/Library/Caches/swq` on macOS, or `~/.cache/swq` on Linux). Cache hits
reverify the manifest and primary document SHA-256 and return `"cached": true`;
fresh fetches write into a fresh cache directory and return `"cached": false`.

`swq fetch` verifies the manifest and primary document SHA-256 and returns
pointers rather than printing the document body to stdout:

- `document_path`: path to the normalized primary document
- `document_media_type`: `text/markdown` or `text/plain`
- `document_bytes`, `document_sha256`, `final_url`, `manifest_path`,
  `structure_path`, `cached`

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
