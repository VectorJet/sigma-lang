# build

Helpers for build programs written in Sigma, after nob.h. The settings schema
read by the compiler for `@build[...]` stays in `../build.sig`. Every
`store[enum]` there is a setting, so do not add other enums to that file.

- `stale`: `needs_rebuild[out, inputs]` / `needs_rebuild1` compare mtimes to the
  nanosecond. A missing output means a rebuild is needed. A missing input is an
  error.
- `walk`: `walk[root, f]` visits entries in pre-order, and the callback answers
  `Continue`, `Skip` or `Stop`. Symlinks are reported but never followed.
  `Entry.path` is only valid during the callback.
- `log`: `info` / `warn` / `error` over string parts. Also provides
  `set_min_level`, `set_handler` and `null_handler`, and `quiet[]`, which also
  turns off the `[CMD]` echo.
- `rebuild`: `rebuild_self[sources]` works like `NOB_GO_REBUILD_URSELF`. The
  compiler is `$SIGC` or else `sigc`. A failed compile restores the old binary
  and exits with code 1.

- `plan`: the build graph as a typed API: `target`, `source`, `depends`, `run`,
  `new_step`/`tool`, `files_at`, `glob`, `lines`, `section` and `emit`. Every
  `build.sig` is a program with `func main`. `sigc --build` compiles it into
  `.sigma-cache/build/<stem>.runner`, recompiling only when anything in its
  `--deps` list or sigc itself changes. sigc then runs it and executes the plan it
  emits (features/build/runner.sig, schedule.sig).

- Library packages: `plan::library[name, source, dir]`, or `t.package[dir]` on a
  target, builds the source with `sigc build --lib`. The source is a root module
  or a directory of modules. The output in `dir` is `libN.a`, `iface/` and
  `libN.manifest`, where N is the target's name or `package_name[...]`.
  `only[prefix]` and `exclude[prefix]` choose modules by canonical name. A
  target that depends on the package gets `--lib dir/libN.manifest`. A
  package's interfaces import std from libsig: an installed toolchain always
  has it, and in the dev tree you point `SIGMA_LIBSIG` at a built
  `build/libsig/<arch>/libsig.manifest` (`sigc --build libsig_<arch>`).

- `summary`: the closing paragraph of `sigc test -v` and `sigc build -v`.
  `tests[...]` and `targets[...]` return the text; `show[text]` prints it under
  the receipt, wrapped.

Commands, parallel pools, pipes and output capture are in
`std::process::{cmd, proc, chain}`.

Tests: `tests/integration/libsig-unit/build_test.sig`, `build_summary_test.sig`.
