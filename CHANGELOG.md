# Changelog

## Unreleased

## 0.11.1 — 2027-01-02

- Replace `Sqlite3.column_is_null` (requires `sqlite3 >= 5.4.0`) with a local
  `Sqlite3.Data.NULL` helper so `sandwalk` builds cleanly against `sqlite3 5.3.x`
  on macOS release runners.

## 0.11.0 — 2027-01-02

### Anti-block fetch/search adapters, stateless `swq` URL cache, and native OCaml domain API fast path

- Add native OCaml executable `sandwalk-fetch-domain-api` (`lib/domain_api/` +
  `bin/domain_api_fetch.ml`) wired ahead of `curl-pandoc` in `web-fetch` for
  official public APIs: GitHub (`blob`, repo `README`, `issues`/`pull`),
  Wikipedia REST HTML (excluding non-article namespaces and revision/view
  queries), Stack Exchange API v2.3, and Hacker News Algolia API, with instant
  unmatched exit `67`, transparent API fallback exit `68`, and
  `SANDWALK_DOMAIN_API=0` opt-out.
- Harden `adapters/web-fetch` to stop escalating HTTP `429`/`404`/`410` from
  `curl` to `ixprobe`, add portable `flock`-guarded per-host pacing,
  `Retry-After` cooldowns, and short-lived JS-shell hints (excluding `.pdf`).
- Add remote search and fetch API adapters: `sandwalk-search-brave` (`web` +
  `llm-context`), `sandwalk-search-kagi`, `sandwalk-search-firecrawl`,
  `sandwalk-fetch-exa` (`/contents`), `sandwalk-fetch-firecrawl` (`/v2/scrape`),
  `sandwalk-fetch-jina` (`r.jina.ai`, anonymous or authenticated), and
  `sandwalk-fetch-tavily` (`/extract`), with redirect refusal and recursive
  secret redaction.
- Add opt-out TTL URL cache (`--no-cache`, `--cache-ttl`, `SWQ_CACHE_TTL`) to
  stateless `swq fetch` (strictly isolated from `--out-dir` and `sandwalk`
  workspace snapshots).
- Bump managed SearXNG pinned multi-arch image digest to `2027.1.2-010a6fd67`
  and add client-side search pacing (`SANDWALK_SEARXNG_MIN_INTERVAL_MS`).
- Synchronize `sandwalk-fetch-ixprobe` manifest locale/timezone with `ixprobe`
  `v0.3.2`, extend AST purity rules to `lib/domain_api/`, and update `DESIGN.md`,
  `README.md`, and bundled `swq` / `deep-research` skills.

## 0.10.2 — 2026-12-28

- Release packaging workflow and standalone binary distribution fixes.

## 0.10.1 — 2026-12-28

### Direct `curl-pandoc → ixprobe` default web-fetch chain

- Simplify the default `sandwalk-fetch-web` escalation chain to 2 tiers
  (`curl-pandoc → ixprobe`), removing `scrim` from the automatic fallback path
  so JS-heavy pages escalate directly to native `ixprobe` (and its warm render
  pool under `ixprobe serve`).
- Keep `sandwalk-fetch-scrim` and `sandwalk-scrim-render` intact and tested for
  explicit opt-in via `--adapter sandwalk-fetch-scrim`.
- Update `DESIGN.md`, `README.md`, `swq` and `deep-research` skills, and cram
  test suites.

## 0.10.0 — 2026-12-27

### Native `ixprobe` browser renderer and Playwright removal

- Replace the Python/`uv`/Playwright browser fallback (`sandwalk-fetch-playwright`
  and `sandwalk-playwright-render`) with the native OCaml CDP adapter
  `sandwalk-fetch-ixprobe` backed by `ixprobe render --public-only --block-media`
  over system Chrome/Chromium/Brave (and transparently routed through
  `ixprobe serve` inside sandboxes such as `srt`).
- Simplify `sandwalk-fetch-web` to the bounded 3-tier chain
  `curl-pandoc → scrim → ixprobe`, while normalizing rendered DOM through the
  shared `sandwalk-web-html-filter.lua`, Pandoc, and `mq .tree` pipeline under
  the `ixprobe-rendered-dom-to-gfm-no-raw-html-v1` extraction profile.
