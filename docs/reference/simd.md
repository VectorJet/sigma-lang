# SIMD

`simd[T, N]` is `N` lanes of one scalar type. `mask[N]` is `N` boolean lanes,
the result of comparing two vectors. A SIMD value has the layout of
`array[T, N]`.

## Syntax

```text
simd-type := "simd" "[" T "," N "]"
mask-type := "mask" "[" N "]"
load      := "load" "[" simd-type "," expr "," expr "]"
store     := "store" "[" expr "," expr "," expr "]"
select    := "select" "[" mask "," expr "," expr "]"
```

## Rules

- `T` is `i8 u8 i16 u16 i32 u32 i64 u64 f32 f64`. `N` is a compile-time
  constant from 1 to 4096.
- Arithmetic (`+ - * /`), bitwise operators, and shifts apply lane by lane.
  A scalar operand applies to every lane.
- A comparison (`==`, `<`, ...) produces `mask[N]`, not `simd`.
- `load[simd[T, N], xs, i]` reads `N` elements at offset `i` from an array
  or slice. The offset need not be aligned.
- `store[xs, i, v]` writes `v`'s lanes. The array or slice must be `mut`, and
  `i + N` must be in range (R001).
- `select[m, a, b]` picks `a`'s lane where `m` is set, else `b`'s.
- `any[m]` and `all[m]` reduce a mask to one `bool`.
- Integer lanes keep the checked-arithmetic rules: `+` traps on overflow in
  any lane, `+%` wraps. Float lanes follow IEEE.
- `simd[T, N]` converts to and from `array[T, N]` and `vector[T, N]` only
  with `as`.

## Example

```sigma run title="Loading a vector"
use[std::io];

func main[] {
    expr xs: array[i32, 8] = [1, 1, 2, 2, 3, 3, 2, 2];
    expr v = load[simd[i32, 4], xs, 2];
    io::print[v[0], " ", v[1], " ", v[2], " ", v[3], "\n"];
}
```

```text expect=0
2 2 3 3
```

> **Lowering.** A `simd[T, N]` value is the sigIL `vec<T, N>` type. A load
> or store is one vector instruction when the target has one, or a split
> into narrower vectors. A lane index is a constant extract or insert. The
> lanes are not boxed and the value carries no length.

## Masks and selection

A comparison produces a mask. A mask selects lanes, combines with `&` and
`|`, and reduces with `any` and `all`.

```sigma run
use[std::io];

func main[] {
    expr xs: array[i32, 4] = [1, 2, 3, 4];
    mut v = xs as simd[i32, 4];
    set v[0] = 10;
    expr odd = (v & 1) == 1;
    expr pick = select[odd, v, 0];
    io::print[
        pick[0],
        " ",
        pick[1],
        " ",
        pick[2],
        " ",
        pick[3],
        " | ",
        any[odd],
        " ",
        all[odd],
        "\n",
    ];
}
```

```text expect=0
0 0 3 0 | true false
```

- `v & 1` keeps the low bit of each lane; `== 1` turns each lane into a mask
  bit.
- `select[odd, v, 0]` keeps the lane from `v` where the mask is set, else 0.
- A lane write `set v[0] = 10` changes one lane; the other lanes keep their
  values.
- `shuffle[a, b, [i, ...]]` picks lanes by index from `a` followed by `b`.
  The index list is a compile-time array.

## Lane types

| Element type | Lanes supported | Notes |
|---|---|---|
| `i8`, `u8` | 4 to 4096 | byte vectors |
| `i16`, `u16` | 2 to 4096 | halfword vectors |
| `i32`, `u32`, `f32` | 1 to 4096 | the common width |
| `i64`, `u64`, `f64` | 1 to 4096 | native on 64-bit targets |

`N` is part of the type. `simd[i32, 4]` and `simd[i32, 8]` are different
types and do not assign to each other.

## Operations

| Operation | Result |
|---|---|
| `a + b`, `a - b`, `a * b`, `a / b` | `simd`, lane by lane |
| `a + scalar` | `simd`, scalar broadcast |
| `a & b`, `a \| b`, `a ^^ b` | `simd`, bitwise |
| `a << n`, `a >> n` | `simd`, shift per lane |
| `a == b`, `a < b`, ... | `mask[N]` |
| `!m` | `mask[N]` |
| `m & n`, `m \| n` | `mask[N]` |
| `any[m]`, `all[m]` | `bool` |
| `select[m, a, b]` | `simd` |
| `shuffle[a, b, [i, ...]]` | `simd`; lanes from `a` then `b` |
| `~m` | `mask[N]`, lane-wise not |
| `load[simd[T, N], xs, i]` | `simd` |
| `store[xs, i, v]` | nothing |
| `v[i]` | `T`; index is a constant |

- A lane index must be a compile-time constant. A runtime index needs a
  store to an array and a normal load.
- `load` and `store` do not require alignment; an aligned address is faster
  on targets that prefer it.
- Integer lane arithmetic is checked like scalar arithmetic: overflow in any
  lane traps R010; `+%` wraps each lane.
- A mask has no arithmetic. It converts to `array[bool, N]` only with `as`.
- `simd` does not implicitly convert to `vector`; both are arrays, but the
  operations are different.

## Example

```sigma run title="Adding vectors"
use[std::io];

func main[] {
    expr a: array[i32, 4] = [1, 2, 3, 4];
    expr b: array[i32, 4] = [10, 20, 30, 40];
    expr v = load[simd[i32, 4], a, 0] + load[simd[i32, 4], b, 0];
    mut out: array[i32, 4];
    store[out, 0, v];
    io::print[out[0], " ", out[3], "\n"];
}
```

```text expect=0
11 44
```
