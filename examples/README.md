# Sigma examples

Runnable programs, from a first `hello` to a multi-module Lisp, grouped by
what they show:

| Folder | Contents |
|---|---|
| [`basics/`](basics) | First programs: output, input, loops, modules |
| [`apps/`](apps) | Complete small programs: interpreters, an editor, a TCP radio, a synthesizer |
| [`language/`](language) | Tours of language features: meta-types, metaprogramming, English declarations, wide integers |
| [`c-interop/`](c-interop) | Importing C headers and calling C libraries |
| [`term/`](term) | Terminal UIs with the `term` library |
| [`gba/`](gba) | Game Boy Advance ROMs |

Build and run any single example directly:

```sh
build/sigc examples/basics/hello.sig -o build/hello && ./build/hello
```

## basics/

| Source | What it shows |
|---|---|
| `hello.sig` | Minimal program and standard output |
| `greeting.sig` | Reading a line from standard input |
| `fahr.sig`, `celsius.sig` | K&R-style temperature tables |
| `yent.sig` | A prompt/read/echo loop |
| `cat.sig` | A small `cat` with line numbering, end markers and blank-line squeezing |
| `primes.sig` + `sieve.sig` | Modules and functions (`sieve.sig` is imported, not run) |
| `billion.sig` | A billion-iteration loop, timed in the program |

## apps/

| Source | What it shows |
|---|---|
| `siglisp.sig` + `siglisp/` | A multi-module Lisp interpreter, reader and symbolic math |
| `life.sig` | Conway's Game of Life with buffered terminal output |
| `radio.sig` | TCP server/client, name resolution and typed socket APIs |
| `brainfuck.sig` | Bounded interpreter with bracket validation, byte-wise stdin, and zero-on-EOF input |
| `calculator.sig` | Input parsing and checked integer arithmetic |
| `editor.sig` | A bounded terminal editor with save/discard handling |
| `goto.sig` | An explicit program-counter state machine |
| `hash_map.sig` | Allocator-backed string-key hashmap |
| `json_parser.sig` | Flat JSON object parser |
| `linked_list.sig` | Vector-backed nodes linked by stable indices |
| `tracker_synth.sig` | Native audio synthesis and WAV output |

Several of these are modern rewrites of the pre-bootstrap sample programs;
see [apps/LEGACY_PORTS.md](apps/LEGACY_PORTS.md).

## language/

| Source | What it shows |
|---|---|
| `metaprog.sig` | A tour of compile-time Sigma (book ch. 22): a state-machine syntax form with its own parse function, a `repeat` loop form, a listener that writes `describe_<store>` for every store, a struct of arrays built with `@make_store`, a hygienic `swap`, and a check runner made after everything is checked (`@placeholder`); exercised by `tests/harness/examples.sig` |
| `decl_english.sig` | Declarations in English (book 23.22): a store, alias and constant written as `@decl` sentences, a type named by its `@zork noun`, adjectives that become `is_*` functions, function specs checked against the code, and an English precondition; exercised by `tests/harness/examples.sig` |
| `meta_types.sig` | A tour of meta-types (book ch. 1): `num`/`word` parameters as implicit generics, `return[num]` deduction, `container + array` bounds, `match typeof[T]` dispatch, `@typeInfo[T].family` and the `typeof` ladder; exercised by `tests/harness/examples.sig` |
| `huge_widths.sig` | Integer widths with no ceiling: `u[2^1000]` folded exactly at compile time (book 1.4) |
| `meta_extension.sig` | Language extensions driven by meta-types: a `quantity Name: T` form that accepts only `num` types (QTY001 otherwise), an `on[store]` listener that derives `<store>_total` for all-numeric stores, and a `within[x, lo, hi]` form that delegates to the `num`-generic `clamp`; exercised by `tests/harness/examples.sig` |

## c-interop/

| Source | What it shows |
|---|---|
| `cstats.sig` + `cstats/` | C header import, `internc`, C functions and Sigma in one program |
| `usecmath.sig` | C header import and a call to `sqrt` from the C math library |
| `cincl.sig` | Importing a system header (`dlfcn.h`) next to Sigma stores |
| `raylib_header.sig` | Importing `raylib.h` (needs raylib installed) |

## term/

| Source | What it shows |
|---|---|
| `term_demo.sig` | Styles, the three color depths and column-aware text layout |
| `term_views.sig` | Streaming Markdown, a code view with diagnostics, unified/split diffs and tables, animated |
| `tui_demo.sig` | A task manager with `term::ui`: list, form, checkbox, progress bar, log, mouse |
| `tui_showcase.sig` | Grapheme clusters, tables, a text area, an animated image, hyperlinks |
| `tea_demo.sig` | Elm / Bubble Tea-style task app with model/update/view, command effects, keyboard, mouse, paste, resize and tick messages through `term::ui` |

## Cross-target build matrix

The repository's `build.sig` builds the hosted library and the main examples
in release mode for amd64, AArch64 and RISC-V:

```sh
build/sigc --build                 # everything
build/sigc --build life_aarch64    # one target
```

Outputs land in `build/sigma/<arch>/`.

## Game Boy Advance

The GBA programs target arm32 and use `gba`, not the hosted Linux build
matrix:

| Project | What it demonstrates |
|---|---|
| `gba/colors.sig` | Mode 3 pixels and direct video memory |
| `gba/breakout.sig` | Mode 4 graphics, DMA and simple game state |
| `gba/pong.sig` | Hardware sprites and a small game loop |
| `gba/starfall.sig` | Scrolling layers, sprites, sound and SRAM save data |
| `gba/packdemo/` | A Tiled/Aseprite/PNG/WAV asset pipeline using `gba-pack` |

Build a ROM directly:

```sh
tools/gba/build_rom.sh examples/gba/starfall.sig build/starfall.gba
```

Build the asset-pipeline demo with:

```sh
sh examples/gba/packdemo/build.sh
```

`tools/tasks/gba-build.sigs` runs the asset packer tests and links all configured GBA
examples without an emulator. `tools/tasks/gba.sigs` also runs the headless mGBA tests
when the emulator tooling is available.

## Regression coverage

`make test` includes the `cat`, `radio` and legacy-port example suites.
The legacy-port suite runs the modern Brainfuck, calculator, editor, goto,
hashmap, JSON and linked-list examples on all three hosted targets and drives
the editor through a PTY. See [apps/LEGACY_PORTS.md](apps/LEGACY_PORTS.md) for the
old-to-new program mapping.
