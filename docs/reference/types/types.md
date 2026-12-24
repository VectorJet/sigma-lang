# Types

A type is built by a constructor: a primitive name, a pointer form, an array,
a slice, a function or closure signature, a store, a union, an optional, or a
refinement. Constructors take type arguments in brackets.

## Constructors

| Constructor | Form | Layout |
|---|---|---|
| integer | `iN`, `uN`, `int[signed=S, width=N]` | exact bits |
| float | `f32`, `f64`, `complex` | IEEE |
| boolean | `bool` | 1 byte |
| text | `str`, `cstr`, `char` | 16, 8, 4 bytes |
| pointer | `ptr[T]`, `rawptr[T]`, `voidptr`, `own ptr[T]` | one word |
| array | `array[T, N, ...]` | `N * sizeof(T)` |
| tuple | `tuple[T1, T2, ...]` | fields in order |
| slice | `slice[T]`, `mut slice[T]`, `rawslice[T]` | 16 bytes, or 8 for raw |
| function | `func[P...] return[R]` | one code address |
| closure | `closure[P...] return[R]` | code + environment |
| store | a `store` name, `Store[args]` | fields and padding |
| enum | a `store[enum]` name | tag, plus payload |
| union | `T1 | T2 | ...`, `?T` | tag plus largest payload |
| refinement | `pred[T]` | the base type's layout |
| meta | `num`, `word`, ... | no runtime form |

## Aliases

```sigma
type Point = array[i64, 2];
type Pair = tuple[i64, str];
type Buffer = array[u8, 1024];
```

An alias is transparent: `Point` and `array[i64, 2]` are the same type for
equality, assignability, and layout. An alias may be generic:
`type Box[T] = ...` is a compile-time constructor.

## Rules

- A constructor argument that is a type must be a concrete type. A meta-type
  such as `num` cannot be an array element, a store field, or a pointee
  (S086).
- Array dimensions are compile-time integers. A rank and every `N` are part
  of the type.
- A tuple's slots are independent. `(1, "a")` has type `tuple[i64, str]`.
- `func[P...] return[R]` lists parameter types only. A declaration names its
  parameters; a type does not.
- `closure[P...] return[R]` has the same signature rule and a fat
  representation.
- A `store` name is a constructor when the store is generic:
  `box[i64]` is a type, `box[i64][value = 42]` is a value.
- `?T` is `T | null`. It is a union, not a special pointer.
- A refinement `even[i64]` has the layout of `i64`. The predicate is a
  compile-time fact and a runtime check at the boundary.
- A type is not a value. It cannot be assigned, compared at run time, or
  stored. `typeof` reads a type and returns a compile-time meta value.

## Example

```sigma run title="Type aliases"
use[std::io];

type Pair = tuple[i64, str];
type Bytes = array[u8, 4];

func main[] {
    expr p: Pair = (1, "a");
    expr b: Bytes = [1, 2, 3, 4];
    io::print[p[0], " ", p[1], " ", b[3], "\n"];
}
```

```text expect=0
1 a 4
```

> **Lowering.** An alias disappears; only the constructed type reaches
> sigIL. A tuple and a store with the same fields have the same struct type.
> A refinement and a meta-type disappear. `func` is `ptr(func)`; a closure
> is the two-field aggregate `{ ptr(func), ptr(u8) }`.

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