- Add optional `--browser-session <slug>` and `--headed` flags to both
  `swq fetch` and `sandwalk fetch` (passed through `sandwalk.fetch.v1`) to
  dispatch directly to `sandwalk-fetch-ixprobe` when persistent login state
  (established via `ixprobe handoff`) or a headed browser window is explicitly
  needed, with actionable hints on `login-wall` and headless `bot-challenge`.
- Speed up GitHub Actions CI with the official `ocaml/opam` container and opam
  switch caching.
- Update `DESIGN.md`, `README.md`, `sandwalk explain FETCH_ADAPTER_FAILED`, the
  bundled `deep-research` and `swq` skills, and cram regression suites.

## 0.9.0 — 2026-12-26

### Lightweight `scrim` JS fallback and web HTML normalization

- Add `sandwalk-scrim-render` and `sandwalk-fetch-scrim` driving an ephemeral
  `scrim serve` JSONL session with public HTTP(S) initial and final URL
  validation, bounded 60s timeout and 20 MiB DOM limit, concurrent `stderr`
  draining, hidden-element (`display: none`, `content-visibility: hidden`, and
  pure-hidden `visibility: hidden`), decorative `<svg>`, and
  `script`/`noscript`/`style`/`template` stripping, link absolutization, and
  optional native Markdown capture.
- Update `sandwalk-fetch-web` (used automatically by both `sandwalk fetch` and
  `swq fetch`) to a bounded 3-tier dispatcher (`curl-pandoc → scrim →
  playwright`), escalating to Playwright only when `scrim` is unavailable or
  fails on a recoverable browser condition, never escalating on PDFs, contract
  rejections, or `login-wall`/`paywall` classifications, and preserving target
  vs environment error-domain classification symmetrically.
- Fix a POSIX shell exit-code bug in `adapters/web-fetch` where `if ! ...`
  reset `$?` to `0` before capturing Playwright's exit status, and add clean
  `EXIT`/signal cleanup traps across web fetch adapters.
- Add the shared Pandoc Lua filter `sandwalk-web-html-filter.lua` across
  `curl-pandoc-fetch`, `scrim-fetch`, and `playwright-fetch` so `gfm-raw_html`
  keeps `<br>` cells in simple GFM pipe tables, linearizes nested/multi-block
  layout tables instead of collapsing them into `[TABLE]`, strips decorative
  `data:image/svg+xml` base64 blobs while preserving non-empty alt text, and
  records `filter_sha256` in snapshot provenance.
- Add Pandoc degradation guards in `scrim-fetch` (falling back to
  `mq`-validated `scrim` native Markdown under
  `scrim-native-markdown-fallback-v1` or failing cleanly) and
  `playwright-fetch`.
- Synchronize `DESIGN.md`, `README.md`, `sandwalk explain FETCH_ADAPTER_FAILED`,
  and the bundled `deep-research` and `swq` skills, and expand cram regression
  coverage across `test/adapters.t`, `test/fetch.t`, `test/swq.t`,
  `test/audit-hardening.t`, and `test/guidance.t`.

## 0.8.0 — 2026-12-19

### Stateless search and fetch CLI (`swq`)

- Add companion `swq` executable (`swq search` and `swq fetch`) for stateless
  search and single-page fetching outside a Sandwalk research workspace,
  linking only `sandwalk.core`, `sandwalk.protocol`, and `sandwalk.runtime`
  (without SQLite/`sandwalk.store`).
- Extract shared adapter dispatch helpers (`Sandwalk_runtime.Dispatch`) so
  `sandwalk` and `swq` share default adapter resolution
  (`SANDWALK_SEARCH_ADAPTER` or `sandwalk-search-searxng`), URL-scheme fetch
  routing, timeouts, and managed SearXNG lifecycle guards.
- Verify fetched manifests and primary document SHA-256 digests in `swq fetch`,
  returning bounded artifact pointers (`document_path`, `document_media_type`,
  `document_bytes`, `document_sha256`, `manifest_path`) instead of printing
  document bodies to stdout, rejecting non-empty `--out-dir` paths, and
  cleaning up owned cache directories (`SWQ_CACHE_DIR` / platform cache) on
  failure.
- Bundle the portable `swq` agent skill (`share/sandwalk/skills/swq`), update
  `DESIGN.md` and `README.md`, and add end-to-end cram coverage in
  `test/swq.t`.

## 0.7.0 — 2026-12-18

### Failure diagnostics and finding revisions

