# The Sigma language reference

The reference is a short, searchable statement of the Sigma language. It is
separate from the book: the book explains design choices and the
implementation, while each reference page states a rule, shows its syntax,
and runs a small example.

Every `sigma run` block in these pages is a test. `tools/tasks/reference.sigs`
extracts each block, compiles it with `build/sigc`, runs it, and compares its
output and exit status with the `text` block that follows it. A reference
change that no longer compiles, or whose output changes, fails CI.

## Authoring a page

A page is Markdown in this directory. Each page uses this shape:

    ## Rule

    One to five sentences. No history, no comparison with other languages.

(Under a generic heading such as `## Example`, name each block:
`sigma run title="Matching on a union"`. The title labels the block on the
page and in the playground.)

    ```sigma run
    use[std::io];

    func main[] return[i64] {
        io::print["hello\n"];
        return 0;
    }
    ```

    ```text expect=0
    hello
    ```

    > **Lowering.** What the construct becomes in sigIL or the ABI.

- `sigma run` blocks are complete programs. They start at `func main` and may
  import the standard library.
- The `text expect=N` block holds the exact standard output and the expected
  exit status. It must follow its program immediately. The output ends with a
  newline like the block does.
- `sigma compile` blocks are fragments: they are type-checked with
  `-S --fragment` and never run. Use them for syntax that needs surrounding
  code.
- A page may contain prose between blocks, but one program block must be
  followed by its output block before the next program block.
- Put "why Sigma does this" in `design.md`, not in a feature page.

## Commands

    build/sigc run tools/tasks/reference.sigs          check every block
    build/sigc run tools/compiler-tools/reference_check.sigs --list   list the blocks
    node tools/reference/site.mjs                      build the static site
    node tools/reference/site.mjs --run                ... with example binaries
    node docs/reference/playground/server.mjs          build with --run and serve

The site is built into `build/reference/site/` and is fully static. With
`--run` each runnable block is compiled for aarch64 into `run/`, and
unkernel's browser build is copied into `unkernel/`; Run boots unkernel's
base shell in the page and executes the binary there. `--run` needs
`npm ci` once in `docs/reference/playground/` and `build/sigc`.

`.github/workflows/pages.yml` builds the site with `--run` on every push and
pull request and deploys it to GitHub Pages from `main`.

## Provenance of the examples

Most examples are adapted from the compiler's integration tests in
`tests/integration/frontend/`. Each one keeps the behavior the test pins, and
the reference gate re-checks it from the page.

| Page | Test family |
|---|---|
| `enums.md` | `enums.sig`, `enum_discriminants.sig`, `enum_eq.sig` |
| `control-flow.md` | `control.sig`, `continue.sig` |
| `contracts.md` | `contracts.sig`, `contracts_old.sig`, `defer_flow.sig`, `invariants.sig` |
| `interfaces.md` | `iface_values.sig`, `constraints.sig` |
| `profiles.md` | `profiles.sig` |
| `testing.md` | `test_options.sig`, `harness.sig` |
| `zork.md` | `onerror.sig`, `main_result_ok.sig`, `zork_prose_test.sig` |
| `closures.md` | `closures.sig`, `closure_stack_env.sig` |
| `ownership.md` | `take_swap.sig`, `borrow_from.sig` |
| `layout.md` | `packed_layout.sig` |
| `math.md` | `math_types.sig`, `complex.sig` |
| `simd.md` | `simd_ops.sig`, `simd_select_forms.sig` |
| `unsafe.md` | `unsafe_ops.sig` |
| `integers.md` | `cte_bigint.sig`, `arith_fused.sig` |
| `slices.md` | `slice_until.sig`, `mut_slice_views.sig`, `slice_bounds.sig` |
| `io.md` | `println_any.sig`, `eprint_any.sig` |
| `timeline.md` | `hooks.sig`, `hooks_at.sig`, `timeline.sig`, `functional.sig` |
| `derive.md`, `syntax.md` | `meta_gen.sig`, `meta_syntax_ext.sig` |
| `c-interop.md` | `internc.sig` |

The test comments state output and exit status; this reference states the
rule. When a test changes, the gate fails on the page that drifted.
