# Implemented and planned

This reference states what the current compiler accepts. The book also
describes planned work; those forms are not part of this reference until
the compiler takes them.

## Not implemented

| Form | Current behavior |
|---|---|
| array concatenation `a ++ b` | S006, not supported |
| array repetition `a ** n` | S006, not supported |
| saturating `+\|` `-\|` `*\|` | parses, but a value past the range still traps R010 |
| `array[T, dyn]` | `dyn` is an undefined name (C020) |
| macOS and Windows hosted targets | backend ABI work only; not supported |
| package fetching, lock files, registries | planned as Haul; not in the tree |
| inline assembly among statements | `@asm` is a whole function or op body |
| threads with shared mutable captures | rejected; a thread needs an `isolated` closure |
| 128-bit float on amd64 | `f128` is a C `long double` field only; no literal, no arithmetic, no amd64 support |
| `f16` | not a type; there is no 16-bit float |
| `@inline`, `@export`, `@align` attributes | not Sigma attributes; `export` is a declaration keyword, and an unknown `#[...]` has no effect |

## Implemented but easy to miss

- `?T` is an optional (`T | null`), and `T!E` is a result.
- Integer widths are unbounded: `u[2^1000]` is a type.
- `store[enum, W]` fixes an enum's backing width, as a C enum needs.
- `internc` compiles C source into the program, with no separate library.
- `@comptime` blocks and functions run during checking.
- A pure function called with compile-time arguments folds automatically.
- `sigc explain` reads the same rules as this reference: `sigc explain S006`
  prints the card with an example.

## What the gate checks

`tools/tasks/reference.sigs` extracts every `sigma run` block, compiles it,
runs it, and compares stdout and exit status with the `text expect=` block.
It type-checks every `sigma compile` block. A page that drifts from the
compiler fails CI. The book has separate gates: parse and semantic baselines
for its examples.

## Reading the book

The book (`docs/book/`) explains why the rules exist and records planned
work. This reference does not repeat that. When the two disagree, the
compiler and this reference are the current state; the book's Appendix D
marks what is future.
