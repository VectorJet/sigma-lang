# Frozen minimum-host snapshot of the flat production compiler

Copied verbatim from `sigma/compiler/production/` at commit 50b3355
(2026-11-04), before the feature-vertical modularization began.

- This seed-dialect compiler is stage 0 in `build.sig`: the legacy seed builds
  it, and it builds the current modular frontend. It is therefore the minimum
  host compiler, not just an archival reference.
- Bump this snapshot only when stage 1 starts using syntax or semantics that
  the current minimum host does not understand. The 2026-11-05 bump adds
  `continue` (keyword 297 / node 81) and `guard` (keyword 298 / node 82).
  The 2026-11-21 bump lexes `@unsafe` as the `unsafe` keyword (220); the bare
  word still works here, so older sources build too.
  The 2026-12-22 bump reads any names in `effect[...]` (book 17.9.4) and
  ignores them: std's system calls declare their effects.
- `tests/harness/examples.sig` (min-host, with tests/bootstrap/min-host-features.sig), run by `make test`, verifies that
  stage 0 parses, checks, lowers, and executes both statements, and preserves
  their S010/S088 diagnostics and compile-time behavior.
- Only the Sigma frontend is snapshotted. `sigma/sigil/` and
  `sigma/sigcc/` are the shared backend and are not copied.
- The source remains in the seed dialect so `bootstrap/legacy/build/sigc` can
  compile it without depending on the compiler it produces.
