# Sandwalk Retrieval Adapters

Read the relevant section before searching or fetching non-web sources,
building a local semantic index, or capturing rich-document page visuals.

## Web search and fetch adapters

The default web search adapter is `sandwalk-search-searxng` (with client-side
pacing via `SANDWALK_SEARXNG_MIN_INTERVAL_MS`, default `1000`, `0` disables).
Optional API-backed web search adapters can be selected with `--adapter` or
`SANDWALK_SEARCH_ADAPTER`: `sandwalk-search-exa` (`EXA_API_KEY`),
`sandwalk-search-brave` (`BRAVE_API_KEY`; `SANDWALK_BRAVE_MODE` `web` or
`llm-context`), `sandwalk-search-tavily` (`TAVILY_API_KEY`),
`sandwalk-search-serper` (`SERPER_API_KEY`), `sandwalk-search-firecrawl`
(`FIRECRAWL_API_KEY`, optional on a custom self-hosted
`SANDWALK_FIRECRAWL_ENDPOINT`), and `sandwalk-search-kagi` (`KAGI_API_KEY`).

The default web fetch dispatcher (`sandwalk-fetch-web`) paces same-host
requests (`SANDWALK_HOST_MIN_INTERVAL_MS`, default `500`), enforces HTTP `429`
host cooldowns (`SANDWALK_HOST_COOLDOWN_MAX_SECONDS`, default `120`), tries
the native OCaml `sandwalk-fetch-domain-api` fast path first for GitHub text
blobs/READMEs/issues/PRs (optional `GITHUB_TOKEN`), Wikipedia REST articles,
Hacker News items, and Stack Exchange questions/answers (disable with
`SANDWALK_DOMAIN_API=0`, transparent fallback on unmatched URLs or API errors),
and does
not escalate HTTP `429`, `404`, or `410` to `ixprobe`. After a successful
`html-application-shell` or `javascript-required` fallback to `ixprobe`, it
caches a short host JS-shell hint (`SANDWALK_HOST_JS_HINT_TTL_SECONDS`, default
`600`) so non-PDF follow-ups to the same host skip `curl`; `.pdf` URLs always
remain on `curl-pandoc` + Docling. Explicit API-backed web fetch adapters
retrieve normalized `mq`-validated Markdown: `--adapter sandwalk-fetch-exa`
(`EXA_API_KEY`, optional `SANDWALK_EXA_LIVECRAWL`, default `fallback`),
`--adapter sandwalk-fetch-firecrawl` (`FIRECRAWL_API_KEY`, optional on custom
`SANDWALK_FIRECRAWL_ENDPOINT`), `--adapter sandwalk-fetch-jina` (works
anonymously or with optional `JINA_API_KEY`), and
`--adapter sandwalk-fetch-tavily` (`TAVILY_API_KEY`, optional
`SANDWALK_TAVILY_EXTRACT_DEPTH`: `basic` default or `advanced`).
`--adapter sandwalk-fetch-scrim` remains available for browserless environments.

## GNU Info manuals

For installed GNU Info or active Emacs Info manuals, run `sandwalk search` with
`--adapter sandwalk-search-texiq`. Use `--source-root <info-directory>` only
when an explicit Info directory is required; the adapter otherwise searches the
active Emacs `Info-directory-list` followed by the ordinary Info path. Returned
`info://texiq/` hits select the matching fetch adapter automatically and become
exact-node `text/plain` snapshots. Read the returned `document_path` with the
same bounded `rg -n` workflow as any other plain-text snapshot; do not invoke
`texiq` directly while `deep-research` is active.

## Local documents, PDFs, and arXiv

For user-authorized local documents, run `sandwalk search` with exactly one
`--source-root <directory>`. The root must already be readable inside the
agent's filesystem sandbox. Sandwalk records it with every hit, defaults to
the `ugrep+` connector, and later selects the local-file fetch dispatcher for
`file://` hits. Ordinary text and source files return `text/plain`; rich
documents are delegated to the structured Docling connector. Remote PDF hits
use the same structured normalization. For arXiv hits, Sandwalk prefers the
article HTML for `document.md` and retains the matching versioned `source.pdf`
for the user; an unusable HTML representation falls back to Docling
automatically. Inspect the returned primary document according to its declared
media type; never treat the search snippet as document content.

## Visual page capture

When the source meaning depends on a diagram, page layout, handwriting, or
another visual feature that normalized text does not preserve, use
`sandwalk visual create` on the retained rich-document snapshot page. It accepts
only a supported paginated artifact named by the immutable snapshot manifest,
renders one full page with a bounded fixed profile, and never invokes a model.
PDF is direct; Office, OpenDocument, RTF, EPUB/FB2, Visio, and Publisher inputs
use a temporary LibreOffice-to-PDF conversion before Poppler. Treat the returned
PNG—not page numbering from another native viewer—as authoritative visual
evidence, because font availability and renderer differences can affect
non-PDF pagination. Inspect the PNG with vision before attaching it. The
required description is your short observation for navigation; it is not a
quotation and cannot substitute for inspecting the image. Prefer exact excerpts
for ordinary textual claims. Visual capture is a permitted bounded detour from
a current excerpt/finding packet: create and attach the visual with the current
claim, do not apply the now-stale packet, then run `sandwalk continue` to derive
a fresh packet from durable state.

## Xberg local fetch alternative

The explicit `sandwalk-fetch-xberg` alternative targets the Xberg v1 CLI and
is intended for simple local documents where its lower operational cost is
useful. Its bundled profile disables result caching, layout-to-Markdown,
layout-dependent reading-order rewriting, VLM, and remote enrichment. It
retains Xberg's structured JSON plus quality metrics and rejects structured
tables that disappear from Markdown. Keep Docling as the default for complex
PDF or rich-document hierarchy unless a broader reviewed corpus establishes a
new default.

## Semantic discovery index (QMD)

For repeated or semantic retrieval over local documents or Info manuals, first
build the discovery cache outside the research workflow with exactly one of:

```console
sandwalk index build --source-root <authorized-directory> \
  --index-directory <index-directory>
sandwalk index build --info-manual <manual-or-path> [--emacs] \
  --index-directory <index-directory>
```

Then use `sandwalk search ... --source-index <index-directory>`. This runs one
typed QMD `vec:` query with `--no-rerank`, so neither query expansion nor a
reranking model is loaded. QMD projections and snippets are never evidence;
`sandwalk fetch` verifies the selected entry and unchanged original input, then
publishes the exact normalized document under its original `file://` or
`info://texiq/` provenance. Rebuild the index when fetch reports that it is
stale. Use `qmd doctor` to verify automatically selected acceleration. Set
`QMD_FORCE_CPU=1` only when Metal/CUDA/Vulkan is unavailable or prohibited by
the agent sandbox; expect slower queries. Do not invoke QMD search or retrieval
directly while `deep-research` is active.

## YouTube transcripts

For YouTube hits, the default constructor uses source chapters when they exist.
If it returns `text/plain`, the video had no usable source chapter structure:
search the timestamped transcript with `rg -n` and read bounded ranges. Never
invent headings, summarize unread transcript regions, or fetch the video,
audio, or captions outside Sandwalk.
