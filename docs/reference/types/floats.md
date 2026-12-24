# Floats

`f32` and `f64` are IEEE 754 binary floating-point types. `f64` is the
default. There is no `f80` and no x87. `complex` is two `f64` fields.

## Syntax

```text
float-type := "f32" | "f64" | "complex"
literal    := digits "." digits [ exponent ] | digits exponent
```

## Rules

- An unsuffixed float literal is `f64`.
- Arithmetic is IEEE 754. Float `+`, `-`, `*`, `/` do not trap: infinity,
  `-0.0`, and NaN are values.
- Float and integer operands may mix in arithmetic; the integer converts to
  the float type. The result is a float.
- Comparison is ordered: every comparison with NaN except `!=` is false.
  `f32` and `f64` do not compare for equality by bit pattern; `==` compares
  values, so `-0.0 == 0.0` is true.
- Converting a float to an integer truncates toward zero. A value outside the
  integer's range becomes its nearest end; `7.9 as i64` is `7`.
- `complex` has fields `re` and `im`. Mixing a real and a complex value
  promotes to complex.
- `f32` widens to `f64` implicitly. There is no implicit conversion between
  floats and integers in a typed slot; write `as`.

## Example

```sigma run title="Floating-point arithmetic"
use[std::io];

func main[] {
    io::print[1.5 + 2.5, " ", 3.0 / 2.0, " ", 0.1 + 0.2, "\n"];
}
```

```text expect=0
4.0 1.5 0.3
```

> **Lowering.** `f32` and `f64` map to sigIL `f32` and `f64` and to SSE or
> NEON registers. A float constant is emitted in `.rodata` as its IEEE bit
> pattern. No float operation carries a runtime check.

## Special values

| Value | Spelling | Notes |
|---|---|---|
| positive infinity | `infty` | a float literal |
| negative infinity | `0.0 - infty` | unary minus applies to the literal |
| NaN | `0.0 / 0.0` | a runtime value, not a literal |
| negative zero | `0.0 - 0.0` | equals `0.0` under `==` |

- `infty` is a value of the slot's float type. It is not a keyword outside
  a float context.
- NaN compares false to everything, including itself. Test with `x != x`.
- `-0.0 == 0.0` is true. `1.0 / (0.0 - 0.0)` is negative infinity.
- A float comparison never traps, and a float operation never traps on
  overflow; it produces infinity.
- `as` from infinity to an integer gives the end of the range.

## Formatting

- `io::print` rounds to six digits after the point and drops trailing zeros,
  but keeps one: `1.0 / 3.0` prints `0.333333`, and `4.0` prints `4.0`.
- A very large or small value uses an exponent, for example `1.0e+20`.
- The printed text can therefore hide a difference: `0.1 + 0.2` prints `0.3`
  but is not equal to `0.3`.
- Use [`std::fmt`](../std/fmt.md) to choose width and precision.

## Conversions

| From | To | Rule |
|---|---|---|
| `f32` | `f64` | implicit; exact |
| `f64` | `f32` | `as f32`; rounds, may become infinity |
| float | integer | `as iN`; truncates toward zero, clamps outside the range |
| integer | float | `as fN`; rounds to nearest; exact up to 2^53 in `f64` |
| integer | float in arithmetic | implicit; the integer converts |
| float | integer in a typed slot | not implicit; S004 |

A float literal has no suffix and is `f64` unless its slot is `f32`.

## Widths

- `f16` is not a Sigma type. There is no 16-bit float.
- `f128` is the ABI's 128-bit float. It exists only as the field of a C
  `long double` aggregate on arm64 and rv64. Sigma has no `f128` literal, no
  `f128` arithmetic, and no `f128` support on amd64.
- `complex` is two `f64` fields. It is not a wider float.
