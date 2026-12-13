# Values and types

A type is either a concrete layout or a compile-time classification. The
numeric types are integers of any width, floats, and complex numbers. `str`
holds text, arrays have a fixed size, and tuples have a fixed number of
elements of possibly different types.

## Syntax

```text
type       := "i" digits | "u" digits | "int" "[" "signed" "=" S "," "width" "=" N "]"
            | "f32" | "f64" | "bool" | "char" | "str" | "cstr"
            | "array" "[" T "," N { "," N } "]"
            | "tuple" "[" T { "," T } "]"
            | "store-name"
literal    := integer | float | string | "true" | "false" | "null"
cast       := expr "as" type
```

## Rules

- Unsuffixed integer literals are `i64` when no context fixes a width.
  Unsuffixed floats are `f64`.
- `iN` and `uN` are integers of exactly `N` bits, for any positive `N`.
  `i64` has no special status beyond being the default.
- `bool` is not a number. Convert explicitly: `flag as u8`.
- `str` is `{ data, len }`: a pointer and a length. It is not
  null-terminated. `cstr` is for C interop.
- An array's length is part of its type. `array[i64, 3]` and
  `array[i64, 4]` are different types.
- A tuple holds one value of each listed type. Indexing has a distinct type
  per slot.
- `as` converts between numeric types and between pointer kinds. It checks a
  narrowing conversion at run time (R013).

## Example

```sigma run title="Integer values"
use[std::io];

func main[] {
    expr count: u8 = 250;
    expr big: i64 = 9_000_000_000;
    io::print[count as i64 + 5, " ", big, "\n"];
}
```

```text expect=0
255 9000000000
```

```sigma run title="Arrays and tuples"
use[std::io];

func main[] {
    expr xs: array[i64, 3] = [10, 20, 30];
    expr t = (7, "seven");
    io::print[xs[0] + xs[2], " ", t[0], " ", t[1], " ", len[xs], "\n"];
}
```

```text expect=0
40 7 seven 3
```

> **Lowering.** `i64` is a sigIL `i64` in a register; `u8` is masked at its
> width. An array is inline contiguous storage. A tuple uses
> the same layout as a store with the same fields, in order. `str` is a
> two-word aggregate `{ ptr(u8), i64 }` passed by value.

## Sizes and alignment

| Type | Size (bytes) | Alignment (bytes) |
|---|---|---|
| `i8`, `u8`, `bool` | 1 | 1 |
| `i16`, `u16` | 2 | 2 |
| `i32`, `u32`, `f32`, `char` | 4 | 4 |
| `i64`, `u64`, `f64` | 8 | 8 |
| `i128`, `u128` | 16 | 16 |
| `complex` | 16 | 8 |
| `str`, `slice[T]` | 16 | 8 |
| `ptr[T]`, `rawptr[T]`, `voidptr` | 8 | 8 |
| `any` | 16 | 8 |
| `array[T, N]` | `sizeof(T) * N` | `alignof(T)` |

A width `N` between the listed sizes takes the next storage size: `u7`
is one byte, `i24` is four bytes, and a standalone `u[100]` is 16 bytes.
On a 32-bit target a pointer is 4 bytes. An aggregate rounds its size up to
its largest field alignment.

## `byte`, `bit`, `bool`, and `u1`

These four are distinct and none converts to another implicitly.

- `byte` is raw 8-bit memory. It is outside `num`: use it for buffers and
  byte-level access, not arithmetic.
- `bit` is a raw one-bit hardware unit. It supports bitwise operators but
  not arithmetic. Use it for flags and reserved bits in packed stores.
- `u1` is an unsigned integer in `{0, 1}`. It supports checked arithmetic.
- `bool` is a truth value. `true` is not `1`. Convert with `as u8`, and back
  with `as bool`.

A `char` is a `u32` Unicode scalar. A byte literal `b'Z'` is a `u8`.

## `any` and `void`

- `any` is the top type: `{ type_id: u64, addr: rawptr[u8] }`. A value of
  `any` points at storage that already exists; making one allocates nothing
  and copies nothing.
- A function may take `slice[any]` and print or forward its elements. The
  producer keeps the storage alive; the usual escape rules apply to it.
- `void` is the bottom type: a function that returns it has no result.
- `null` is a value, not a type. Its type comes from its slot: `ptr[T] | null`
  or `?T`. With no context, `null` is S046.

## `any` at run time

Every value can be viewed as `any`: `{ type_id, addr }` pointing at the
value's storage. The conversion copies no payload and allocates nothing.

```sigma run
use[std::io];

store pt {
    x: i64;
    y: i64;
}

func main[] {
    mut n: i64 = 42;
    expr a: any = n;
    expr s: any = "hi";
    expr p = pt[x = 3, y = 4];
    expr ap: any = p;
    io::print[a as i64, " ", s as str, " ", (ap as pt).x + (ap as pt).y, "\n"];
}
```

```text expect=0
42 hi 7
```

- `v as T` checks the type id and traps R003 when it is not `T`.
- The `any` value points at the original storage. The value must stay alive,
  and the usual escape rules apply to it.
- A `slice[any]` is the usual way to pass a mixed list to a printer.
- `any` is not a dynamic type system: it stores an id and an address, not a
  vtable. Use an interface for dispatch.
