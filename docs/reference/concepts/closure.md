# `closure`: functions with captured values

A closure is a function defined within an expression, together with an
environment that holds values captured from the enclosing scope. Closures are
passed to functions as parameters, returned as results, and used as the entry
points of threads.

## Function values

A function that requires only its parameters is passed by name. Its type is
`func[...] return[...]`:

```sigma run title="A function value"
use[std::io];

func double[x: i64] return[i64] { return x * 2; }

func apply[f: func[i64] return[i64], x: i64] return[i64] { return f[x]; }

func main[] {
    io::print[apply[double, 21], "\n"];
}
```

```text expect=0
42
```

A function that also requires values from the enclosing scope is written as a
closure:

```sigma run title="A closure"
use[std::io];

func apply[f: noescape closure[i64] return[i64], x: i64] return[i64] {
    return f[x];
}

func main[] {
    expr factor = 5;
    io::print[apply[closure[value[factor]][x: i64] return[i64] { return x * factor; }, 21], "\n"];
}
```

```text expect=0
105
```

A closure expression has four parts:

```text
closure [value[factor]] [x: i64] return[i64] { return x * factor; }
        what it         its      its         its body
        remembers       inputs   result
```

## Captures

The capture list names every binding of the enclosing scope that the body uses.
A binding that is used but not listed is S063. A closure without captures has an
empty list: `closure[][x: i64] ...`.

| Capture | Environment holds | Later changes |
|---|---|---|
| `value[x]` | a copy made when the closure is created | not observed |
| `borrow[x]` | a reference to `x` | observed on both sides |
| `move[x]` | the owned value; `x` is moved | not applicable |

### `value`

```sigma run title="Capture by value"
use[std::io];

func main[] {
    mut n = 1;
    expr f = closure[value[n]][] return[i64] { return n; };
    set n = 100;
    io::print[f[], "\n"];
}
```

```text expect=0
1
```

A binding captured by value is immutable in the body (S009).

### `borrow`

```sigma run title="Capture by reference"
use[std::io];

func each[xs: slice[i64], f: noescape closure[i64] return[void]] {
    over[i = 0 until xs.len] { f[xs[i]]; };
}

func main[] {
    expr xs: array[i64, 4] = [3, 1, 4, 1];
    mut sum = 0;
    each[xs[..], closure[borrow[sum]][x: i64] return[void] {
        set deref[addr[sum]] += x;
    }];
    io::print[sum, "\n"];
}
```

```text expect=0
9
```

An assignment to a borrowed binding is written through its address, as
`set deref[addr[sum]] += x;`. A direct `set sum += x;` is S009.

A closure with a `borrow` capture must not outlive the binding. Returning such a
closure is S064.

### `move`

`move[x]` transfers an owned value, such as a shared handle, to the environment.
The binding cannot be used afterwards. [`isolated`](isolated.md) contains an
example.

## Closure parameters

A parameter that is called but not retained should be declared `noescape`. The
closure may then borrow local bindings, and its environment is placed in the
frame of the caller without an allocation:

```sigma run title="A closure parameter"
use[std::io];

func count[xs: slice[i64], keep: noescape closure[i64] return[bool]] return[i64] {
    mut n = 0;
    over[i = 0 until xs.len] {
        if[keep[xs[i]]] { set n += 1; };
    };
    return n;
}

func main[] {
    expr xs: array[i64, 6] = [4, 11, 7, 25, 8, 19];
    expr least = 10;
    expr big = count[xs[..], closure[value[least]][x: i64] return[bool] { return x >= least; }];
    expr even = count[xs[..], closure[][x: i64] return[bool] { return x % 2 == 0; }];
    io::print[big, " ", even, "\n"];
}
```

```text expect=0
3 2
```

## Closure results

A function may return a closure whose captures do not borrow from the function:

```sigma run title="A closure result"
use[std::io];

func adder[n: i64] return[closure[i64] return[i64]] {
    return closure[value[n]][x: i64] return[i64] { return x + n; };
}

func main[] {
    expr add3 = adder[3];
    expr add10 = adder[10];
    io::print[add3[1], " ", add10[1], " ", add10[add3[0]], "\n"];
}
```

```text expect=0
4 11 13
```

Each closure has its own environment. The environment of a closure that leaves
its scope is allocated on the heap.

## `func` and `closure`

`func[A] return[B]` is a code address. `closure[A] return[B]` is a code address
and an environment. The types are distinct.

- A parameter that receives only named functions, or that is called from C, has a
  `func` type.
- A parameter that receives code with captures has a `noescape closure` type.
- A closure without captures converts to a function value with
  `as func[i64] return[i64]`.

## Diagnostics

| Source | Result |
|---|---|
| use of a binding that is not captured | S063 |
| assignment to a `value` capture | S009 |
| return of a closure that borrows a local | S064 |
| `borrow` in a closure passed to `thread::spawn` | S021 |
| `closure[i64]` without `return[...]` as a type | syntax error; `return[void]` is required |

> **Lowering.** A closure value is the pair `{ code, env }`. A call passes `env` as
> an additional argument.

Reference: [Function values and closures](../functions/closures.md).
