# Tests and contracts

A test verifies a program for selected inputs. A contract states a condition that is
verified for every call.

## Unit tests

A `@test` block is compiled only in a test build. The following block belongs to
`words.sig`:

```text
@test["counts words"] {
    test::eq[count["one two  three"], 3];
    test::eq[count[""], 0];
    test::check[count["  a  "] == 1, "spaces around a word"];
}
```

The first command builds the tests, and the second runs them:

```text
sig --test words.sig -o words-test && ./words-test

ok   counts words
test result: ok. 1 passed; 0 failed; 0 filtered out
```

The module `test` is available in a test build without an import. `eq` compares integers,
`eq_str` compares texts, and `check` takes a condition and a message. A failed check is
recorded, and the test continues.

## Program tests

A directory of programs may also serve as a test suite. A comment in each program states
the expected output, and `sig test DIR` runs the programs:

```text
// expect-out: 4
// expect-exit: 0
use[std::io];

func main[] {
    io::print[2 + 2, "\n"];
}
```

`expect-error: S004` designates a program that must be rejected with S004.

## Contracts

`pre` states an obligation of the caller. `post` states a guarantee of the function:

```sigma run title="A precondition"
use[std::io];

pre[xs.len > 0]
post[result >= xs[0]]
func largest[xs: slice[i64]] return[i64] {
    mut best = xs[0];
    over[i = 1 until xs.len] {
        if[xs[i] > best] { set best = xs[i]; };
    };
    return best;
}

func main[] {
    expr xs: array[i64, 3] = [4, 9, 2];
    io::print[largest[xs[..]], "\n"];
    io::print[largest[xs[0 until 0]], "\n"];
}
```

```text expect=11
9
```

The second call violates the precondition, and the program terminates with R011 at the
call. A condition that the compiler proves is not checked at run time.

## Refined types

A predicate may be part of a type. A value is checked where it is converted to that type:

```sigma run title="A refined parameter"
use[std::io];

pred percent[n: i64] = 0 <= n && n <= 100;

func bar[n: percent[i64]] {
    over[i = 0 until n / 10] { io::print["#"]; };
    io::print[" ", n, "%\n"];
}

func main[] {
    bar[70];
    bar[30];
}
```

```text expect=0
####### 70%
### 30%
```

The call `bar[170]` is rejected at compile time.

## Exercises

1. Write tests for `index_of` from [Enums and optionals](enums.md).
2. Replace the `guard` in `percent[part, whole]` from
   [Control flow](control-flow.md) with a precondition, and compare the behavior for
   `whole = 0`.

In depth: [`pre`, `post`, `inv` and `pred`](../concepts/contracts.md).
Reference: [Testing](../toolchain/testing.md),
[Contracts](../correctness/contracts.md).
Next: [Concurrency](concurrency.md)
