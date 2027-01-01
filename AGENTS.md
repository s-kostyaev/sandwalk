# AGENTS.md

## Start here

- Read [DESIGN.md](DESIGN.md) before changing architecture, public commands,
  identifiers, state transitions, persistence, adapters, logging, hints, or
  skill behavior. It is the canonical design document.
- Read [skills/deep-research/SKILL.md](skills/deep-research/SKILL.md) (and
  its `references/` guides:
  [commands.md](skills/deep-research/references/commands.md),
  [retrieval-adapters.md](skills/deep-research/references/retrieval-adapters.md),
  [review-and-drafting.md](skills/deep-research/references/review-and-drafting.md))
  when changing CLI commands, work-packet fields, review gates, adapter
  defaults, or agent research workflows so the bundled skill stays synchronized.
- Read [skills/swq/SKILL.md](skills/swq/SKILL.md) when changing the stateless
  `swq` CLI, its flags, adapter routing, or JSON output envelope so the bundled
  `swq` skill stays synchronized.

## Build and test

```console
opam install . --deps-only --with-test
dune build @install
dune runtest
dune exec sandwalk -- about
```

Run `dune build @install` and `dune runtest` before handing off changes.
Run `make lint-ast` to verify AST lint rules and rule tests.

## Git workflow

Commit and push every completed stage of work. Never commit or push work
directly to `main`; create or switch to a non-main branch first. Do not leave a
completed stage as uncommitted changes.

## Source map

- `lib/core/`: pure domain types, FSM, UTF-8 helpers, and report/citation invariants.
- `lib/protocol/`: versioned JSON protocols, review decoders, and agent response envelopes.
- `lib/store/`: SQLite schema migrations (v1–v27) and atomic `BEGIN IMMEDIATE` transactions.
- `lib/runtime/`: Async adapter process runner, timeouts, locks, SHA-256 digests, and atomic filesystem writes.
- `bin/`: public CLI, work-packet synthesis/apply, and error explanations.
- `adapters/`: external search, fetch, normalizer, index, visual, and PDF export adapters.
- `skills/deep-research/`: bundled agent research skill and command reference.
- `skills/swq/`: bundled stateless `swq` discovery and fetch skill.
- `test/`: Cram end-to-end tests (`test/*.t`), fake adapters (`test/fakes/`), and fixture builder (`test/inspect_workspace.ml`).

## Engineering constraints

- Use the Jane Street ecosystem: Core, Core_unix, Async, Async_unix, and
  `ppx_jane`.
- Keep `sandwalk_core` independent of Async, SQLite, clocks, randomness, and
  the filesystem.
- Inject clocks and identifier generators.
- Represent domain failures as typed errors. Render concise, domain-classified
  messages (contract, environment/sandbox, stale-index, target, timeout,
  protocol) at the CLI boundary.
- Keep agent-facing JSON bounded and include at most one `next` command.
- Never invoke an LLM from Sandwalk.
- Keep external adapter communication on the versioned JSON protocol.
- Do not edit `sandwalk.opam`; Dune generates it from `dune-project`.
- Add cram/expect tests for public command output and property/unit tests for invariants.

## Documentation

Update [DESIGN.md](DESIGN.md) when an architectural decision changes. Avoid
duplicating its content in additional design documents.
