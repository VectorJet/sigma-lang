# Generics

A declaration may take type parameters in brackets after its name. Each use
is instantiated for concrete types. Generics are monomorphized: there is no
runtime type argument.

## Syntax

```text
generic-func  := "func" name "[" T { "," T } "]" "[" param { "," param } "]" ...
generic-store := "store" name "[" T { "," T } "]" "{" ... "}"
instance      := name "[" type { "," type } "]" "[" field "=" expr { "," ... } "]"
bound         := T ":" family { "+" family }
```

## Rules

- Type parameters are inferred from the argument types at the call:
  `id[7]` instantiates `T = i64`.
- A parameter needs a bound to use operations. Without a bound, only copy,
  assignment, and identity are available.
- Bounds are meta-types (`num`, `word`, `container`, `callable`, `aggregate`)
  and may compose with `+`.
- Every instantiation is checked and emitted separately. An error in one
  instantiation names that instance.
- Generic functions may call other generic functions; inference runs through
  the call.
- A generic store is instantiated with explicit type arguments:
  `box[i64][value = 42]`.
- Generics erase before sigIL only in the sense that the emitted functions
  are concrete; there is no dynamic dictionary.

## Example

```sigma run title="Generic functions"
use[std::io];

func id[T][x: T] return[T] {
    return x;
}

func total[T: num][s: slice[T]] return[T] {
    mut acc: T = 0;
    over[i = 0 until len[s]] {
        set acc += s[i];
    };
    return acc;
}

func main[] {
    expr xs: array[i64, 3] = [1, 2, 3];
    io::print[id[7], " ", total[xs[..]], "\n"];
}
```

```text expect=0
7 6
```

A generic store holds one value of its type:

```sigma run title="A generic store"
use[std::io];

store box[T] {
    value: T;
}

func main[] {
    expr b = box[i64][value = 42];
    expr s = box[str][value = "sigma"];
    io::print[b.value, " ", s.value, "\n"];
}
```

```text expect=0
42 sigma
```

> **Lowering.** Each instantiation is a concrete sigIL function or struct
> with mangled symbols. A `T: num` call with `i64` and with `f64` produces two
> functions. No type argument is passed at run time.

## Inference through slices

`T` is inferred through `slice[T]` and `mut slice[T]`, so a slice of any
numeric type works without a type argument:

```sigma run
use[std::io];
use[clamp, max, min from std::core::order];

func total[T: num][s: slice[T]] return[T] {
    mut acc: T = 0;
    over[i = 0 until s.len] {
        set acc += s[i];
    };
    return acc;
}

func bump[T: num][s: mut slice[T]] return[T] {
    set s[0] += 1;
    return s[0];
}

func main[] {
    expr xs: array[i64, 3] = [1, 2, 3];
    expr fs: array[f64, 2] = [1.5, 2.25];
    mut ys: array[i32, 2] = [6, 0];
    io::print[total[xs[..]], " ", total[fs[..]], " ", bump[ys[..]], "\n"];
    io::print[
        min[3, 9],
        " ",
        min[200 as u8, 7 as u8],
        " ",
        min[2.5, 4.0],
        " ",
        max[0.0 / 0.0, 0.5],
        " ",
        clamp[9, 0, 5],
        " ",
        max[200 as u8, 7 as u8],
        "\n",
    ];
}
```

```text expect=0
6 3.75 7
3 7 2.5 0.5 5 200
```

- `total[xs[..]]` passes a `slice[i64]`, so `T` is `i64`; `fs[..]` selects
  the `f64` instance. An array alone does not infer `T`; slice it.
- A call with two different `T` values is S007. Each type has its own
  instance.
- `std::core::order` provides `min`, `max`, and `clamp` for `num`. For a
  float, `min` and `max` ignore NaN.
- A bound may be a user constraint: `T: Addable`. The constraint lists the
  ops the body may call; see [Interfaces](interfaces.md).

## User constraints

A `constraint` names a set of ops. A store satisfies it by declaring
equivalent ops; a primitive satisfies it through its operators. Inside the
generic, the op is called by name.

```sigma run
use[std::io];

constraint Addable[T] {
    op add[lhs: T, rhs: T] return[T];
}

constraint Ordered[T] {
    op lt[lhs: T, rhs: T] return[bool];
}

store money {
    cents: i64;
    op add[self: money, other: money] return[money] {
        return money[cents = self.cents + other.cents];
    }
}

func total[T: Addable][a: T, b: T] return[T] {
    return add[a, b];
}

func least[T: Addable + Ordered][a: T, b: T] return[T] {
    if[lt[a, b]] {
        return a;
    };
    return b;
}

func main[] {
    expr m = total[money[cents = 5], money[cents = 7]];
    io::print[total[3, 4], " ", m.cents, " ", least[1, 2], " ", least[0.5, 3.0] > 1.0, "\n"];
}
```

```text expect=0
7 12 1 false
```

- A primitive satisfies `Addable` when `+` is defined for it; `lt` comes from
  `<`.
- A store satisfies a constraint by its ops, not by its fields. `money.add`
  matches `op add[lhs: T, rhs: T]`.
- Bounds compose with `+`: `T: Addable + Ordered` requires both sets.
- The body calls `add[a, b]` without a receiver. The instantiation chooses
  the primitive operator or the store op.
- A missing op in an instantiation is S050 and names the constraint.
