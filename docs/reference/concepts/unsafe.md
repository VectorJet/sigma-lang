# `@unsafe`: unchecked operations

Some operations have preconditions that the compiler cannot verify, such as the
validity of an address received from the operating system. These operations are
permitted only in an `@unsafe` block or an `@unsafe` function, where the
programmer is responsible for the precondition.

## Operations

| Operation | Precondition |
|---|---|
| `bitcast[x, T]` | the bits of `x` are a valid `T` |
| `view[p, n]` | `n` elements are readable at `p` |
| dereference of a `rawptr` | the address is valid and refers to the given type |
| `volatile_load`, `volatile_store` | the address refers to the intended device or memory |
| call of an `@unsafe func` | as documented by the function |

All other checks remain in effect. Bounds checks and overflow checks are performed
within an `@unsafe` block.

## Unsafe blocks

```sigma run title="An unsafe block"
use[std::io];

func is_negative[x: f64] return[bool] {
    @unsafe {
        expr bits = bitcast[x, u64];
        return bits >> 63 == 1;
    };
}

func main[] {
    io::print[is_negative[-0.0], " ", is_negative[2.5], "\n"];
}
```

```text expect=0
true false
```

`is_negative` is a safe function. Its precondition holds for every argument, so
the obligation does not extend to its callers.

## Unsafe functions

A function whose precondition depends on its arguments is declared `@unsafe`. A
call requires an `@unsafe` block:

```sigma run title="An unsafe function and a safe wrapper"
use[std::io];

// p must point to at least n readable numbers
@unsafe func sum_at[p: noescape ptr[i64], n: i64] return[i64] {
    expr xs = view[p, n];
    mut sum = 0;
    over[i = 0 until xs.len] { set sum += xs[i]; };
    return sum;
}

func sum[xs: slice[i64]] return[i64] {
    guard[xs.len > 0] else { return 0; };
    @unsafe {
        // xs has xs.len elements, starting at xs[0]
        return sum_at[addr[xs[0]], xs.len as i64];
    };
}

func main[] {
    expr a: array[i64, 3] = [4, 5, 6];
    io::print[sum[a[..]], "\n"];
}
```

```text expect=0
15
```

The comment on the declaration states the precondition. The comment at the call
states why it holds. Each unsafe block should be documented in this way.

| Condition | Declaration |
|---|---|
| no safe argument can violate the precondition | a safe function with an `@unsafe` block |
| an argument can violate the precondition | an `@unsafe func` |

## Scope of the permission

- `@unsafe` does not remove checks and does not affect optimization. Wrapping
  arithmetic is written with `+%`, `-%`, and `*%`, which are safe.
- `@unsafe` is independent of [effects](effects.md). An unsafe block in the body of
  a function does not change its effect set.
- Pointers obtained by unsafe operations have no provenance. The lifetime rules do
  not apply to them.

## Guidelines

- A safe operation is preferred where one exists. `as` converts between numbers and
  between `str` and `slice[u8]`.
- An unsafe block should contain only the operations that require it.
- An unsafe operation should be enclosed in a safe function with a documented
  interface.

> **Lowering.** `@unsafe` is a permission and emits no code.

Reference: [The unsafe boundary](../memory/unsafe.md).
