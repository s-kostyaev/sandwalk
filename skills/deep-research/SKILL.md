---
name: deep-research
description: Conduct durable, source-grounded research with Sandwalk, including planning, parallel claims, immutable web or local-document snapshots, exact excerpts, reviewed findings, citation-safe drafting, recovery, and finalization. Use for research tasks that need auditable provenance, interruption recovery, independent evidence review, or a reviewed report rather than an informal summary.
---

# Deep Research

Use Sandwalk as the durable system of record. Sandwalk never supplies reasoning
or prose: perform those tasks yourself, then submit bounded artifacts through
its commands. Use the default compact hint mode (or set
`SANDWALK_HINT_MODE=compact` explicitly).

## Required startup

Choose exactly one writable directory prefix:

- If `SANDWALK_DIRECTORY_PREFIX` is non-empty, use it and never pass a
  conflicting `--directory-prefix`.
- Otherwise choose one prefix and pass the same `--directory-prefix` to every
  workspace command.

If the user names an existing workspace, start with the continuation loop
below. Do not initialize it and do not reconstruct its state from chat.

For a new workspace, read
[references/commands.md](references/commands.md) completely before the first
Sandwalk or network command. Treat its command forms as canonical; do not guess
flags or subcommands. After `sandwalk init --slug <slug>` succeeds, never
initialize that workspace again.

## Resume existing research

First ensure the previous worker has stopped. Never run two sessions
concurrently against the same claim. Then repeat this loop:

1. Run `sandwalk continue --slug <slug>` with the established directory
   prefix.
   If it reports phase `completed`, stop and report the exported result.
2. Read the returned `artifacts/work/current.json` and every artifact it
   explicitly asks you to inspect.
   For review evidence with `kind: "visual"`, open every `image_path` with the
   available vision tool. Treat `description` only as an agent observation,
   never as source text, and put every inspected visual reference into the
   review's `reviewed_visuals` list exactly once.
3. Edit only fields inside `editable`. Never change `fixed`, `workspace`,
   `action`, identifiers, or `integrity_md5`. The integrity hash excludes
   `editable`, so it remains valid after the intended edit and must never be
   removed or recomputed. Make the requested semantic decisions from the exact
   artifacts, not from memory or search snippets.
4. Run the exact `sandwalk apply --file ...` command returned by `continue`.
5. Run the `continue` command returned by `apply` and repeat until the reported
   phase is `completed`.

The current packet and durable state override chat history, controller
checklists, old errors, and any lost command response. After compaction,
uncertainty, or a partially applied action, discard the session-local procedure
and run `continue` again. It migrates old state and derives a valid action from
the state that actually committed.

If `apply` reports `INVALID_WORK_PACKET`, run `continue` once to regenerate the
packet, then edit only `editable` and retry the exact returned `apply` command.
Do not recompute the integrity hash, use `next`, or switch to the manual command
workflow while a current packet exists.

The packet presents one deterministic valid path; other legal research actions
may exist. If inspecting its fixed artifact shows that candidate is unsuitable,
set its editable decision to `reject`, give a concise reason, and apply the
packet. Sandwalk will durably skip it and derive another action. Never create an
excerpt or finding from a bot challenge, access-denied page, irrelevant result,
or content that does not address the packet's research objective and step.

Search packets contain an editable query and initially empty
`editable.source_root` and `editable.source_index` fields. Confirm that the
query names the research subject and current step goal. For a one-off lexical
local search, put the authorized directory in `source_root`. For a previously
built Sandwalk semantic index, put its directory in `source_index`. Never set
both.

## Exclusive retrieval

While this skill is active, Sandwalk is the only permitted path for every
network, local-document, or GNU Info search and fetch, including reconnaissance. Do not load or invoke
another web-search, browsing, or fetch skill. Do not call `ddgr`, `curl`,
`wget`, `yt-dlp`, `ug`, `ugrep`, `mq`, `scrim`, Xberg, Docling, a browser, or an HTTP
client directly. These programs may run only behind a Sandwalk adapter or for
bounded inspection of already-returned Sandwalk artifact paths.

Use `sandwalk search` to discover persisted hits, `sandwalk fetch` to create
immutable snapshots, and read only the returned `document_path`. If either
command fails, diagnose and retry its adapter; never substitute another
retrieval path. The fetch result also declares `document_media_type`. Navigate
`text/markdown` through `mq` headings. For `text/plain`, locate relevant terms
with `rg -n`, then read only bounded line ranges around matches. Do not run
`mq` against plain text or read an entire long transcript into context.

Read [references/retrieval-adapters.md](references/retrieval-adapters.md) when
working with specialized source adapters:

