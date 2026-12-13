# Errors

Errors are values. `T!E` is `Result[T, E]`, an enum store with `Ok[T]` and
`Err[E]`. `?` propagates an error, and `catch` recovers from
it. Sigma has no exceptions and no unwinding.

## Syntax

```text
errset    := "errset" name "{" variant ";" { variant ";" } "}"
result    := type "!" type
construct := "Ok" "[" expr "]" | "Err" "[" expr "]"
propagate := expr "?"
recover   := expr "catch" "[" expr "]" | expr "catch" "[" variant "=>" expr { "," variant "=>" expr } "]"
```

## Rules

- `errset E { A; B; }` is a tag-only error set. An error with data is a
  `store[enum]` with payload variants.
- `Ok[v]` and `Err[e]` construct the two variants. The layout is the tagged
  union of `T` and `E`; construction allocates nothing.
- `expr?` yields the payload of `Ok`. On `Err`, it returns that error from
  the enclosing function, which must return a compatible `T!E` (S090).
- `expr catch[fallback]` yields the payload or the fallback. `catch[E.A =>
  v]` recovers from named variants and propagates the rest (S097). `catch[e]
  { ... }` binds any error.
- A `match` on a result is exhaustive (S041); a missing `Err` arm is an
  error, not a panic.

## Example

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

> **Lowering.** `Result` is an ordinary tagged union: a tag word and the
> payload. `?` is a `match` with an early `ret` of `Err[e]`; `catch` is the
> same `match` with different arms. Neither allocates or runs a cleanup
> handler. `errdefer` is the only cleanup hook and it runs on the error path.

## Option and Result helpers

`?T` is `T | null`. `std::core::option` and `std::core::result` provide
functions over those types, so a common check does not need a match.

```sigma run
use[std::io];
use[std::core::option];

func main[] {
    expr some: ?i64 = 7;
    expr none: ?i64 = null;
    io::print[
        option::is_some[some],
        " ",
        option::is_some[none],
        " ",
        option::unwrap_or[none, 3],
        "\n",
    ];
}
```

```text expect=0
true false 3
```

`result::is_ok`, `result::unwrap_or`, and `result::map` do the same for
`Result[T, E]`. Each takes the value explicitly; none of them panics on a
missing value unless its name says so.

## Inferred error sets

`T!_` tells the compiler to collect the error type from the body. Every `?`
contributes the error of its callee; every `return Err[...]` contributes that
error. The union is normalized and becomes the function's error type.

A function whose body has no error path cannot use `T!_` (S099). A caller
sees the inferred set in the signature; a public function should pin the
set explicitly so a new `?` in the body cannot silently widen its API.

## Return traces

`return Err[...]` starts a return trace, and each `?` that propagates the
error adds its site. `std::zork` prints the trace origin first. The first 32
frames are kept. A repeated frame in a row is printed once with its count.
`-Z zork-traces=off` removes the recording; arm32 targets never record.

## Error sets

An error set names a family of failures:

```text
errset IOError {
    NotFound;
    PermissionDenied;
    Interrupted;
}
```

- A variant is a value of the error set. `IOError.NotFound` is a value, not
  a type.
- A function writes its error type as `T!E`. The result is a tagged union of
  `Ok[T]` and `Err[E]`.
- An error set with no payload is an integer tag at run time. Its width is
  chosen by the compiler; `store[enum, W]` fixes a width for an enum, not
  for an errset.
- Two error sets combine with `|`: `T!IOError | ParseError`. The result is a
  union of the variants.
- `T!_` infers the set from the body. Use it inside a module; pin the set on
  a public function.
- A variant's name must be unique in the set. Two variants with one name are
  P001.

## Propagation

| Form | Meaning |
|---|---|
| `expr v = f[]?;` | return `Err[e]` from the enclosing function when `f` fails |
| `expr v = f[] catch fallback;` | use `fallback` on failure |
| `expr v = f[] catch return;` | leave the function on failure |
| `match f[] { Ok[v] => ..., Err[e] => ... }` | handle both halves |

- `?` keeps the error value unchanged. It does not wrap it.
- `catch` takes an expression or a `return`/`halt` statement. The expression
  must have the success type of the result.
- A `?` in a function whose error type does not include the callee's error
  is S007.
- `try` is not a keyword. `?` is the operator.
- `errdefer` runs on a `?` propagation and on an explicit `return Err[...]`,
  not on a `return Ok[...]`.

## Result helpers

- `Result[T, E]` is an alias for the tagged union. `Ok[x]` and `Err[e]`
  construct it.
- `result::is_ok`, `result::is_err`, `result::unwrap_or`, and
  `result::map` are the common operations. `unwrap` panics on `Err` and its
  name says so.
- `?T` is not `Result[T, void]`. An optional has `null`; a result has an
  error value.
- A function returning `?T` uses `match` or `option::` helpers; `?` does not
  propagate an optional.
