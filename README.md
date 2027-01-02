# Sandwalk

Sandwalk is a deterministic research harness for AI agents. It coordinates
research workflows, records source provenance, validates evidence references,
and renders citations without invoking an LLM.

The initial end-to-end workflow includes workspace recovery, append-only plans,
durable exclusive claims, SearXNG web search, local-document and GNU Info
search, immutable structured Markdown or plain-text snapshots, exact excerpts,
immutable rich-document page visual evidence, reviewed findings, packet-driven
continuation, and citation-safe finalization.
Local discovery uses `ugrep+`; the bundled local-file connector preserves ordinary source text
as `text/plain` and delegates rich documents to Docling. The Docling connector
retains Markdown headings and subheadings for `mq`, the original file, and
Docling's structured JSON and quality report.
Xberg v1 is also available as an explicit fast adapter for simple local
documents. Its bounded profile retains Xberg's structured JSON and quality
report, disables result caching and remote/LLM features, and rejects structured
headings or tables that disappear from Markdown. Docling remains the default
for complex PDFs and rich formats.
Remote PDFs use the same normalization path. arXiv snapshots prefer the
structured HTML article for agents while always retaining the matching
versioned PDF for readers, with PDF-to-Docling fallback when HTML fails its
quality gate. The default web dispatcher paces same-host requests, enforces HTTP `429` host
cooldowns without escalating `429`/`404`/`410` to a browser, tries the native
OCaml domain-API adapter (`sandwalk-fetch-domain-api`) first for GitHub
text blobs/READMEs/issues/PRs (optional `GITHUB_TOKEN`), Wikipedia REST
articles, Hacker News items, and Stack Exchange questions/answers (with
transparent fallback to HTML/browser fetching and `SANDWALK_DOMAIN_API=0`
opt-out), and falls back
directly to [`ixprobe`](https://github.com/s-kostyaev/ixprobe) (native OCaml
CDP over system Chrome/Chromium/Brave) for JavaScript application shells, bot
challenges, and other non-PDF transport failures (recording a short host
JS-shell hint for non-PDF follow-ups); browser challenge, login, paywall, and
HTTP-error pages are rejected. Passing `--browser-session <slug>` or `--headed`
routes directly to `ixprobe` for persistent logins (via `ixprobe handoff`) or
bot-sensitive pages. Lightweight `scrim` rendering remains available as an
explicit `--adapter sandwalk-fetch-scrim` option for browserless environments,
and `sandwalk-fetch-exa`, `sandwalk-fetch-firecrawl`, `sandwalk-fetch-jina`,
and `sandwalk-fetch-tavily` provide explicit remote API fetch options.
YouTube snapshots use real source chapters when present and
otherwise retain a flat timestamped `transcript.txt`; the latter is never
disguised as Markdown. The YouTube adapter requires `yt-dlp` and downloads
captions rather than video or audio. Packet decisions can durably
reject irrelevant or blocked source candidates, and reviewed findings can be
explicitly reopened before drafting. See [`DESIGN.md`](DESIGN.md) for the
canonical architecture and invariants.

The portable agent skills are installed under
`share/sandwalk/skills/deep-research` and `share/sandwalk/skills/swq`.

## Stateless CLI (`swq`)

For quick searches and single-page fetches without creating a research
workspace, use the bundled `swq` executable. It shares the same adapter
protocols, defaults, and URL routing as `sandwalk`:

```console
swq search "typed agents" --limit 5
SANDWALK_SEARCH_ADAPTER=sandwalk-search-exa swq search "typed agents" --limit 5
swq fetch "https://example.org/article"
```

`swq search` defaults to `SANDWALK_SEARCH_ADAPTER` or `sandwalk-search-searxng`
(the same default as `sandwalk`), and supports `sandwalk-search-exa` (with
`EXA_API_KEY` and optional `SANDWALK_EXA_TYPE`, default `auto`),
`sandwalk-search-brave` (with `BRAVE_API_KEY` and optional `SANDWALK_BRAVE_MODE`:
`web` or `llm-context`), `sandwalk-search-tavily`, `sandwalk-search-serper`,
`sandwalk-search-firecrawl`, `sandwalk-search-kagi`,
`sandwalk-search-ddgr`, `sandwalk-search-texiq`, `--source-root` (`ugrep+`),
and `--source-index` (`qmd`). `swq fetch` validates the fetched manifest and
SHA-256, caches default (non-`--out-dir`) fetches with a 30-minute TTL
(`--cache-ttl <seconds>` / `SWQ_CACHE_TTL`, or `--no-cache`), and returns
`document_path`, `document_media_type`, and `cached` instead of dumping the
document body to stdout.

