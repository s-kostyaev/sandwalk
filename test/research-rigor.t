Verify per-step minimum source enforcement, unrepresented-source continuation
guidance, labeled synthesis blocks, and review-report verification context.

  $ mkdir -p bin-fakes
  $ cat > bin-fakes/two-source-search <<'EOF'
  > #!/bin/sh
  > set -eu
  > cat >/dev/null
  > cat <<'JSON'
  > {
  >   "protocol": "sandwalk.search-results.v1",
  >   "adapter": {"name": "two-source", "protocol_version": 1},
  >   "results": [
  >     {"url": "https://source-a.test/doc", "title": "Source A", "snippet": "First source."},
  >     {"url": "https://source-b.test/doc", "title": "Source B", "snippet": "Second source."}
  >   ]
  > }
  > JSON
  > EOF
  $ chmod +x bin-fakes/two-source-search

  $ sandwalk init --slug rigor-test --directory-prefix workspaces >/dev/null
  $ sandwalk plan add-step --slug rigor-test --directory-prefix workspaces \
  >   --key invalid --title "Bad min sources" --min-sources 0
  {"ok":false,"error":{"code":"INVALID_PLAN_STEP","message":"Plan step minimum sources must be at least 1."}}
  [1]

  $ sandwalk plan add-step --slug rigor-test --directory-prefix workspaces \
  >   --key compare --title "Compare independent sources" --min-sources 2
  {"ok":true,"result":{"key":"compare","title":"Compare independent sources","required":true,"position":1,"min_sources":2,"phase":"planning","plan_path":"workspaces/rigor-test/exports/research-plan.md"}}

  $ grep 'compare' workspaces/rigor-test/exports/research-plan.md
  1. `compare` (required, min 2 sources)

  $ sandwalk plan list --slug rigor-test --directory-prefix workspaces | jq -c '.result.steps'
  [{"key":"compare","title":"Compare independent sources","required":true,"position":1,"min_sources":2}]

  $ sandwalk plan validate --slug rigor-test --directory-prefix workspaces >/dev/null
  $ sandwalk plan seal --slug rigor-test --directory-prefix workspaces >/dev/null

  $ claim=$(sandwalk step claim --slug rigor-test --directory-prefix workspaces --step compare | jq -er '.result.claim')
  $ search_out=$(sandwalk search --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --query "compare" --adapter ./bin-fakes/two-source-search)
  $ hit_a=$(printf '%s' "$search_out" | jq -er '.result.hits[0].hit')
  $ hit_b=$(printf '%s' "$search_out" | jq -er '.result.hits[1].hit')

  $ snap_a=$(sandwalk fetch --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --adapter ./fakes/sandwalk-fetch-text "$hit_a" | jq -er '.result.snapshot')
  $ exc_a=$(sandwalk excerpt create --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --snapshot "$snap_a" --lines 2:2 | jq -er '.result.excerpt')
  $ printf 'Source A establishes claim A.\n' > claim-a.md
  $ sandwalk finding create --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --step compare --key finding-a --claim-file claim-a.md >/dev/null
  $ sandwalk finding attach --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --finding compare/finding-a --excerpt "$exc_a" --relation supports >/dev/null
  $ sandwalk finding seal --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --finding compare/finding-a >/dev/null
  $ cat > review-a.json <<'EOF'
  > {"protocol":"sandwalk.finding-review.v1","verdict":"supported","summary":"Supported by excerpt A.","source_quality":"Primary.","conflicts":"","qualifications":""}
  > EOF
  $ sandwalk finding review --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --finding compare/finding-a --review-file review-a.json >/dev/null

Completing the step with only one distinct source fails and `continue` routes
to an unrepresented hit rather than `complete-step`.

  $ sandwalk step complete --slug rigor-test --directory-prefix workspaces --claim "$claim"
  {"ok":false,"error":{"code":"STEP_INSUFFICIENT_SOURCES","message":"Step \"compare\" requires at least 2 distinct source(s) in reviewed claim-bearing findings, found 1."}}
  [1]

  $ sandwalk explain STEP_INSUFFICIENT_SOURCES | jq -c '.result.code'
  "STEP_INSUFFICIENT_SOURCES"

  $ sandwalk continue --slug rigor-test --directory-prefix workspaces | jq -c '.result.action'
  "fetch"
  $ jq -c '{action, url: .fixed.url}' workspaces/rigor-test/artifacts/work/current.json
  {"action":"fetch","url":"https://source-b.test/doc"}

Context-only evidence from a second source does not satisfy `--min-sources`.

  $ snap_b=$(sandwalk fetch --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --adapter ./fakes/sandwalk-fetch-text "$hit_b" | jq -er '.result.snapshot')
  $ exc_b=$(sandwalk excerpt create --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --snapshot "$snap_b" --lines 2:2 | jq -er '.result.excerpt')
  $ sandwalk finding attach --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --finding compare/finding-a --excerpt "$exc_b" --relation context >/dev/null
  $ sandwalk finding seal --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --finding compare/finding-a >/dev/null
  $ sandwalk finding review --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --finding compare/finding-a --review-file review-a.json >/dev/null
  $ sandwalk step complete --slug rigor-test --directory-prefix workspaces --claim "$claim"
  {"ok":false,"error":{"code":"STEP_INSUFFICIENT_SOURCES","message":"Step \"compare\" requires at least 2 distinct source(s) in reviewed claim-bearing findings, found 1."}}
  [1]

