# Diagnostics

The compiler reports through Zork. Every report has a code, a location, a
reason, a fix, and the book section that defines the rule. `sigc explain`
prints the whole card for a code. A library declares its own codes with
[`@zork`](zork.md).

## Code families

| Prefix | Stage | Example |
|---|---|---|
| `L` | lexer | L003 unterminated block comment |
| `P` | parser | P001 syntax error |
| `C` | name, type, and call checking | C020 undefined name |
| `S` | semantic rules | S006 type mismatch |
| `W` | warning | W015 typed dereference width |
| `R` | runtime trap | R010 arithmetic overflow |
| `D` | driver, project, and configuration | D047 bad `SIGMA.toml` |
| `N` | lint (nit) finding | N008 redundant boolean |

## Commands

    sigc explain S009
    sigc explain missing-docs
    sigc explain provenance
    sigc explain src/ring.sig::Ring::push
    sigc explain --concepts

## Rules

- A report is an error, a warning, or a note. Warnings do not stop the build
  unless `--deny-warnings` or the lint level says so.
- `R` codes are runtime traps. They terminate the process. They cannot be
  caught; recoverable failures are reported as `T!E` values.
- A diagnostic names the construct in words: "the condition of an if in the
  function 'f'". It points at the exact byte.
- A fix is a concrete edit. A note adds a fact that explains the error.
- `sigc explain CODE` is the offline card. The reference states the rule; the
  card names the code and the example.
- `sigc explain FILE::NAME` explains a declaration from its doc comment.
- A warning can be promoted to an error for a whole project in `nit.rules` or
  `SIGMA.toml`. The build's policy is visible in the project.

## Example

A trap is not an error value. This program exits through the runtime:

```sigma run title="A runtime trap"
use[std::io];

func main[] {
    expr x: i64 = 7;
    expr y: i64 = 0;
    io::print["before\n"];
    io::print[x / y, "\n"];
}
```

```text expect=9
before
```

The process stops after `before`. Zork prints R009 (division by zero) on
standard error, and the runtime's trap exit status is 9.

## Trap status

The trap is fixed by its code, so a script can tell the failures apart:

| Code | Trap | Exit status |
|---|---|---|
| R001 | index or slice out of bounds | 1 |
| R003 | wrong union variant or `any` type | 3 |
| R009 | division by zero | 9 |
| R010 | arithmetic overflow | 10 |
| R011 | contract violation | 11 |
| R013 | narrowing cast out of range | 13 |

- The exit status is stable across the hosted targets.
- A trap writes a Zork report to standard error with the code and the site.
- Output written before the trap stays on standard output. A program that
  must not leave partial output writes its result in one place.
- `main[] return[i64]` cannot catch a trap. A recoverable condition returns
  `T!E`; a trap is a bug.

> **Lowering.** Zork is a runtime library plus a compile-time protocol. The
> compiler calls it with the code and the location; the same code handles a
> trap from the backend. `sigc explain` reads the registry, not the source.
