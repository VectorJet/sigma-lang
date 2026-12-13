# Error recovery

`?` propagates an error and `catch` handles it. Both desugar to a `match`;
the language has neither unwinding nor exception objects.

## Syntax

```text
catch     := expr "catch" "[" expr "]"                    // any error, fallback
           | expr "catch" "[" variant "=>" expr { "," ... } "]"   // named
           | expr "catch" "[" name "]" block               // any error, bound
inferred  := type "!" "_"
```

## Rules

- `expr catch[fallback]` evaluates to the `Ok` payload, or to `fallback` for
  any `Err`. It handles every error and propagates none. The compiler emits
  W035 because the error is not inspected.
- `expr catch[E.A => v, E.B => w]` recovers from the named variants and
  propagates every other error as if `?` were written (S097 if the enclosing
  function cannot).
- `expr catch[e] { ... }` binds any error and uses the block's last
  expression. The block is a statement; end it with a value or a `return`.
- The type of a catch arm must match the `Ok` payload type.
- `T!_` infers the error set from the body: every `?` and every
  `return Err[...]` contributes. An empty set is S099.
- A function with an explicit `T!E` checks that the inferred set is
  assignable to `E` (S100). An errset subtype is assignable to a larger
  errset.
- `catch` on a non-Result, non-Option value is S096.

## Example

```sigma run title="Recovering with catch"
use[std::io];

errset Fail { Odd; TooBig; }

func half[x: i64] return[i64!Fail] {
    if[x > 100] { return Err[Fail.TooBig]; };
    if[x % 2 != 0] { return Err[Fail.Odd]; };
    return Ok[x / 2];
}

func main[] {
    io::print[half[8] catch[0], " ", half[7] catch[0], " ", half[200] catch[0], "\n"];
}
```

```text expect=0
4 0 0
```

> **Lowering.** `catch[fallback]` is a `match` with an `Ok` arm and one `Err`
> arm. A selective catch adds a propagate arm that returns `Err[e]` from the
> enclosing function. No cleanup frame and no table is created; `errdefer`
> is the only cleanup hook.

## Propagation with cleanup

`?` returns the error value and runs the scope's `errdefer` statements. A
successful return does not run them.

```sigma run
use[std::io];

func parse_pos[x: i64] return[Result[i64, str]] {
    if[x < 0] {
        return Err["e1"];
    };
    return Ok[x];
}

func load[x: i64] return[Result[i64, str]] {
    errdefer io::out["[cleanup] "];
    expr v = parse_pos[x]?;
    return Ok[v];
}

func main[] {
    match load[0 - 1] {
        Ok[v] => { io::out["?\n"]; },
        Err[m] => { io::print[m, "\n"]; },
    };
    match load[5] {
        Ok[v] => { io::print["v=", v, "\n"]; },
        Err[m] => { io::out[m]; },
    };
}
```

```text expect=0
[cleanup] e1
v=5
```

- The failing call runs `[cleanup]`, then `main` prints the error. The
  successful call prints only `v=5`.
- `?` changes no error value: `Err["e1"]` arrives as `"e1"`.
- An `errdefer` in a loop body runs on the error exit of that pass.
- A `defer` (not `errdefer`) in the same scope runs on both exits.
