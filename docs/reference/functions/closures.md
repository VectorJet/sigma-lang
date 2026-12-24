# Function values and closures

A function can be a value in two forms. `func[...]` is a thin code pointer to
a named function. `closure[...]` is a code pointer plus an environment that
holds captured bindings. They are different types.

Detailed description: [`closure`](../concepts/closure.md).

## Function values

```text
func-type := "func" "[" [ type { "," type } ] "]" "return" "[" type "]"
```

- A function name becomes a value where a `func[...]` type is expected:
  `expr f: func[i64] return[i64] = twice;`.
- Two function types are equal when their parameters and result are equal.
  Parameter names are not part of the type.
- Calling a function value uses the same brackets as a direct call and is
  checked against its type.
- A function value may be `null` only as `func[...] | null`. Match it before
  the call.
- A `func` value and a C function pointer with the same signature
  interchange. A closure does not: its environment has no C form.

```sigma run title="Passing a function as a value"
use[std::io];

func twice[x: i64] return[i64] {
    return x * 2;
}

func apply[f: func[i64] return[i64], x: i64] return[i64] {
    return f[x];
}

func main[] {
    expr f: func[i64] return[i64] = twice;
    io::print[apply[f, 21], " ", f[5], "\n"];
}
```

```text expect=0
42 10
```

> **Lowering.** A `func` value is `ptr(func)` in sigIL, one word. A direct
> call of a known function is a `call` to its symbol; a value call is an
> indirect `call` through the pointer. There is no closure environment.

## Closures

```text
closure-type := "closure" "[" type { "," type } "]" "return" "[" type "]"
closure      := "closure" "[" [ capture { "," capture } ] "]" "[" param { "," param } "]"
                [ "return" "[" type "]" ] block
capture      := ( "value" | "borrow" | "move" ) "[" name "]"
```

## Rules

- The capture list is mandatory. `closure[][x: i64] return[i64] { ... }` is
  the empty form.
- `value[x]` copies `x` when the closure is created. Later changes to `x`
  do not reach the closure.
- `borrow[x]` captures a reference. The closure cannot outlive `x` (S064).
  `move[x]` transfers an owned value; the original is unusable (S020 is raised
  for `value[x]` of an owned value).
- Capture expressions run once, left to right, before the closure value is
  used. The body never re-runs them.
- A closure with only value captures may escape its scope. A closure with a
  borrow of a local may not (S064).
- Calling a closure is `f[args]`, the same syntax as a function.
- A zero-capture closure converts to `func[...]` explicitly with `as`.
- A closure with captures cannot cross a C boundary (S067).

## Example

```sigma run title="Capturing by value"
use[std::io];

func apply[f: closure[i64] return[i64], x: i64] return[i64] {
    return f[x];
}

func main[] {
    expr start = 10;
    expr add = closure[value[start]][x: i64] return[i64] {
        return x + start;
    };
    io::print[apply[add, 5], "\n"];
}
```

```text expect=0
15
```

A borrow captures live state:

```sigma run title="Capturing by borrow"
use[std::io];

func main[] {
    mut n: i64 = 0;
    expr bump = closure[borrow[n]][by: i64] {
        set deref[addr[n]] += by;
    };
    bump[3];
    bump[4];
    io::print[n, "\n"];
}
```

```text expect=0
7
```

> **Lowering.** A closure value is the aggregate `{ code, env }`, two words.
> A call loads both and passes `env` as a hidden first argument. Captured
> values sit in the environment in source order; `borrow` stores a pointer.
> There is no heap allocation unless the environment is `own`.

## No-escape closures

A closure literal passed straight to a `noescape` parameter keeps its
environment in the caller's frame. No heap block is needed per call.

```sigma run
use[std::io];

func apply[f: noescape closure[i64] return[i64], x: i64] return[i64] {
    return f[x];
}

func twice[f: func[i64] return[i64], x: i64] return[i64] {
    return f[f[x]];
}

func main[] {
    expr base: i64 = 40;
    io::print[
        apply[closure[value[base]][x: i64] return[i64] {
            return base + x;
        }, 2],
        " ",
    ];
    expr dbl = closure[][x: i64] return[i64] {
        return x * 2;
    } as func[i64] return[i64];
    io::print[twice[dbl, 2], "\n"];
}
```

```text expect=0
42 8
```

- `noescape closure[...]` may not be stored or returned. The compiler keeps
  its environment in the caller's stack frame.
- A closure with no captures converts to `func[...]` with `as`. With
  captures, the environment would have to travel, so the conversion is an
  error.
- A closure given to an escaping parameter gets a heap environment. The
  allocation takes place when the closure is constructed.
- Captures stay correct across loop passes and recursion: each closure value
  has its own environment, even when the literal is in a loop body.

## Returning closures

A closure may be returned when every capture may outlive the call. A
`value` capture is owned data, so it may:

```sigma run
use[std::io];

func adder[n: i64] return[closure[i64] return[i64]] {
    return closure[value[n]][x: i64] return[i64] {
        return x + n;
    };
}

func apply[f: closure[i64] return[i64], x: i64] return[i64] {
    return f[x];
}

func main[] {
    expr a3 = adder[3];
    expr a1 = adder[1];
    io::print[apply[a3, 0], " ", a1[a3[0]], "\n"];
}
```

```text expect=0
3 4
```

- `adder[3]` returns a closure whose environment holds 3. `adder[1]`
  returns a second closure; the two environments are independent.
- `a1[a3[0]]` calls `a3` with 0, then `a1` with the result 3, giving 4.
- Returning a closure that captures a `borrow` of a local is S064: the
  local dies before the caller can use it.
- A returned closure's environment lives as long as the closure. The
  compiler allocates it; the allocation is not hidden in the call, it is
  part of constructing the returned value.