Claim-bearing evidence from the second source satisfies `--min-sources 2`.

  $ printf 'Source B establishes claim B.\n' > claim-b.md
  $ sandwalk finding create --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --step compare --key finding-b --claim-file claim-b.md >/dev/null
  $ sandwalk finding attach --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --finding compare/finding-b --excerpt "$exc_b" --relation supports >/dev/null
  $ sandwalk finding seal --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --finding compare/finding-b >/dev/null
  $ sandwalk finding review --slug rigor-test --directory-prefix workspaces \
  >   --claim "$claim" --finding compare/finding-b --review-file review-a.json >/dev/null

  $ sandwalk continue --slug rigor-test --directory-prefix workspaces | jq -c '.result.action'
  "complete-step"

  $ sandwalk step complete --slug rigor-test --directory-prefix workspaces --claim "$claim" | jq -c '.result'
  {"step":"compare","state":"completed","phase":"evidence-review"}

Drafting distinguishes factual blocks from labeled `[synthesis]` blocks and
exposes `writer_pack_path`, `kind`, and `citations` in `review-report`.

  $ sandwalk draft prepare --slug rigor-test --directory-prefix workspaces >/dev/null

  $ printf '# Only Synthesis\n\n[synthesis] Cannot submit without factual blocks.\n' > synth-only.md
  $ sandwalk draft submit --slug rigor-test --directory-prefix workspaces --report-file synth-only.md
  {"ok":false,"error":{"code":"REPORT_HAS_NO_CITATIONS","message":"Report must cite at least one reviewed finding."}}
  [1]

  $ printf '# Empty Synthesis\n\nFact A. [cite:compare/finding-a]\n\n[synthesis]\n' > synth-empty.md
  $ sandwalk draft submit --slug rigor-test --directory-prefix workspaces --report-file synth-empty.md
  {"ok":false,"error":{"code":"REPORT_EMPTY_SYNTHESIS","message":"Synthesis block 3 must include text after [synthesis]."}}
  [1]

  $ cat > draft.md <<'EOF'
  > # Rigor Report
  > 
  > Source A and Source B both provide evidence. [cite:compare/finding-a] [cite:compare/finding-b]
  > 
  > [synthesis] Combining both findings suggests a multi-source design for our harness.
  > 
  > > [synthesis] Blockquoted implication referencing [cite:compare/finding-a].
  > EOF
  $ submit_out=$(sandwalk draft submit --slug rigor-test --directory-prefix workspaces --report-file draft.md)
  $ printf '%s\n' "$submit_out" | jq -c '{revision: .result.revision, blocks: .result.blocks, phase: .result.phase}'
  {"revision":1,"blocks":4,"phase":"draft-review"}

  $ sandwalk continue --slug rigor-test --directory-prefix workspaces >/dev/null
  $ jq -c '{action: .action, writer_pack_path: .fixed.writer_pack_path, blocks: [.fixed.context_blocks[] | {ordinal, kind, citations}]}' \
  >   workspaces/rigor-test/artifacts/work/current.json
  {"action":"review-report","writer_pack_path":"workspaces/rigor-test/exports/writer-pack.md","blocks":[{"ordinal":1,"kind":"heading","citations":[]},{"ordinal":2,"kind":"factual","citations":["compare/finding-a","compare/finding-b"]},{"ordinal":3,"kind":"synthesis","citations":[]},{"ordinal":4,"kind":"synthesis","citations":["compare/finding-a"]}]}

Review every block and finalize: invalid verdicts report exact allowed values,
and `[synthesis]` renders deterministically as `**Synthesis:**`.

  $ jq '{protocol: "sandwalk.report-review.v1", report_revision: .fixed.report_revision, blocks: [.editable.reviews[] | . + {verdict: "ok", summary: "Looks fine."}]}' \
  >   workspaces/rigor-test/artifacts/work/current.json > bad-review.json
  $ sandwalk draft review --slug rigor-test --directory-prefix workspaces --review-file bad-review.json
  {"ok":false,"error":{"code":"INVALID_REPORT_REVIEW","message":"Report review block 1 has invalid verdict \"ok\"; allowed values are supported, partially-supported, unsupported, or contradicted."}}
  [1]

  $ sandwalk explain INVALID_REPORT_REVIEW | jq -c '.result.code'
  "INVALID_REPORT_REVIEW"

  $ jq '{protocol: "sandwalk.report-review.v1", report_revision: .fixed.report_revision, blocks: [.editable.reviews[] | . + {verdict: "supported", summary: "Verified against writer pack."}]}' \
  >   workspaces/rigor-test/artifacts/work/current.json > report-review.json
  $ sandwalk draft review --slug rigor-test --directory-prefix workspaces --review-file report-review.json | jq -c '.result'
  {"revision":1,"accepted":true,"phase":"finalizing"}

  $ sandwalk finalize --slug rigor-test --directory-prefix workspaces | jq -c '{phase: .result.phase, source_count: .result.source_count}'
  {"phase":"completed","source_count":2}

  $ cat workspaces/rigor-test/exports/report.md
  # Rigor Report
  
  Source A and Source B both provide evidence. [1][2] [2]
  
  **Synthesis:** Combining both findings suggests a multi-source design for our harness.
  
  > **Synthesis:** Blockquoted implication referencing [1][2].

  $ cat workspaces/rigor-test/exports/sources.md
  <!-- sandwalk-sources-v1 -->
  # Sources
  
  1. https://source-a.test/doc
  2. https://source-b.test/doc
