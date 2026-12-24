# Errors

An error is a value. A function that can fail returns `T!E`: a `T`, or an
error from `E`. `?` hands an error to the caller and `catch` handles it.
Sigma has no exceptions and no unwinding.

Detailed description: [`T!E`, `?` and `catch`](../concepts/result.md).

## Syntax

```text
errset    := "errset" name "{" variant ";" { variant ";" } "}"
result    := type "!" type | type "!" "_"
construct := "Ok" "[" expr "]" | "Err" "[" expr "]"
propagate := expr "?"
catch     := expr "catch" "[" expr "]"                                  // any error
           | expr "catch" "[" variant "=>" expr { "," variant "=>" expr } "]"
           | expr "catch" "[" name "]" block                            // bound
```

## Error sets and results

- `errset E { A; B; }` declares an error set. `E.A` is a value of it. The
  names in a set are unique.
- `T!E` is `Result[T, E]`. `Ok[v]` and `Err[e]` construct it. Neither
  allocates.
- `E` may be any type. Use a `store[enum]` when an error carries data, and a
  `str` for a message.
- Sets combine with `|`, in parentheses: `i64!(IOError | ParseError)`. A
  named union works too: `type Both = IOError | ParseError;`.
- A `match` on a result must handle `Ok` and `Err` (S041).

```sigma run title="Propagating errors with ?"
use[std::io];

errset Fail { Odd; TooBig; }

func half[x: i64] return[i64!Fail] {
    if[x > 100] { return Err[Fail.TooBig]; };
    if[x % 2 != 0] { return Err[Fail.Odd]; };
    return Ok[x / 2];
}

func quarter[x: i64] return[i64!Fail] {
    expr h = half[x]?;
    return half[h];
}

func main[] {
    match quarter[8] {
        Ok[v] => io::print["ok ", v, "\n"],
        Err[e] => match e {
            Odd => io::print["odd\n"],
            TooBig => io::print["too big\n"],
        },
    };
}
```

```text expect=0
ok 2
```

## Propagating with `?`

- `expr?` is the `Ok` value. On `Err` it returns that error from the
  enclosing function, unchanged.
- The function must return a result whose error type includes the error
  (S090).
- `?` also works on an optional, in a function that returns one: it returns
  `null` when there is no value.

## Recovering with `catch`

| Form | Effect |
|---|---|
| `f[] catch[v]` | the value, or `v` for any error |
| `f[] catch[E.A => v, E.B => w]` | a fallback for each error; name all of them |
| `f[] catch[e] { ... }` | runs the block with the error bound; its last expression is the value |

- In the list form, an error that is not named ends the program with status 1 in
  the current compiler. Use `match` to handle some and pass on the others.
- The fallback has the type of the `Ok` value.
- `catch[v]` does not look at the error, so the compiler warns when that may
  hide one (W035).
- `catch` also works on an optional: `find[x] catch[-1]`.
- `catch` on any other value is S096.

```sigma run title="Recovering with catch"
use[std::io];

errset Fail { Odd; TooBig; }

func half[x: i64] return[i64!Fail] {
    if[x > 100] { return Err[Fail.TooBig]; };
    if[x % 2 != 0] { return Err[Fail.Odd]; };
    return Ok[x / 2];
}

func main[] {
    io::print[half[8] catch[0], " ", half[7] catch[0], "\n"];
    expr v = half[200] catch[e] {
        io::print["failed: ", @tagName[e], "\n"];
        -1
    };
    io::print[v, "\n"];
}
```

```text expect=0
4 0
failed: TooBig
-1
```

## Inferred error sets

`T!_` collects the error type from the body: every `?` and every
`return Err[...]` contributes.

- A body that cannot fail may not use `T!_` (S099).
- A function with a written `T!E` checks that its errors fit `E` (S100).
- The inferred set is part of the interface. Write the set out in a public
  function, so that a new `?` in the body cannot change it.

## Cleanup

`errdefer` runs its statement when the scope is left with an error, by `?` or
by `return Err[...]`. `defer` runs on every exit. See
[Defer](../statements/defer.md).

```sigma run title="errdefer on the error path"
use[std::io];

func check[x: i64] return[i64!str] {
    if[x < 0] { return Err["negative"]; };
    return Ok[x];
}

func load[x: i64] return[i64!str] {
    errdefer io::print["[cleanup] "];
    expr v = check[x]?;
    return Ok[v];
}

func main[] {
    over[i = 0 until 2] {
        match load[5 - i * 10] {
            Ok[v] => io::print["v=", v, "\n"],
            Err[m] => io::print[m, "\n"],
        };
    };
}
```

```text expect=0
v=5
[cleanup] negative
```

## Errors that leave `main`

`main` may return `i64!E`. An error then ends the program with status 1 and a
report on standard error that lists the places the error passed through:

```text
[Zork][Runtime] error: E.Bad
   = trace: tool.sig:3:36
            tool.sig:4:41
```

`return Err[...]` starts the trace and each `?` adds its place. The first 32
are kept. `-Z zork-traces=off` removes the recording, and arm32 targets never
record. See [Zork declarations](../toolchain/zork.md) for user-defined
messages.

> **Lowering.** A result is a tagged union: a tag word and the payload. `?`
> is a `match` with an early `ret`, and `catch` is the same `match` with
> other arms. An error set without payloads is an integer.

The helpers `result::is_ok`, `result::unwrap_or`, `option::is_some` and
others are in [Optionals and results](../std/core.md).
