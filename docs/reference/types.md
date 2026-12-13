# Type construction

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