- Preserve bounded UTF-8 `stderr` and classify adapter failures by domain
  (`contract`, `environment`, `stale-index`, `target`, `timeout`, `protocol`)
  across `fetch`, `search`, `visual`, `index`, `export`, and SearXNG service
  commands; distinguish contract (`64`), environment (`69`), and target (`65`)
  exit codes in `sandwalk-playwright-render` and `sandwalk-docling-normalize`.
- Add `sandwalk finding revise` (and optional `--claim-file` on
  `sandwalk finding repair`) so rejected findings can narrow or correct
  `claim_text` in a new draft revision while preserving attached text and
  visual evidence links.
- Add field-level `INVALID_FINDING_REVIEW` diagnostics, safe work-packet
  parsing (no uncaught exceptions on missing `integrity_md5`/`editable`),
  specific field errors in `sandwalk apply`, and optional `source_root` /
  `source_index` scope forwarding on `restart-search`.

### Provenance integrity, UTF-8 safety, and adapters

- Verify on-disk primary document SHA-256 against the declared manifest on
  `fetch` and against recorded provenance on `excerpt create`; commit SQLite
  transactions before overwriting `exports/report.md` and `exports/sources.md`
  on `draft submit` and `finalize`.
- Require single-line ATX headings (`^#{1,6}[ \t]+\S`) for `Heading` blocks so
  multi-line `# Heading\nProse` or `#1` blocks cannot bypass `Missing_citation`.
- Bound `CHALLENGE` classification in `sandwalk-playwright-render`
  (`< 4000` chars), tighten `sandwalk-fetch-web` escalation on short static
  pages with `<script>`/`<noscript>`, retain valid curl snapshots on optional
  JS-shell environment failures, and preserve primary `curl-pandoc` stderr.
- Fix `sandwalk-index-qmd` directory cleanup when files are skipped, publish
  `artifacts.original` and `mq` queryability checks in `sandwalk-fetch-qmd`,
  and unify UTF-8 quoting and byte-safe truncation across `Resume_pack.render`,
  report block previews, search queries, and `jq`-based search adapters.
- Refresh `AGENTS.md`, link `skills/deep-research/SKILL.md`, and add GitHub
  Actions CI (`.github/workflows/ci.yml`).

## 0.6.0 — 2026-12-18

### Research rigor and review gates

- Add per-step `--min-sources <N>` support (default `1`, schema v27) to
  `sandwalk plan add-step` and `sandwalk plan extend`; `sandwalk step complete`
  now enforces the distinct-source floor across claim-bearing evidence
  (`STEP_INSUFFICIENT_SOURCES`) and `sandwalk continue` keeps routing to new
  sources until the floor is met.
- Add labeled `[synthesis]` report blocks (`[synthesis]` / `> [synthesis]`),
  rendered deterministically as `**Synthesis:**` on finalization without
  requiring citation stuffing, while keeping factual blocks cited and rejecting
  all-synthesis (`REPORT_HAS_NO_CITATIONS`) or empty synthesis blocks
  (`REPORT_EMPTY_SYNTHESIS`).
- Make `review-report` work packets self-contained by including
  `fixed.writer_pack_path` plus each block's `kind` and `citations`, and return
  actionable validation diagnostics on `INVALID_REPORT_REVIEW` (with
  `sandwalk explain` coverage for `INVALID_REPORT_REVIEW`,
  `INVALID_FINDING_REVIEW`, and `STEP_INSUFFICIENT_SOURCES`).
- Preserve non-ASCII UTF-8 characters (such as Cyrillic) verbatim in rendered
  `exports/research-plan.md` titles and reasons instead of OCaml byte escapes.
- Update the `deep-research` skill and design docs with multi-source planning
  rules, mandatory independent reviewer subagent delegation, domain diversity
  guidance, and revision-2 repair protocol.

### Web fetch and browser fallback

- Bound `sandwalk-fetch-web` fallback heuristics by extracted Markdown size so
  substantial static pages containing inline CAPTCHA widgets, mount points, or
  `<noscript>` banners stay on `curl-pandoc` instead of triggering a false
  browser fallback.
- Bump pinned Playwright in `sandwalk-playwright-render` to `1.65.2`, harden
  non-public host/IP checks, support proxy-isolated sandboxes when direct DNS is
  blocked while keeping full local DNS checks whenever DNS is available, and add
  an automatic `--single-process --no-zygote` retry under macOS Seatbelt
  `MachPortRendezvousServer` restrictions.

