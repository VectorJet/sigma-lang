# Mathematical types

`vector`, `matrix`, and `tensor` are wrappers over arrays that add fixed
mathematical operations and no runtime overhead. `array` states layout only; these types state
layout and meaning.

## Forms

| Type | Meaning |
|---|---|
| `vector[T, D]` | a `D`-dimensional vector |
| `matrix[T, R, C]` | an `R` by `C` matrix |
| `tensor[T, rank=2, dims=[3, 3]]` | a tensor with explicit rank and dimensions |
| `complex` | two `f64` fields, `re` and `im` |

## Rules

- A mathematical type has the layout of the equivalent array. A
  `vector[f64, 3]` is 24 bytes; a `matrix[f64, 4, 4]` is 128 bytes.
- Conversion between an array and its mathematical counterpart is explicit
  with `as`. There is no implicit conversion in either direction.
- `v + w` and `v - w` add or subtract two values of the same type.
  `v * s` and `v / s` scale by a scalar.
- `matrix * matrix` is defined when the inner dimensions agree.
  `matrix * vector` produces a vector. `vector * vector` is S007: write
  `dot[v, w]` or `cross[v, w]`.
- `norm[v]`, `dot[v, w]`, `cross[v, w]`, and `transpose[m]` are builtins.
  `v[i]` and `m[i, j]` read elements.
- A tensor carries its rank and dimensions in the type. Its variance, when
  stated, is a type argument: `variance=covariant`.
- `complex` arithmetic follows the usual rules: `+ - * /` are complex
  operations. A real operand promotes to complex.
- `simd[T, N]` is not a mathematical type. It is a machine vector with
  lane-wise operations; see [SIMD](simd.md).

## Example

The operations are checked by the compiler; this fragment shows the types.

```sigma compile
use[std::io];

func main[] {
    expr a: vector[f64, 3] = [1.0, 2.0, 3.0] as vector[f64, 3];
    expr b: vector[f64, 3] = [4.0, 5.0, 6.0] as vector[f64, 3];
    expr sum = a + b;
    expr d = dot[a, b];
    io::print[sum[0], " ", d, "\n"];
}
```

> **Lowering.** A mathematical value is an array in sigIL. `+`, `-`, and
> scalar `*` become lane-wise operations; `dot` and `norm` become a sum of
> products. A matrix product becomes a loop nest, not a libcall. The
> operations have no allocation.

## Vectors and matrices

An array converts to a vector or matrix with `as`. The arithmetic follows
the type's rules.

```sigma run
use[std::io];

func show3[v: vector[i64, 3]] {
    io::print[v[0], " ", v[1], " ", v[2]];
}

func main[] {
    expr arr3: array[i64, 3] = [1, 2, 3];
    expr a = arr3 as vector[i64, 3];
    expr b2: array[i64, 3] = [4, 5, 6];
    expr b = b2 as vector[i64, 3];
    expr s = a + b;
    show3[s];
    io::print[" | ", dot[a, b], " | "];
    show3[cross[a, b]];
    io::print["\n"];
}
```

```text expect=0
5 7 9 | 32 | -3 6 -3
```

- `cross` is defined for a three-element integer or float vector.
- `dot[a, b]` is 1*4 + 2*5 + 3*6 = 32.
- `a * 2` scales every lane; `a * b` is S007. Write `dot` or `cross`.

Matrices multiply when the inner dimensions agree:

```sigma run
use[std::io];

func main[] {
    expr ma: array[i64, 2, 2] = [[1, 2], [3, 4]];
    expr mb: array[i64, 2, 2] = [[5, 6], [7, 8]];
    expr m = ma as matrix[i64, 2, 2];
    expr n = mb as matrix[i64, 2, 2];
    expr p = m * n;
    io::print[p[0, 0], " ", p[0, 1], " ", p[1, 0], " ", p[1, 1], " | "];
    expr t = transpose[m];
    io::print[t[0, 0], " ", t[0, 1], " ", t[1, 0], " ", t[1, 1], "\n"];
}
```

```text expect=0
19 22 43 50 | 1 3 2 4
```

- The product is row-by-column: `p[0, 1] = 1*6 + 2*8 = 22`.
- `transpose` copies; the original `m` is unchanged.
- A matrix times a vector gives a vector when the column count matches.
- A tensor adds rank and explicit dimensions: `cube as tensor[i64, rank=3,
  dims=[2, 2, 2]]`. Indexing uses one pair of brackets per dimension.

## Complex numbers

`complex` is two `f64` fields. It supports the four arithmetic operators,
unary minus, and equality.

```sigma run
use[std::io];

func show[z: complex] {
    io::print[z.re, " ", z.im];
}

func main[] {
    expr a = complex[re = 1.0, im = 2.0];
    expr b = complex[re = 3.0, im = 4.0];
    show[a + b];
    io::print[" | "];
    show[a * b];
    io::print[" | "];
    show[a / b];
    io::print[" | ", sizeof(complex), "\n"];
}
```

```text expect=0
4.0 6.0 | -5.0 10.0 | 0.44 0.08 | 16
```

- `complex[re = 1.0, im = 2.0]` constructs a value; `3 as complex` gives
  `3.0 + 0.0i`.
- `(a + b).re` reads a field. `as f64` keeps the real part and warns W019;
  `as i64` does the same and truncates.
- `a == b` compares both fields. There is no ordered comparison.
- `sizeof(complex)` is 16, and `@typeInfo[complex].family` is `num`.

## Shape and indexing

| Type | Layout | Index form |
|---|---|---|
| `vector[T, D]` | `array[T, D]` | `v[i]` |
| `matrix[T, R, C]` | `array[T, R, C]` | `m[r, c]` |
| `tensor[T, rank=2, dims=[R, C]]` | inline, row-major | `t[i, j]` |
| `complex` | `{ re: f64, im: f64 }` | `.re`, `.im` |

- A matrix is row-major: `m[0, 1]` is row 0, column 1. The rightmost index
  varies fastest.
- `transpose[m]` returns a new matrix of `matrix[T, C, R]`. It copies; it
  does not view the original.
- A tensor's rank and dimensions are in the type. `tensor[f64, rank=2,
  dims=[2, 3]]` is six elements.
- A `vector` and a `matrix` are distinct even when their layouts match:
  `matrix[f64, 3, 1]` is not `vector[f64, 3]`.

## Operations

| Operation | Operands | Result |
|---|---|---|
| `a + b`, `a - b` | equal types | same type |
| `a * s`, `a / s` | value, scalar | same type |
| `m * m` | inner dimensions equal | `matrix[T, R, C2]` |
| `m * v` | `C` equals the vector length | `vector` |
| `dot[a, b]` | equal `vector` types | `T` |
| `cross[a, b]` | `vector[T, 3]` | `vector[T, 3]` |
| `norm[v]` | a `vector` | a real scalar |
| `transpose[m]` | a `matrix` | the transposed matrix |

- Integer element types keep checked arithmetic: overflow traps R010.
- A scalar operand converts to `T` only when the conversion is exact for the
  value. An `i64` scalar with an `f64` vector is fine; an `f64` with `i32` is
  S004.
- `complex` supports `+ - * /` and comparison of `.re` and `.im`. There is no
  ordered `<` on complex values.
- A dot product of integer vectors uses checked `+` and `*`, so it can trap.
  A summing loop that must wrap writes the wrapping forms explicitly.