## Normalizer choice

Docling remains the default for PDFs and rich formats. Xberg v1.0.14 was
re-evaluated against Docling 2.110.0 on the reproducible three-page
[`complex-structure.tex`](test/fixtures/complex-structure.tex) fixture, which
contains a PDF outline, four heading levels, repeated headers and footers, a
three-column table, and an explicit two-column reading order.

| Recovery signal | Docling profile | Xberg fast profile | Xberg layout profile |
|---|---|---|---|
| Title and numbered outline | Retained; all four top-level sections | Title omitted; two nested headings flattened | Title omitted; headings recovered but globally reordered |
| Three-column table | Retained as Markdown grid | Flattened into prose | Malformed sparse grid |
| Left-before-right columns | Retained | Retained | Right column moved before earlier content |
| Repeated furniture and ToC noise | Filtered from body | Leaked into body | Leaked into body |
| Paragraph-level heading | Flattened into prose | Retained | Retained |

This focused fixture is not a universal quality or speed benchmark. It does
show that Xberg's new layout path is not yet a safer default for Sandwalk's
hierarchy-sensitive agent snapshots. The bundled Xberg adapter therefore keeps
the fast non-layout profile and rejects structured tables that disappear from
Markdown.

## Installation

### Homebrew (macOS & Linux, no OCaml required)

```console
brew install s-kostyaev/tap/sandwalk
```

### Prebuilt binaries (GitHub Releases, no OCaml required)