## 0.5.0 — 2026-12-18

### Web search

- Add bundled hosted web-search API adapters implementing `sandwalk.search.v1`
  and `sandwalk.search-results.v1`: `sandwalk-search-exa` (`EXA_API_KEY`),
  `sandwalk-search-tavily` (`TAVILY_API_KEY`), and `sandwalk-search-serper`
  (`SERPER_API_KEY`), with bounded UTF-8 truncation and sanitized non-secret
  provenance.
- Support `SANDWALK_SEARCH_ADAPTER` to select the default web search adapter
  when `--adapter`, `--source-root`, and `--source-index` are not passed.
- Update `test/check_searxng_service.py` for Python 3.15 `importlib`
  compatibility and add deterministic mock-HTTP cram tests for the new search
  adapters.

## 0.4.0 — 2026-08-14

### Visual evidence

- Add immutable full-page visual evidence for retained PDFs and paginated rich
  documents, with direct Poppler rendering or an isolated temporary
  LibreOffice-to-PDF conversion, versioned render manifests, independently
  checked source/intermediate/image hashes, deterministic idempotency, audit
  events, and schema-26 persistence.
- Allow findings to attach visual evidence through the existing typed
  relations. Require `sandwalk.finding-review.v2` to enumerate every inspected
  visual, include image paths in review packets and writer packs, and preserve
  backing rich-document originals during raw-payload garbage collection.

## 0.3.0 — 2026-08-14

### Web search

- Make the bundled SearXNG connector the default web search path, with a pinned
  per-user Docker service, loopback-only networking, explicit lifecycle
  commands, desired-versus-active configuration reporting, and an idle
  watchdog that does not serialize parallel searches.
- Add the curated `research-v1` engine profile, external-endpoint mode, bounded
  sanitized search provenance, and schema-25 migration. Keep `ddgr` available
  as an explicit compatibility adapter without silent fallback.

### Local sources

- Refresh the explicit Xberg adapter for the renamed v1 CLI, disable ambient
  result caching, use the current hierarchy/table configuration, retain a
  versioned quality report, synthesize a recorded filename root when needed,
  and reject structured tables flattened out of Markdown.
- Re-evaluate Xberg v1.0.14 against Docling 2.110.0 on a controlled complex PDF.
  Keep Docling as the default: Xberg's layout/reading-order path recovered some
  headings but regressed global section order and table fidelity on the fixture;
  retain the fixture source for reproducible future comparisons.

### Development

- Add development-only tooling that re-runs the controlled Docling/Xberg
  normalizer comparison and retains deterministic raw and summarized outputs
  for evaluating future releases without expanding the runtime package.

## 0.2.0 — 2026-07-20

### Local sources

- Add bundled `texiq` search and fetch adapters for exact GNU Info node
  snapshots, including active Emacs Info manuals and automatic
  `info://texiq/` fetch dispatch.
- Add reusable, fully local semantic indexes for normalized documents and GNU
  Info nodes through the optional QMD runtime. Sandwalk records the exact
  embedding model and implementation version, performs structured vector-only
  search without query expansion or reranking, and resolves each hit back to a
  verified immutable source artifact before it can become evidence.

## 0.1.0 — 2026-07-12

Initial public release of Sandwalk's deterministic research harness.

### Research workflow

- Durable SQLite workspaces with migrations, audit logging, recovery packets,
  append-only plans, exclusive claims, checkpoints, reviewed findings, and
  citation-safe finalization.
- Packet-driven continuation with bounded agent context, integrity checks,
  durable source rejection, and finding repair.
- Local workspace discovery and explicit recovery without relying on chat
  history or an implicit latest workspace.

### Sources

- Versioned search and fetch protocols for web and local sources.
- Immutable structured snapshots for Markdown, plain text, PDFs, rich local
  documents, arXiv articles, and YouTube captions.
- Docling-backed OCR and hierarchy recovery, exact-version arXiv PDFs, and
  timestamped YouTube transcript evidence.
- A bounded Playwright fallback for JavaScript application shells and bot
  challenges, with login, paywall, challenge, and HTTP-error rejection.

### Output

- Stable citation rendering and reviewed report assembly.
- PDF export with Cyrillic-capable font selection, internal citation links,
  wide-table scaling, and automatic landscape pages where needed.
