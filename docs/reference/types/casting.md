# Casting

`as` is the only conversion operator. It never happens implicitly except for
integer widening and `f32` to `f64`. A narrowing conversion is checked at run time.

## Syntax

```text
cast := expr "as" type
```

## Rules

- Widening between integers of one signedness is implicit: `i32` to `i64`,
  `u8` to `u64`. `u8` to `i64` changes signedness and needs `as`.
- Every narrowing needs `as`. The compiler inserts a range check if the value
  is not provably in range. A value that does not fit traps R013. The rule
  holds for every integer width, those above 64 bits included.
- Signed and unsigned integers of the same width do not mix implicitly; an
  `as` states which range is meant. The value must fit that range: `-1 as u64`
  and `18446744073709551615 as i64` trap R013. The same bits under the other
  sign are obtained with `as[truncate, T]`.
- No check is emitted where the expression shows that the value fits: a
  length (`s.len as i64`), a mask (`(x & 63) as u64`), a constant shift
  (`(x >> 40) as i64`).
- Float to integer truncates toward zero. Integer to float rounds to nearest.
  A float outside the integer range becomes the nearest end of the range.
- Pointer kinds convert with `as`: `ptr[T]` to `voidptr`, `voidptr` to
  `ptr[T]`, and `rawptr[T]` to `ptr[T]`. The pointer checks then apply.
- A union payload is extracted with `as UnionMember`. A tag mismatch traps
  R003. Prefer `match` when the tag is not already known.
- There is no bit reinterpretation through `as`. A float and an integer of
  the same size are different value domains.

## Example

```sigma run title="Widening and truncating casts"
use[std::io];

func main[] {
    expr small = 250 as u8;
    expr wide: i64 = small as i64;
    expr trunc = (0.0 - 7.9) as i64;
    io::print[wide, " ", trunc, " ", 65 as u8 as i64, "\n"];
}
```

```text expect=0
250 -7 65
```

> **Lowering.** A widening integer conversion is `zext` or `sext`. A
> narrowing conversion is `trunc` plus `chk range` (R013) when the value is
> not known to fit. A change of sign is `chk range` alone. A source wider than
> 64 bits is checked by a shift and a compare. Float conversions are `fptosi`, `fptoui`,
> `sitofp`, or `uitofp`. A union extraction is `chk union` plus a field load.

## Conversion table

| From | To | Needs `as` | Checked |
|---|---|---|---|
| `i8` | `i16`, `i32`, `i64` | no | none, exact |
| `u8` | `u16`, `u32`, `u64` | no | none, exact |
| `iN` | `iM`, `M < N` | yes | R013 |
| `uN` | `uM`, `M < N` | yes | R013 |
| `iN` | `uM` | yes | R013 |
| `uN` | `iM`, `M <= N` | yes | R013 |
| `uN` | `iM`, `M > N` | yes | none, exact |
| `iN` | `f32`, `f64` | no in arithmetic | none, rounds |
| `f64` | `f32` | yes | rounds, may overflow |
| `f64` | `iN` | yes | R010 outside range |
| `bool` | `u8`, `u64` | yes | none |
| `u8` | `bool` | yes | R013 if not 0 or 1 |
| `char` | `u32` | yes | none |
| `ptr[T]` | `voidptr` | yes | none |
| `voidptr` | `ptr[T]` | yes | alignment check |
| `rawptr[T]` | `ptr[T]` | yes | none |
| `ptr[T]` | `rawptr[T]` | yes | outside the unsafe rule |
| `T` | `T \| U` | no | none, tag is set |
| `T \| U` | `T` | yes | R003 on tag mismatch |
| `slice[T]` | `rawslice[T]` | yes | drops the borrow rule |
| `str` | `slice[u8]` | yes | none |
| `array[T, N]` | `simd[T, N]` | yes | none |

## Truncating casts

`as[truncate, T]` converts between integers without a range check. The value is
reduced modulo `2^N` of the target width; the bits are kept, the value is not.

```sigma run
use[std::io];

func main[] {
    expr b: u8 = 200;
    io::print[b as[truncate, i8], " ", b as i64, "\n"];
}
```

```text expect=0
-56 200
```

- Use it for a hash, a checksum, or a bit pattern, where the wrap is the
  point. A value that must fit uses plain `as` and traps R013.
- `as[truncate, T]` on a float is an error. Truncation is an integer rule.
- Between types of the same width it changes the sign alone:
  `-1 as[truncate, u64]` is `18446744073709551615`.

## Chained casts

`x as u8 as i64` applies left to right: narrow to `u8` (checked), then widen
to `i64` (exact). The intermediate type is real; a value that does not fit
the `u8` traps before the widening.

A cast is not a promise that the value is valid in the target domain. It is
a checked conversion. For a bit reinterpretation without a value change, use
`@unsafe func` with `bitcast[T]` (see [The unsafe boundary](../memory/unsafe.md)).

## Pointers and unions

- `as` between pointer kinds changes what the compiler checks; it does not
  change the address.
- A `voidptr` to `ptr[T]` conversion checks alignment. A misaligned address
  traps at the conversion or at the first access.
- A union extraction checks the tag. `match` is the form that makes the tag
  check visible and handles every variant; `as` is the short form when the
  tag is already known.
- An optional's payload is extracted with `as T` after a non-null proof, or
  with `match`. There is no implicit unwrap.
