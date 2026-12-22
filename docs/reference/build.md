# Projects and builds

A project is a directory with `SIGMA.toml`. Its build is a Sigma program,
`build.sig`, that describes targets and lets `sigc` run them. The compiler
ships no separate build language.

## Files

| File | Role |
|---|---|
| `SIGMA.toml` | Project root, mode, default target, optimization, rule files |
| `build.sig` | The build program: targets, sources, steps |
| `build.sigs` | A build script instead of a build program |
| `tests.sig` | The project's test program for `sigc test` |
| `NAME.sig` | The program `sigc NAME` runs |
| `.sigma-cache/` | Build runners, module caches, tool results |

## Commands

| Command | Effect |
|---|---|
| `sigc build` | Build every target of the project |
| `sigc build NAME` | Build one target and its dependencies |
| `sigc build -v` | End with a summary of what was built |
| `sigc --build` | Run `./build.sig` |
| `sigc --build --plan` | Print the build graph, run nothing |
| `sigc --build -j 4` | Four jobs at a time |
| `sigc --build --force` | Ignore the cache |
| `sigc run SCRIPT` | Run a SigScript |
| `sigc test DIR` | Build and run a test directory |
| `sigc fmt`, `sigc nit` | Format and lint, from the project's rules |

## Rules

- `sigc` reads the nearest `SIGMA.toml` at or above a source file. `--root`
  names the root explicitly.
- A build target has a name, sources, an architecture, a mode, and an
  output. `plan::target` creates it; `plan::emit[]` writes the graph.
- The build program is itself compiled and cached. Editing it, or a module it
  imports, rebuilds the runner; an unchanged runner starts at once.
- `SIGMA.toml` keys: `[sigma] mode`, `[sigma] target`, `[build] optimize`,
  `[build.cache] ...`, `[fmt] rules`, `[nit] rules`, `[zork] prose`.
- A syntax error in `SIGMA.toml` is D047. A wrong key kind is D047 too.
- Paths in a build program are relative to the file's directory, which is
  also the directory the build runs in.
- Dependencies between targets are explicit with `t.depends[...]`. The
  scheduler runs independent targets in parallel.

## Example

A minimal build program. It is only type-checked here.

```sigma compile
use[std::build::plan];

func main[] {
    expr t = plan::target["hello"];
    t.source["hello.sig"];
    t.arch["x86_64"];
    plan::emit[];
}
```

> **Lowering.** `sigc --build` compiles `build.sig`, runs it once, and reads
> the emitted graph. It then executes the graph's commands with caching and
> parallelism. The build program produces no runtime code of its own.

## Target properties

| Operation | Values | Default |
|---|---|---|
| `source[p]`, `sources[list]` | path or `plan::List` | required |
| `output[p]` | path | the target's name |
| `arch[a]` | `x86_64`, `aarch64`, `arm64`, `riscv64`, `arm32` | the project's target |
| `os[o]` | `linux`, `darwin`, `windows`, `baremetal` | `linux` |
| `mode[m]` | `debug`, `release`, `size`, `profile` | `debug` |
| `depends[t]` | a `Target` | none |
| `include[d]` | directory | none |
| `entry[name]` | symbol name | `_start` |
| `test[on]` | `true`, `false` | `false` |
| `harness[f]` | function name | none |

- A setter called twice replaces the earlier value. `sources[...]` replaces
  the full list; `compile[p]` appends one source.
- `arch` and `os` form a GNU-style triple. `arch["riscv64"]` with
  `os["linux"]` is `riscv64-linux-gnu`.
- An unknown value (`arch["sparc"]`, `mode["fast"]`) is D043 when the plan
  is emitted.
- `mode` maps to flags: `debug` is `-O0 -g`, `release` is `-O2`, `size` is
  `-O1`, `profile` is `-O2 -g`.

## The build graph

- `plan::target[name]` declares one node. A repeated name is D044.
- `depends[t]` adds an edge. The graph is acyclic; a cycle is C043.
- `plan::emit[]` validates the graph and writes it. A failed check stops the
  build before any command runs.
- `sigc build --plan` prints the graph without executing it. `--force`
  ignores cached results. `-j N` sets the parallelism.
- A build target that depends on another waits for it. Two independent
  targets may run at the same time; their output order is not defined.
- A path is relative to the build file's directory, which is also the
  working directory of the commands.

## Build summary

`sigc build -v` ends with a paragraph under the count line:

```text
✓ built ▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰ 4/4 targets (0:00)
  gen and app were built, and the other 2 targets were up to date.
```

After a failure it names the failed targets and counts the targets that were
not built because of them. `std::build::summary` writes the paragraph:
`tests[...]` and `targets[...]` return the text, and `show[...]` prints it.

## Cache

- Results live in `.sigma-cache/` next to `SIGMA.toml`.
- A command reruns when its inputs change: source files, the compiler, and
  the build program.
- The cache has a size and age policy in `[build.cache]`: `max_size`,
  `max_age_days`, `max_generations`, `gc_interval`, and `gc`.
- `--force` bypasses the cache for one run. `sigc build --plan` reads no
  cache entries.
- A build that only reads a target's properties does not run its commands.