- [Web search and fetch adapters](references/retrieval-adapters.md#web-search-and-fetch-adapters) (SearXNG pacing, Exa/Brave/Tavily/Serper/Firecrawl/Kagi, web-fetch cooldowns & JS hints, Exa/Firecrawl/Jina/Tavily fetch).
- [GNU Info manuals](references/retrieval-adapters.md#gnu-info-manuals) (`sandwalk-search-texiq`, `info://texiq/`).
- [Local documents, PDFs, and arXiv](references/retrieval-adapters.md#local-documents-pdfs-and-arxiv) (`--source-root`, `ugrep+`, Docling).
- [Visual page capture](references/retrieval-adapters.md#visual-page-capture) (`sandwalk visual create` for diagrams/layout).
- [Xberg local fetch alternative](references/retrieval-adapters.md#xberg-local-fetch-alternative) (`sandwalk-fetch-xberg`).
- [Semantic discovery index (QMD)](references/retrieval-adapters.md#semantic-discovery-index-qmd) (`sandwalk index build` / `--source-index`).
- [YouTube transcripts](references/retrieval-adapters.md#youtube-transcripts) (chapters vs bounded `rg -n` search).

## Workflow

1. Create one workspace with a short lowercase slug using the required startup
   rules above.
2. Perform bounded reconnaissance whenever the topic name is unfamiliar or
   ambiguous. Resolve its identity with Sandwalk search and a fetched primary
   document, never from memory or search snippets, before recording the
   objective or sealing the plan.
3. Record the objective, an append-only step plan, and dependency edges;
   validate and seal the plan. Set `--min-sources 2` (or `3` for broad,
   comparative, or state-of-the-art steps) on `plan add-step` and `plan extend`
   whenever a step answers an open-ended or multi-perspective question; keep the
   default `--min-sources 1` only for narrow single-document, single-spec, or
   single-manual lookups. Then enter the continuation loop.
4. Claim one eligible step. When parallel workers are available, give each
   worker a different claim. Otherwise process steps sequentially.
5. Search, select relevant hit identifiers from the JSON response, fetch those
   hits, and read only the necessary portions of the returned immutable
   primary documents. Reject off-domain, superficial, or low-quality candidates
   instead of accepting the first hit. For papers, specs, and technical case
   studies, inspect substantive methodology, evaluation numbers, limitations,
   and trade-offs—not only an opening abstract paragraph.
6. Create exact excerpts and, only when material visual content requires it,
   bounded rich-document page visuals. Write narrow findings covering every
   sub-topic named in the step title (or explicitly record unresolved gaps),
   seek corroboration and counter-evidence (`qualifies`, `contradicts`) across
   independent sources—preferring distinct domains and authors rather than
   multiple pages from the same vendor blog when independent sources exist—attach
   evidence with typed relations, seal each finding revision, and review it
   against every attached artifact.
7. Complete the claim only after its current findings pass review and satisfy
   the step's `--min-sources` coverage requirement. Repeat until all required
   steps complete.
8. Prepare the writer pack, draft a substantive report synthesizing concrete
   details, trade-offs, and limitations using only its typed citation tokens,
   submit the report, review every hashed block, and finalize. When the user
   requests a PDF, run `sandwalk export pdf --slug <slug>` after completion.

### Review and drafting

Before `finding review`, report drafting, or `draft review`, read
[references/review-and-drafting.md](references/review-and-drafting.md):

- [Independent review](references/review-and-drafting.md#independent-review):
  delegate reviews to a fresh worker without writer chat history using
  `artifacts/work/current.json`, enforce `fixed.allowed_verdicts`, and submit
  rejections through the state machine before creating a new revision.
- [Citation-safe drafting and labeled synthesis](references/review-and-drafting.md#citation-safe-drafting-and-labeled-synthesis):
  cite every `factual` block with `[cite:step-key/finding-key]`, use
  `[synthesis]` blocks for author implications instead of citation stuffing,
  and fix `REPORT_BLOCK_UNCITED` directly in `editable.report_markdown`.

On interruption, use the continuation loop. Use `sandwalk resume` only when
you need its richer crash diagnostics or bounded recovery report. Do not edit
the SQLite database, projections, snapshots, excerpts, or audit log.

## Guardrails

- Keep claims narrower than their evidence, and never stuff citations onto
  ungrounded extrapolations or project analogies (use `[synthesis]` blocks for
  clearly labeled author synthesis).
- Preserve source disagreement using `contradicts` or `qualifies`; never erase
  it to force consensus.
- Cite exact excerpts or inspected immutable visual pages, not search snippets,
  uninspected descriptions, or remembered page content.
- Never query or edit the Sandwalk SQLite database directly. Candidate
  selection and recovery must go through the current packet.
- Never fabricate or manually alter `hit_`, `snap_`, `excerpt_`, `visual_`, or
  `claim_` identifiers.
- Never rewrite citation numbering. Use
  `[cite:step-key/finding-key]`; Sandwalk renders final citations.
- If a manual command fails, execute its `next` command when present. Otherwise
  use `sandwalk explain CODE`, repair the stated invariant, and retry. If
  `apply` fails after a child mutation committed, run `continue`; do not replay
  the entire packet blindly.
- Keep at most one active claim per worker. Claims do not expire; recover the
  existing claim through `continue` after interruption, and checkpoint before
  handing work off.
- Relation `context` is supplemental. Every finding needs at least one
  `supports`, `contradicts`, or `qualifies` text or visual artifact before
  sealing.
