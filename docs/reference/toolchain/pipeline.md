# Compilation model

A Sigma build runs frontend checking, lowers to sigIL, generates assembly,
assembles, and links. Each stage has a flag, and each stage can be stopped.

## Stages

| Stage | Input | Output | Stop with |
|---|---|---|---|
| Lex and parse | `.sig` source | AST | `--parse` |
| Check | AST | typed AST | `-S` |
| Lower | typed AST | sigIL | `-S` (writes sigIL) |
| Assemble | sigIL | object | `-c` |
| Link | objects | executable | none (links with sigld) |

## Rules

- `sigc FILE.sig -o OUT` runs every stage.
- `-S` stops after lowering and writes sigIL. `-c` writes an object file.
- `--parse` stops after parsing. `--tokens` prints the token stream.
- `--fragment` accepts a file that is not a complete program, for checking a
  snippet. It is what the book and reference gates use.
- `-t TARGET` selects the target: `x86_64`, `aarch64`, `riscv64`, `arm32`,
  or a full triple such as `aarch64-linux-gnu`.
- `-O0`, `-O1`, `-O2` select the optimization level. The default is the
  project's `[build] optimize`, or `-O1`.
- `-C NAME` sets a checking option, for example `-C unsafe-pointers` or
  `-C bounds-check=off`. The option is visible in the command line or in
  the `[checks]` table of [`SIGMA.toml`](build.md#settings), never implicit.
- `-g` emits debug information. `-Z` sets a compiler debugging option.
- `-v` reports module cache hits and misses. For `sigc build` and `sigc test`
  it adds a closing summary.
- `sigc` links with `sigld`, the repository's linker, unless `SIGLD=none` is
  set for a bootstrap step.
- A module interface (`.sigi`) is written for separate compilation. An
  importer reads it; it never re-checks the module's body.

## Driver commands

| Command | Effect |
|---|---|
| `sigc run SCRIPT` | Run a SigScript with the compiler's capabilities |
| `sigc test DIR` | Build and run tests, with `// expect-*` comments |
| `sigc fmt` | Format source |
| `sigc nit` | Lint source |
| `sigc explain WHAT` | Explain a diagnostic, lint, concept, or declaration |
| `sigc doc` | Build documentation from declarations |
| `sigc build`, `sigc --build` | Run the project's build |

> **Lowering.** The frontend is written in Sigma and organized by feature.
> sigIL is the only interface between the frontend and the backends. The
> backends emit assembly for amd64, arm64, rv64, and arm32; sigld links the
> objects. No stage runs a C compiler for Sigma source.

## Flags by stage

| Flag | Applies to | Effect |
|---|---|---|
| `--tokens` | lexer | print the token stream |
| `--parse` | parser | print the AST and stop |
| `--ast` | parser | print the parsed syntax tree and stop |
| `-S` | lowering | write sigIL |
| `-c` | assembler | write an object file |
| `-o PATH` | link | name the output |
| `--fragment` | checker | accept a snippet, not a whole program |
| `-t TARGET` | all | select the target |
| `-O0 -O1 -O2` | lowering | optimization level |
| `-g` | codegen | debug information |
| `-C OPT` | all | a checking option |
| `-Z OPT` | all | a compiler debugging option |
| `-Z zork-prose` | reports | [explanations as a paragraph](diagnostics.md) |
| `-v` | driver | module cache hits and misses, or a closing summary |
| `--freestanding` | codegen | no hosted runtime assumptions |
| `--runtime none` | link | omit the Sigma runtime |

The checking options are `-C bounds-check=on|off`, `-C unsafe-pointers`,
`-C unsafe-union-cast`, `-Z contract-off`, `-Z deny-unchecked`, and
`-Z report-checks`. Each changes what the compiler inserts or accepts; none
changes the language. No option removes integer overflow checks.

## Artifacts

| Artifact | Extension | Producer | Consumer |
|---|---|---|---|
| syntax tree | none | parser | checker |
| sigIL | `.sigil` | lowering | assembler |
| module interface | `.sigi` | checker | importers |
| object | `.o` | assembler | linker |
| executable | none | linker | the OS |
| ROM image | `.gba` | linker | the GBA |

A `.sigi` interface holds the exported declarations, their types, and the
compile-time constants. It does not hold function bodies. An importer checks
against it and links the module's object; it never re-checks the body.

## Incremental builds

- The build cache lives in `.sigma-cache/` beside `SIGMA.toml`.
- A module recompiles when its source, an interface it reads, or the
  compiler changes.
- A build runner (the compiled `build.sig`) recompiles when `build.sig`, a
  module it imports, or `std::build` changes.
- `sigc build --force` ignores the cache. `sigc build --plan` prints the
  graph without running it.
- The compiler never reorders a stage silently: `-S` writes sigIL and stops,
  even when the target could be linked.
