# Testing and building

`std::test` provides the checks used in tests, and `std::build::plan` the declarations used in
build programs. The commands are described in [Testing](../toolchain/testing.md) and
[Projects and builds](../toolchain/build.md).

## `std::test`

The module is available in a `@test` block without an import.

| Function | Semantics |
|---|---|
| `test::eq[got, want]` | checks the equality of two integers |
| `test::eq_str[got, want]` | checks the equality of two texts |
| `test::check[condition, message]` | checks a condition |
| `test::fail[message]` | records a failure |
| `test::skip[why]` | marks the test as skipped |
| `test::run[name, f]` | executes a nested test |
| `test::table[name, n, f]` | executes `f[0]` to `f[n - 1]` as separate tests |
| `test::cleanup[f]` | registers a function that executes when the test ends |

A failed check does not end the test.

```text
@test["parses numbers"] {
    test::eq[strings::parse_i64["12"] catch[-1], 12];
}

@test["slow path", timeout = 2000] { ... }

@bench["hash"] { ... }
```

A test executable accepts the options `--filter NAME`, `-j N`, `--list`, `-q`, and `--bench`.

## `std::test::harness`

The harness supports tests that compare files or execute commands. A program registers its
cases between `harness::begin[]` and `harness::finish[]` with `harness::each[files, check]`. The
harness provides expected-output files, temporary directories, and parallel execution. The
header of the module contains a complete example.

## `std::build::plan`

```sigma compile
use[std::build::plan];

func main[] {
    expr gen = plan::target["tables"];
    gen.run[
        plan::of[["sig", "run", "tools/gen.sigs"]],
        plan::of[["tools/gen.sigs"]],
        plan::of[["src/tables.sig"]],
    ];

    expr app = plan::target["app"];
    app.source["src/main.sig"];
    app.output["build/app"];
    app.mode["release"];
    app.depends[gen];

    plan::task["check", plan::of[["sig", "nit"]]];
    plan::emit[];
}
```

- `run[command, inputs, outputs]` declares a step that executes a program. The step is omitted
  if its inputs have not changed.
- `depends` declares an order between targets. Independent targets are built in parallel.
- A `task` is a named command, invoked as `sig check` in the example.
- `emit[]` verifies the plan and passes it to the build driver. It must be the last statement.

| Module | Contents |
|---|---|
| `std::build` | the settings of `@build[opt = O2]` |
| `std::build::stale` | comparison of the age of outputs and inputs |
| `std::build::walk` | traversal of a source tree |
| `std::build::log` | log messages with levels |
