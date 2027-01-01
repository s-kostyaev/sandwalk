# Independent Review and Citation-Safe Drafting

Read this reference before running `finding review`, drafting a report, or
running `draft review`.

## Independent review

Whenever a sealed finding needs `finding review` or a submitted draft needs
`draft review`—whether you entered review via `sandwalk continue` or manual CLI
commands—and your harness supports delegating to a fresh subagent or validation
worker, **delegate the review to an independent worker with no writer chat
history**:

- If using manual commands, run `sandwalk continue --slug <slug>` first so
  `artifacts/work/current.json` materializes the bounded fixed review context.
  Always pass `artifacts/work/current.json` to the reviewer (it provides
  `fixed.allowed_verdicts`, `block_md5`, fixed evidence paths for
  `review-finding`, and `writer_pack_path`, block `kind`, and `citations` for
  `review-report`) so the reviewer uses the exact allowed verdicts
  (`supported`, `partially-supported`, `unsupported`, `contradicted`) and never
  invents custom labels like `"ok"`.
- The reviewer must reject (`unsupported` or `contradicted`) or downgrade
  (`partially-supported`) any finding or `factual` report block whose material
  claims exceed its exact cited evidence or stuff claims onto an unrelated
  citation, and must reject any `synthesis` block that introduces unverified
  external facts.
- Apply the reviewer's exact verdicts.
  - If a finding reviewer marks a finding `unsupported` or `contradicted`,
    narrow or correct the statement with `sandwalk finding revise --slug <slug> --finding <step/key> --claim-file <path> --claim <claim_id>`
    (and/or attach stronger evidence), then seal and re-review the new revision.
  - If a report reviewer marks any block `unsupported` or `contradicted`,
    **submit those verdicts first** via `sandwalk apply` / `sandwalk draft review`
    so Sandwalk transitions back to `drafting`, then edit and submit a new
    complete report revision (`revision 2`) and re-review it—never edit a local
    draft file and approve the old revision 1.

When no worker delegation is available, run a dedicated adversarial
evidence-only pass: re-read the exact excerpt/visual files or
`exports/writer-pack.md` fresh and apply the same strict rejection criteria
before filling `editable`.

## Citation-safe drafting and labeled synthesis

Report blocks are separated by blank lines. Headings may be uncited. Every
ordinary (`factual`) prose block—including short lead-in prose before a
list—must include at least one current `[cite:step-key/finding-key]` token that
directly supports every material claim in that block.

Never commit **citation stuffing**: do not attach `[cite:...]` to claims about
the user's own project, architecture analogies, or extrapolations that the cited
source never mentions. When adding author synthesis, cross-finding trade-offs,
or project-specific implications, put them in a separate block starting with
`[synthesis]` (or `> [synthesis]`), grounded in the report's cited findings
without introducing new unverified external facts. Sandwalk allows `[synthesis]`
blocks alongside cited factual blocks, renders `[synthesis]` as `**Synthesis:**`
at finalization, and marks them `kind: "synthesis"` during `draft review`.

When Sandwalk reports `REPORT_BLOCK_UNCITED`, use the returned block preview to
edit that exact block inside `editable.report_markdown`—either cite the matching
finding for factual prose or convert clearly labeled author implications into a
`[synthesis]` block; do not repair a separate draft file and do not guess the
ordinal.
