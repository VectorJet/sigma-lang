# Defer

`defer` registers a statement to run when the current scope ends. `errdefer`
registers one that runs only when the scope leaves through an error.

Detailed description: [`defer` and `errdefer`](../concepts/defer.md).

## Syntax

```text
defer   := "defer" statement
errdefer := "errdefer" statement
```

## Rules

- A `defer` runs on every exit from its scope: normal end, `return`, `break`,
  `continue`, or a `?`/`catch` error return.
- Defers in one scope run in reverse registration order (last in, first out).
- An `errdefer` runs only when the scope leaves with an error value. It does
  not run on a normal return.
- The deferred statement is evaluated when it runs, with the values its
  variables have then. The result of a `return` is computed before the defers
  run, so a defer cannot change it.
- Moving an owned value in a `defer` counts as a move where the `defer` stands
  (S017 for later uses).
- `defer` in a loop body registers once per pass, and runs at the end of each
  pass, not at the end of the loop.
- `defer` does not run after `halt` or a trap. Those end the process without
  unwinding.

## Example

```sigma run title="Deferred statements run in reverse"
use[std::io];

func work[] {
    defer io::out["b\n"];
    defer io::out["a\n"];
    io::out["body\n"];
}

func main[] {
    work[];
}
```

```text expect=0
body
a
b
```

```sigma run title="errdefer on the error path"
use[std::io];

func attempt[fail: bool] return[Result[i64, str]] {
    errdefer io::out["undo "];
    if[fail] {
        return Err["fail"];
    };
    return Ok[1];
}

func main[] {
    match attempt[false] {
        Ok[v] => { io::out["ok\n"]; },
        Err[m] => { io::out[m]; },
    };
    match attempt[true] {
        Ok[v] => { io::out["ok\n"]; },
        Err[m] => { io::out[m]; },
    };
    io::out["\n"];
}
```

```text expect=0
ok
undo fail
```

> **Lowering.** A `defer` is a call placed on every exit edge of its scope,
> in reverse order. There is no cleanup frame and no runtime table. An
> `errdefer` sits on the error edges only, so the success path pays nothing.