Download the archive for your platform (`darwin-arm64` or `linux-x86_64`) from
[GitHub Releases](https://github.com/s-kostyaev/sandwalk/releases/latest). The
archive bundles `sandwalk`, `swq`, all `sandwalk-*` adapter scripts, and the
portable agent skills under `share/sandwalk/skills/`:

```console
tar -xzf sandwalk-v0.11.1-darwin-arm64.tar.gz
cp sandwalk-v0.11.1-darwin-arm64/bin/* /usr/local/bin/
```

### Build from source (opam)

The latest release can also be installed from its Git tag with opam:

```console
opam pin add sandwalk https://github.com/s-kostyaev/sandwalk.git#v0.11.1
```

Install only the runtime tools needed by the source and export adapters you
use. The default web JS fallback uses
[`ixprobe`](https://github.com/s-kostyaev/ixprobe) (native OCaml CDP over
system Chrome/Chromium/Brave); lightweight `scrim` rendering remains available
as an optional explicit adapter (`--adapter sandwalk-fetch-scrim`):

```console
opam pin add ixprobe https://github.com/s-kostyaev/ixprobe.git#v0.1.0
```

## Runtime Tools

Sandwalk itself is built from the OCaml dependencies in `dune-project`, while
the bundled adapters expect a few command-line tools on `PATH` when their source
type is used:

- [`mq`](https://github.com/muqsitnawaz/mq) for querying structured Markdown
  snapshots before they are published and when agents inspect `text/markdown`
  documents.
- `rg` for local plain-text snapshots and flat transcripts.
- `ugrep+` for local source-root discovery.
- Docker for the default managed SearXNG web-search service. Sandwalk uses one
  per-user service on a loopback-only random port and can also use an explicitly
  configured external SearXNG endpoint.
- Python 3.10 or newer for the SearXNG service lifecycle helper and watchdog.
- `ddgr` for the explicit fallback web-search adapter. Sandwalk does not fall
  back to ddgr automatically when SearXNG fails.
- Optional API-backed web-search adapters (`sandwalk-search-exa`,
  `sandwalk-search-brave`, `sandwalk-search-tavily`, `sandwalk-search-serper`,
  `sandwalk-search-firecrawl`, and `sandwalk-search-kagi`), requiring
  `EXA_API_KEY`, `BRAVE_API_KEY`, `TAVILY_API_KEY`, `SERPER_API_KEY`,
  `FIRECRAWL_API_KEY` (optional for a custom self-hosted
  `SANDWALK_FIRECRAWL_ENDPOINT`), or `KAGI_API_KEY` respectively. Select one
  per call with `--adapter` or make it the default web-search adapter for
  `sandwalk search` and `sandwalk apply` by setting `SANDWALK_SEARCH_ADAPTER`.
  Optional API-backed web fetching is also available via
  `--adapter sandwalk-fetch-exa` (`EXA_API_KEY`, optional
  `SANDWALK_EXA_LIVECRAWL`, default `fallback`),
  `--adapter sandwalk-fetch-firecrawl` (`FIRECRAWL_API_KEY`, optional on custom
  `SANDWALK_FIRECRAWL_ENDPOINT`), `--adapter sandwalk-fetch-jina` (works
  anonymously or with optional `JINA_API_KEY`), and
  `--adapter sandwalk-fetch-tavily` (`TAVILY_API_KEY`, optional
  `SANDWALK_TAVILY_EXTRACT_DEPTH`: `basic` or `advanced`).
- [`texiq`](https://github.com/s-kostyaev/texiq) for local GNU Info and active
  Emacs Info manuals. Search with `--adapter sandwalk-search-texiq`; matching
  `info://texiq/` hits select `sandwalk-fetch-texiq` automatically.
- [`qmd`](https://github.com/tobi/qmd) for an optional, fully local semantic
  discovery index. Build normalized document or node-per-document Info corpora
  with `sandwalk index build`, then search them with `--source-index`; Sandwalk
  issues one structured `vec:` query with `--no-rerank`, avoiding QMD's query
  expansion and reranking models, and verifies exact retained source artifacts
  again during fetch. Install the tested CLI with
  `npm install -g @tobilu/qmd@2.5.3`; it requires Node.js 22 or newer. The
  default multilingual Qwen3 embedding model is downloaded to QMD's local
  model cache on first use and occupies approximately 610 MiB. QMD selects
  Metal/CUDA/Vulkan automatically; use `qmd doctor` to verify acceleration.
  Set `QMD_FORCE_CPU=1` only when acceleration is genuinely unavailable or
  prohibited by the execution sandbox; CPU queries can be substantially
  slower.
- `pandoc` and `curl` for web page/PDF retrieval and PDF export paths. PDF
  export additionally requires `xelatex` and fontconfig's `fc-match`; the
  exporter selects installed fonts with Russian Cyrillic support.
- Poppler's `pdfinfo` and `pdftocairo` for optional page visual evidence.
  Sandwalk renders one full page at a fixed 144 DPI profile, bounds dimensions
  and output size, and never invokes a vision model itself. Non-PDF rich
  documents additionally require `soffice` or `libreoffice` on `PATH` (the
  standard macOS `/Applications/LibreOffice.app` installation is also detected);
  the bundled adapter performs an isolated headless conversion in a temporary
  profile before using Poppler. `shasum` revalidates the retained original
  before drafting.
- [`ixprobe`](https://github.com/s-kostyaev/ixprobe) for the default native
  OCaml CDP browser fallback over system Chrome/Chromium/Brave (used
  automatically by `sandwalk-fetch-web` and `swq fetch`, or directly when
  `--browser-session` / `--headed` is passed; inside a sandbox such as `srt`,
  start `ixprobe serve` once on the host).
- [`scrim`](https://github.com/strelov1/scrim) for the optional lightweight
  browserless JS adapter (`brew install strelov1/scrim/scrim` on macOS arm64,
  or Nix / Cargo source build on Linux), selectable explicitly via
  `--adapter sandwalk-fetch-scrim`.
- `yt-dlp` for YouTube caption snapshots.
- [`xberg`](https://github.com/xberg-io/xberg) for the optional explicit fast
  local-document adapter. Sandwalk's current profile is tested with Xberg
  v1.0.14; install the CLI with `brew install xberg-io/tap/xberg`.

Docling-based local and PDF normalization also uses its pinned profile through
`uv`.

## Web search service

SearXNG is Sandwalk's default web-search adapter. The first managed search
starts the per-user Docker service and pulls its missing pinned image; the
service is shared across workspaces. Managed mode uses only the local Docker
context, binds on loopback, and records the image digest and sanitized endpoint
metadata in search provenance. An external SearXNG endpoint can be selected
explicitly instead.

Service lifecycle is explicit and user-facing:

```console
sandwalk search-service start
sandwalk search-service stop
sandwalk search-service status
sandwalk search-service remove
sandwalk search-service update
```

On Linux the user configuration is `~/.config/sandwalk/searxng.json`; on
macOS it is `~/Library/Application Support/sandwalk/searxng.json`. Override
that path with `SANDWALK_SEARXNG_CONFIG`. A minimal customized configuration
is:

```json
{
  "schema": "sandwalk.searxng-config.v1",
  "mode": "managed",
  "idle_timeout_seconds": 900,
  "search": { "language": "all", "safe_search": 0 },
  "engines": {
    "profile": "research-v1",
    "enable": ["arxiv"],
    "disable": [],
    "keep_only": null
  }
}
```

For an existing service outside Sandwalk, use HTTPS unless it is on loopback:

```console
sandwalk search-service start \
  --mode external --endpoint https://search.example.org
```

External authentication is intentionally not supported in the first version.
The main environment overrides are `SANDWALK_SEARXNG_MODE`,
`SANDWALK_SEARXNG_URL`, `SANDWALK_SEARXNG_IDLE_TIMEOUT`,
`SANDWALK_SEARXNG_HOST_PORT`, `SANDWALK_SEARXNG_LANGUAGE`,
`SANDWALK_SEARXNG_SAFE_SEARCH`, and `SANDWALK_SEARXNG_MIN_INTERVAL_MS`
(client-side search pacing in ms, default `1000`, `0` disables); see
`sandwalk search-service start -help` for the matching flags and advanced
settings. `stop` and `remove` normally wait for active searches; their `--force`
flag may interrupt them.

The default `research-v1` profile supports user engine `enable`/`disable`,
`keep_only`, and advanced YAML configuration. Configuration precedence is
defaults, user config, environment, then command-line flags. Changes create
desired-vs-active drift; an existing service continues using its active
profile until `search-service update` is requested. Idle shutdown uses one
detached watchdog with a 900-second default timeout; setting it to `0`
disables the watchdog. Parallel searches share an activity guard while
lifecycle operations take ownership locks.

## Visual evidence

When text extraction loses a diagram, page layout, handwritten annotation, or
other materially visual content, a claimed worker can render one retained
rich-document page into immutable evidence:

```console
sandwalk visual create --slug <slug> --claim <claim_id> \
  --snapshot <snapshot_id> --page <one-based-page> \
  --description-file <observation.md>
sandwalk finding attach --slug <slug> --claim <claim_id> \
  --finding <step>/<finding> --visual <visual_id> --relation supports
```

The input is resolved from the original or PDF artifact named by the snapshot
manifest; arbitrary filesystem paths are rejected. PDF is rendered directly.
RTF, Word, PowerPoint, Excel, OpenDocument, EPUB, FB2, Visio, and Publisher
inputs are converted to a temporary PDF by LibreOffice and then rendered by
Poppler. Formats without stable page semantics, such as MSG, are rejected.
Only `page.png` and its render manifest are published under
`artifacts/visuals/<visual_id>/`; the temporary PDF and private LibreOffice
profile are removed after Sandwalk independently checks the intermediate PDF's
path, type, signature, size, and SHA-256. The manifest binds the original hash
and format, transient PDF hash, complete render profile, implementation
versions, and image hash.
The description is a bounded agent observation and is explicitly not treated
as source text.

For non-PDF inputs, the image is evidence of LibreOffice's rendering of the
retained original. Missing fonts or differences from Microsoft Office or other
native applications can change pagination and appearance, so page numbers and
layout should be reviewed against the generated PNG rather than assumed from a
different viewer.

Findings with visual evidence use `sandwalk.finding-review.v2`. Review packets
include every `image_path`; a vision-capable reviewer must inspect each image
and copy the exact visual references into `reviewed_visuals`. This prevents a
text-only review from silently approving an unseen image. Writer packs preserve
the image path, source URL, snapshot, page number, and the non-source
description for downstream vision-capable models. A finding revision can bind
up to 256 distinct visual references; additional relations to the same visual
do not consume another slot.

## Development

Sandwalk uses OCaml, Dune, and the Jane Street library ecosystem.

```console
opam install . --deps-only --with-test
dune build @install
dune runtest
dune exec sandwalk -- about
```

Normalizer releases can be re-evaluated with the development-only
[normalizer comparison tool](dev/normalizer-comparison/README.md).
It rebuilds the controlled fixture, retains raw output from the production
Docling and Xberg profiles plus the experimental Xberg layout profile, and
generates deterministic JSON and Markdown comparisons under `_build/`. It has
no Dune install stanza and is not included in the runtime package.
