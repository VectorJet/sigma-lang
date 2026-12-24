# Operators

Operators are fixed by the language. There is no operator overloading.
Precedence runs highest to lowest; every binary operator except `^` is
left-associative, and `^` is right-associative.

## Precedence

| Level | Operators | Notes |
|---|---|---|
| 1 | `()` `[]` `.` | grouping, index, member |
| 2 | `addr` `deref` `~` `!` unary `-` | prefix |
| 3 | `^` | exponentiation |
| 4 | `*` `/` `%` | multiply, divide, remainder |
| 5 | `+` `-` | add, subtract |
| 6 | `<<` `>>` | shifts |
| 7 | `<` `>` `<=` `>=` | comparisons |
| 8 | `==` `!=` | equality |
| 9 | `&` | bitwise AND |
| 10 | `^^` | bitwise XOR |
| 11 | `\|` | bitwise OR |
| 12 | `&&` `and` | short-circuit AND |
| 13 | `\|\|` `or` | short-circuit OR |

## Rules

- The left operand is evaluated fully before the right operand. The order is
  fixed, so a program cannot depend on an unspecified evaluation order.
- `&&` and `||` short-circuit. The right side is not evaluated when the left
  side decides the result.
- `^` is exponentiation. Bitwise XOR is `^^`.
- `+` `-` `*` on integers are checked; `+%` and its siblings wrap. On floats
  they are IEEE operations.
- `++` and `**` are not supported as array operators by the current compiler
  (S006). Build arrays with a literal or a loop.
- Comparison of strings is lexicographic by bytes. Stores and
  enums with payloads have no `==` (S004); compare their fields.
- `as` binds tighter than binary operators: `x as u8 + 1` converts `x` first.
- Compound assignment (`+=`, `<<=`, `&=` ...) evaluates its target place once.
  The init and step slots of `limit` imply `set`.

## Example

```sigma run title="Precedence and power"
use[std::io];

func main[] {
    expr a = 2 + 3 * 4;
    expr b = 2 ^ 10;
    expr c = 1 << 5;
    expr d = 7 & 3;
    io::print[a, " ", b, " ", c, " ", d, "\n"];
}
```

```text expect=0
14 1024 32 3
```

> **Lowering.** Operators lower to sigIL arithmetic, comparisons, and
> branches. `&&` and `||` become `jnz` blocks. `^` on integers is a repeated
> squaring loop or a constant fold; it is not a libcall.
