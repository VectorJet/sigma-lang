# Modern revivals of the pre-bootstrap sample programs

The original programs live in `bootstrap/legacy/programs/test-programs/`.
These are rewrites for the current compiler and layered standard library, not
syntax translations.

| Legacy program | Modern example | What changed |
|---|---|---|
| `bf.sig` | `brainfuck.sig` | File-backed source, stdin/stdout through libsig, bounded tape, full bracket validation |
| `calculator.sig` | `calculator.sig` | `std::core::strings` parsing and checked integer arithmetic |
| `editor.sig` | `editor.sig` | Raw terminal mode, buffered ANSI rendering, safe fixed-capacity editing buffer, `std::fs::file` load/save |
| `goto.sig` | `goto.sig` | Typed store carrying an explicit program counter |
| `hash_map.sig` | `hash_map.sig` | Uses `std::collections::hashmap` instead of a hand-built bucket table |
| `json_parser.sig` | `json_parser.sig` | Flat-object parser with strings, signed integers, booleans, null and escaped quotes |
| `linked_list.sig` | `linked_list.sig` | Vector-backed nodes linked by stable indices, with no raw pointers |

A few old programs already have direct modern counterparts: `helloworld.sig`
is represented by `hello.sig`, and `count_billion.sig` by `billion.sig`.
The old malloc stress test has been superseded by the allocator integration
tests under `tests/integration/libsig/`.

## Running

Compile an individual example:

```sh
./build/sigc examples/apps/brainfuck.sig -o build/brainfuck
./build/brainfuck program.bf

./build/sigc examples/apps/editor.sig -o build/editor
./build/editor notes.txt
```

The editor uses Ctrl-S to save and Ctrl-Q to quit. The calculator expects
three input lines. The JSON parser reads one flat object from stdin.

All seven rewrites are registered in `build.sig` for amd64, AArch64 and RISC-V.
Run their cross-target smoke tests with:

```sh
build/sigc test --filter legacy    # tests/harness/examples.sig
```
