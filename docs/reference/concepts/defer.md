# `defer` and `errdefer`: scope exit

`defer` registers a statement that executes when the enclosing block is left.
`errdefer` registers one that executes only when the block is left with an error.

```sigma run title="A deferred statement"
use[std::io];

func work[] {
    io::print["open\n"];
    defer io::print["close\n"];

    io::print["use\n"];
}

func main[] {
    work[];
}
```

```text expect=0
open
use
close
```

A deferred statement is written beside the acquisition it reverses and applies
to every exit of the block, including exits that are added later.

## Exits

| Exit | Deferred statements |
|---|---|
| end of the block | execute |
| `return`, `break`, `continue` | execute |
| propagation of an error by `?` | execute |
| `halt` | do not execute |
| a trap | do not execute |

```sigma run title="Execution on early return"
use[std::io];

func check[n: i64] return[str] {
    defer io::print["[checked ", n, "] "];
    if[n < 0] { return "negative"; };
    if[n == 0] { return "zero"; };
    return "positive";
}

func main[] {
    io::print[check[-1], "\n"];
    io::print[check[0], "\n"];
}
```

```text expect=0
[checked -1] negative
[checked 0] zero
```

## Order

Deferred statements of one block execute in reverse order of registration. A
resource is therefore released before the resources it depends on:

```sigma run title="Reverse order"
use[std::io];

func main[] {
    io::print["make folder\n"];
    defer io::print["remove folder\n"];
    io::print["open file\n"];
    defer io::print["close file\n"];
    io::print["write\n"];
}
```

```text expect=0
make folder
open file
write
close file
remove folder
```

## Scope

A deferred statement belongs to the enclosing block, which need not be the body
of the function. In a loop it executes at the end of each iteration:

```sigma run title="defer in a loop"
use[std::io];

func main[] {
    over[i = 1 to 3] {
        io::print["take ", i, ", "];
        defer io::print["return ", i, "\n"];
        io::print["use ", i, ", "];
    };
}
```

```text expect=0
take 1, use 1, return 1
take 2, use 2, return 2
take 3, use 3, return 3
```

A nested block limits the extent of a resource:

```sigma run title="defer in a nested block"
use[std::io];

func main[] {
    {
        io::print["lock, "];
        defer io::print["unlock, "];
        io::print["change, "];
    };
    io::print["go on without the lock\n"];
}
```

```text expect=0
lock, change, unlock, go on without the lock
```

## Evaluation

A deferred statement is evaluated when it executes. It observes the values that
its variables have at that time:

```sigma run title="Evaluation at exit"
use[std::io];

func main[] {
    mut n = 1;
    defer io::print["at the end n is ", n, "\n"];
    set n = 2;
}
```

```text expect=0
at the end n is 2
```

A value that must be retained is bound to a separate `expr` before the `defer`.

The operand of `return` is evaluated before the deferred statements execute. An
assignment in a deferred statement does not change the returned value:

```sigma run title="The result is evaluated first"
use[std::io];

func f[] return[i64] {
    mut n = 1;
    defer { set n = 100; };
    return n;
}

func main[] {
    io::print[f[], "\n"];
}
```

```text expect=0
1
```

The operand of `defer` may be a block.

## `errdefer`

An `errdefer` executes when the block is left through `?` or through
`return Err[e]`. It reverses a partially completed operation and leaves a
completed one in place:

```sigma run title="errdefer"
use[std::io];

errset Setup { NoSpace; }

func step[name: str, ok: bool] return[i64!Setup] {
    guard[ok] else { return Err[Setup.NoSpace]; };
    io::print["+", name, " "];
    return Ok[0];
}

func install[space: bool] return[i64!Setup] {
    step["files", true]?;
    errdefer io::print["-files "];
    step["database", space]?;
    return Ok[0];
}

func main[] {
    install[true] catch[0];
    io::print["installed\n"];
    install[false] catch[0];
    io::print["rolled back\n"];
}
```

```text expect=0
+files +database installed
+files -files rolled back
```

It applies to errors that occur after its registration and should directly
follow the step it reverses.

## Owned values

Passing an [`own`](own.md) value to a function in a deferred statement moves the
value at the position of the `defer`. A later use is rejected:

```text
expr text = file::load[path]?;
defer text::free[text];
io::print[text[..]];          // S017: used after it was moved
```

Such a value is released after its last use. The `deinit` operations of the
standard containers do not take ownership and may be deferred immediately after
construction.

## Restrictions

- An error propagated by `defer f[]?;` replaces the result of the function. An
  operation whose failure is significant should be performed explicitly.
- A deferred statement should be limited to the release of resources.

> **Lowering.** The compiler emits the statement on each exit edge of the block.
> There is no run-time list, and nothing is allocated.

Reference: [Defer](../statements/defer.md).
