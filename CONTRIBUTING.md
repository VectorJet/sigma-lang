# Contributing to Sigma

Thanks for taking an interest in Sigma. This guide describes the current
development workflow. The repository is actively evolving, so please read the
relevant architecture notes before changing compiler or standard-library
interfaces.

## Set up

The host build requires a C compiler, GNU binutils, NASM and Make (Python 3
only for the bootstrap compiler's own suite and gba-pack). Install them, the
cross toolchains and QEMU for your distribution, then bootstrap:

~~~sh
make install-deps debian    # or alpine, arch, fedora, ubuntu, void, gentoo
make
~~~

Install the versioned local Git hooks:

~~~sh
build/sigc run tools/compiler-tools/install-hooks.sigs
~~~

The Makefile only bootstraps; tests and other tasks are SigScripts in
**tools/tasks** (`build/sigc run tools/tasks/<task>.sigs`).

## Where changes belong

The current compiler is organized by feature. A language feature generally
owns its token definitions, AST accessors, parser, semantic checks, lowering,
and focused test cases under **sigma/compiler/features/<feature>/**. Shared
lexing, parsing, type, diagnostic and sigIL mechanisms belong under
**sigma/compiler/infrastructure/** or **sigma/compiler/core/**.

Before moving a compiler boundary, read
[sigma/compiler/ARCHITECTURE.md](sigma/compiler/ARCHITECTURE.md) and the
feature's existing layout. Keep **sigma/compiler/MODULES** and the frozen
minimum-host snapshot in mind: new syntax must be understood by the bootstrap
stage before the current frontend can use it.

Standard-library changes belong under **sigma/lib/std/**. Read
[sigma/lib/std/ARCHITECTURE.md](sigma/lib/std/ARCHITECTURE.md), preserve the
layering rules, and add integration coverage for behavior that crosses module
or platform boundaries.

The sigIL backend and C frontend are separate upstream-derived components;
preserve their local license and attribution files when editing them.

When consulting external implementations, distinguish design or API
inspiration from code that is copied, translated, or ported. Record relevant
design references in the module documentation. Any copied or ported code must
be reviewed for its original license, with required notices retained and the
affected files identified in **THIRD_PARTY_NOTICES.md**.

## Validation

Run the narrowest relevant test while iterating, then run the full gate before
opening a pull request:

~~~sh
build/sigc run tools/tasks/fe-core.sigs      # or any task in tools/tasks
build/sigc run tools/tasks/sigil/opt.sigs    # one sigil gate
make test                                    # everything
make ci                                      # the CI gate
~~~

Sigma code outside the compiler is kept in the canonical layout and lint
free: run **tools/tasks/fmt.sigs** (`sigc fmt`, book 27.12) and
**tools/tasks/nit.sigs** (`sigc nit`, book 27.13) before committing;
**tools/tasks/fe-tools.sigs** (in `make ci`) fails on a file that
`sigc fmt --check` would change or on a lint at deny level.

Not every change needs every command during development, but a release-bound
change should finish with **make ci**. For changes to the language
specification, rebuild the assembled book after editing its individual source
parts:

~~~sh
tools/documentation/rebuild_sigma_book.sigs    # or: sigc run tools/documentation/rebuild_sigma_book.sigs
~~~

Do not edit **docs/book/sigma-book.md** as the source of truth; it is assembled
from **docs/book/parts/**.

## Pull requests

Please include:

- A concise description of the behavior or design change and its motivation.
- Tests that demonstrate the new behavior and protect relevant edge cases.
- Updates to the book and architecture notes when semantics, interfaces, or
  supported targets change.
- Any compatibility impact, migration note, or known limitation.

Keep generated binaries, build output and cache files out of commits. The
pre-commit hook checks whitespace and rejects accidental binary artifacts;
intentional binary fixtures require an explicit **ALLOW_BINARY=1** staging
workflow as documented in the hook.

There is no CLA or separate copyright-assignment requirement. Contributions
remain the copyright of their respective authors; by submitting a contribution
for inclusion, you agree that the project may distribute that contribution
under the repository's MIT License. Preserve any third-party notices and
licenses that apply to code you contribute.
