# Testing

A test is a Sigma program with expectation comments. `sigc test DIR` builds
and runs every test in the directory and compares the comments with what
happened. `std::test` provides assertions for tests that need code.

## Syntax

```text
// expect-out: TEXT      one exact standard-output line
// expect-exit: N        the expected exit status
// expect-error: CODE    the program must fail with this diagnostic
// expect-warn: CODE     the program must warn with this code
// stdin: TEXT           input for the program
// args: A B C           command-line arguments
// targets: amd64 ...    limits the test to these targets
```

## Rules

- A test file is an ordinary program. It may import the standard library.
- The `// expect-out:` comments are matched in order against standard
  output, one line each.
- `expect-exit:` sets the exit status, default `0`. `expect-error:` means the
  program must not compile; the gate compares the diagnostic code.
- `stdin:` supplies standard input. `args:` supplies `argv` after the program
  name.
- A `targets:` line skips the test on other targets. A test that uses
  `@asm` must name its target.
- `std::test` is for tests that need more than text: `check`, `eq`, `fail`,
  and a harness that runs cases in parallel. `tests/harness` uses it.
- The reference's own gate is a test in this sense: every code block is a
  program, and its output block is its expectation.
- A test must not depend on wall-clock time, a fixed address, or another
  test's files. Each case gets its own scratch directory.

## Example

The reference gate reads the same facts directly from a page:

```sigma compile
use[std::io];

// A test file states its result in comments:
// expect-out: 42
// expect-exit: 0
func main[] return[i64] {
    io::print[42, "\n"];
    return 0;
}
```

> **Lowering.** `sigc test` compiles each file and runs it with a captured
> stdout and exit status. Expectation comments are not compiled into the
> program. A failing line points at the comment and at the program's output.

## Closing summary

`sigc test DIR -v` ends with a paragraph under the count line. Without `-v`
nothing is added.

```text
✗ test ▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰ 412/415 passed · 3 failed (0:41)
  412 tests passed, and 3 failed. The failures were a.sig, b.sig and c.sig in
  tests/names. The slowest was tests/names/a.sig at 1.8 s. 290 results came
  from the cache.
```

- Up to three failures are named. More are given by the directory they share,
  or by the first one.
- The slowest case is named when it took at least 100 ms.
- A program that uses `std::test::harness` gets the paragraph from
  `harness::finish[]`. A case whose result a cache kept calls
  `test::from_cache[]`.

## Test items

A test item is `@test[...]` with a name and a body, at the top level of a
module. In an ordinary build the parser skips it: the body is never checked
or compiled. In a test build (`sigc --test file.sig`) it becomes a private
function of its module, so it can call anything the module can. The file's
`main` is dropped and a generated `main` runs every test through
`std::test`.

```sigma compile
@test["digits"] {
    test::eq[1 + 1, 2];
}

@test["later", skip = "not written yet"] {
    test::eq[1, 2];
}

@test["rejects zero", should_fail] {
    test::eq[1, 0];
}

@test["terminates", timeout = 500] {
    test::check[true, "done"];
}

@test["vector path", targets = [amd64]] {
    test::eq[3, 3];
}
```

| Option | Effect |
|---|---|
| `skip = "why"` | Reports `SKIP name (why)` and counts the test as ignored; the body is still checked but never run |
| `should_fail` or `should_fail = true` | Passes only when a check in the body fails; those failures are not printed |
| `timeout = MS` | Runs the test in its own process and kills it after `MS` milliseconds; a timeout is `timed out after MS ms` |
| `targets = [a, b]` | Builds the test only for those targets (`amd64`, `arm64`, `rv64`, or a triple); elsewhere the body is not compiled and the test is skipped |

- `@bench["name"] { ... }` takes the same options and runs in benchmark
  mode. The harness applies the same timeout and target rules.
- Only the root file's test items run. Each module is tested through its own
  root.
- An external test file, by convention `name_test.sig`, imports the module
  like any client and sees only its exports.
- In a test build every function of the root named `test_xxx[]` with no
  parameters is a test called `xxx`. `test_setup[]` runs before the first
  test and `test_teardown[]` after the last.
- A custom harness is `func test_harness[] return[i64]`. It receives the
  collected cases through `std::test` and decides what to run and what exit
  status to return.
- The old spelling `test "name" { }` is P001 and names the new form.

## `std::test`

A test that needs more than text uses the test module:

| Name | Meaning |
|---|---|
| `test::check[condition, message]` | fails the case when `condition` is false |
| `test::fail[message]` | fails the case immediately |
| `test::case[name] { ... }` | one named case |
| `test::run[]` | runs the registered cases and reports |

The test harness in `tests/harness` uses these names. A project's own test
program may use them the same way. The message is printed on failure; a
passing check prints nothing.

- A failed check records the message and continues unless the case uses
  `fail`. The run ends with a non-zero status if any case failed.
- Cases run in parallel by default. A case that shares a file must use its
  own scratch directory.
- A test binary is built like any other program. A test that needs C code
  declares it with `foreign`; there is no separate test runtime.

## Writing a test

```sigma compile
use[std::test];
use[std::io];

func main[] {
    test::check[2 + 2 == 4, "two and two"];
    io::print["done\n"];
}
```

A test file may mix expectation comments and `std::test`. The comments are
checked by the gate; `test::check` is checked by the harness. A failure from
either one fails the file.

## Rules

- Expectation comments are read from the source, not from the compiled
  program. A comment inside a string does not count.
- `expect-out` lines are compared after the program's output is split on
  newlines; the final newline is part of the last line's comparison.
- `expect-error` and `expect-out` are mutually exclusive: a program that
  must not compile produces no output to compare.
- A `targets:` line that names no current target disables the test rather
  than failing it.
- `sigc test` does not run `fmt` or `nit`. Run them separately.
