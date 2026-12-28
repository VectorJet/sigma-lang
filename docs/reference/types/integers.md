# Integers

An integer type is a signedness and a width: `iN` or `uN`, for any positive
`N`. `i64` is the default width but is otherwise
ordinary. `int[signed=S, width=N]` is
the canonical form.

## Syntax

```text
int-type  := "i" digits | "u" digits
           | "int" "[" "signed" "=" ( "0" | "1" ) "," "width" "=" expr "]"
           | "i" "[" expr "]" | "u" "[" expr "]"
```

## Rules

- The range is exact: `iN` holds `-2^(N-1) .. 2^(N-1)-1`; `uN` holds
  `0 .. 2^N-1`.
- There is no width ceiling. `u7`, `u256`, and `u[2^1000]` are ordinary
  types. Widths above the native register use limbs in memory.
- Unsuffixed literals are `i64` when no context fixes a type. A literal in a
  typed slot must fit, or it is S005.
- `+`, `-`, `*`, unary `-`, and `/` are checked. Overflow traps with R010,
  and division by zero traps with R009.
- `+%`, `-%`, `*%` wrap at exactly `N` bits. `+|`, `-|`, `*|` are saturating
  in the specification; the current compiler still traps R010 on overflow, so
  do not rely on them yet.
- `<<` and `>>` mask the count to the register width, 64 for the types up to
  64 bits. A `u8` shifted left by 8 is 0. `>>` is arithmetic for
  signed integers and logical for unsigned integers.
- `%` is integer remainder; the sign follows the dividend. Float modulo does
  not exist.
- Widening within one signedness is implicit. Everything else needs `as`, and
  a value that does not fit traps R013.

## Example

```sigma run title="Wrapping arithmetic and limits"
use[std::io];

func main[] {
    mut w: u8 = 250;
    set w +%= 10;
    io::print[w, " ", @widthOf[i64], " ", @minVal[i8], "\n"];
}
```

```text expect=0
4 64 -128
```

> **Lowering.** A width at or below 64 bits is a native integer with a mask
> or sign extension at the declared width. A wider value is `ceil(N/64)`
> limbs in memory, passed by pointer at calls. A checked `+` becomes an
> `add` plus an overflow check; `+%` is a bare `add`.

## Ranges

| Type | Minimum | Maximum | Storage |
|---|---|---|---|
| `i8` | -128 | 127 | 1 byte |
| `u8` | 0 | 255 | 1 byte |
| `i16` | -32768 | 32767 | 2 bytes |
| `u16` | 0 | 65535 | 2 bytes |
| `i32` | -2147483648 | 2147483647 | 4 bytes |
| `u32` | 0 | 4294967295 | 4 bytes |
| `i64` | -9223372036854775808 | 9223372036854775807 | 8 bytes |
| `u64` | 0 | 18446744073709551615 | 8 bytes |

The bounds are available as `@minVal[T]` and `@maxVal[T]`. A width that is
not a power of two keeps its exact range: `@maxVal[u7]` is 127, and the
value still occupies one byte.

## Operators

| Operator | Meaning | On overflow |
|---|---|---|
| `+ - *` | checked arithmetic | traps R010 |
| `+% -% *%` | wrapping arithmetic | wraps at `N` bits |
| `+\| -\| *\|` | saturating arithmetic | specified to clamp; currently traps |
| `/` | division | traps R009 on zero |
| `%` | remainder | traps R009 on zero |
| `& \| ^^` | bitwise and, or, xor | none |
| `~` | bitwise not | none |
| `<< >>` | shift | count masked to the register |
| `== != < <= > >=` | comparison | none |

- Division truncates toward zero; `-7 / 2` is `-3`. Remainder follows the
dividend: `-7 % 2` is `-1`.
- `1 << 64` on an `i64` shifts by 0, and `1 << 65` by 1.
- `~x` is the one's complement at the value's width, not at 64 bits.
- `^` is the power operator: `2 ^ 10` is 1024. An overflow traps R010.

## Literals and conversion

- Decimal, `0x` hexadecimal, `0o` octal, and `0b` binary are the forms. `_` may
  separate digits.
- A literal takes its slot's type. `expr x: u8 = 255;` is a `u8`; `256` in
  that slot is S005. The same holds above 64 bits, where a literal is exact at
  any width.
- An unsuffixed literal with no slot is `i64`. A value above `i64`'s range
  needs a typed slot or a cast; without one it is S005.
- The value of the whole literal expression counts: `-9223372036854775808` and
  `9223372036854775808 - 1` are valid `i64` values. A hexadecimal, octal, or
  binary literal of up to 64 bits is accepted by `i64` as a bit pattern:
  `0xffffffffffffffff` is -1.
- `u8` widens to `u16` and `i8` to `i16` implicitly. `u8` to `i16` needs `as`,
  although it always fits (S005).
- `as` between signed and unsigned of the same width reinterprets the bits
  only after a checked conversion; the value is preserved when it fits.
- Comparison across signedness needs a cast. `u8` and `i8` do not compare
  directly.

## Example

```sigma run title="Bitwise operators and division"
use[std::io];

func main[] {
    io::print[
        5 & 3,
        " ",
        5 | 2,
        " ",
        5 ^^ 1,
        " ",
        1 << 5,
        " ",
        0 - 7 / 2,
        " ",
        0 - 7 % 2,
        "\n",
    ];
}
```

```text expect=0
1 7 4 32 -3 -1
```

## Wide integers

The width is not limited to 64 bits. `u128`, `i256`, and `u[1000]` are
ordinary types, and compile-time arithmetic is exact at any width.

```sigma run
use[std::io];

const A: i64 = (2 ^ 100 + 7) % 1000;
const E: i64 = ~5;
const MAX128: u128 = 2 ^ 128 - 1;

func main[] {
    io::print[A, " ", E, " ", (MAX128 % 1000000) as u64, "\n"];
}
```

```text expect=0
383 -6 211455
```

- `2 ^ 100` has 101 bits. The compiler evaluates it exactly, then the
  `% 1000` and the `as i64` fit it into the slot.
- `u128` arithmetic at run time is two 64-bit limbs. A value wider than the
  register is passed by pointer at a call.
- `~5` is `-6` in two's complement at the value's width. `~` does not pad to
  64 bits first.
- `@maxVal[u128]` is `2^128 - 1`; `@minVal[i128]` is `-2^127`.
- A wide value in a narrow slot is S005. Narrow with `as` and a proof that
  it fits, or with `as[truncate, T]` when the wrap is intended.

## Overflow traps

A checked operation traps at the edge of the type's range, not at the
register width. Output written before the trap stays on standard output.

```sigma run
use[std::io];

func main[] {
    mut x: u8 = 250;
    mut y: u8 = 10;
    io::out["before\n"];
    io::out[x + y];
}
```

```text expect=10
before
```

- 250 + 10 is 260, past `u8`'s 255. The check is on the `u8` result, so an
  `i64` sum would not trap.
- The trap exits with status 10 and prints R010 to standard error.
- `+%` would compute 4 and continue. `+|` is specified to clamp at 255, but
  the current compiler still traps on overflow.
- A division by zero is R009 with status 9. Both are runtime traps, not
  values.
