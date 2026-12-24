# Formatting

`std::fmt` converts values to text according to a format string. The syntax of the format
string follows that of Rust and Python.

```sigma run title="Format strings"
use[std::io::writer];
use[std::fmt::format];

func main[] return[i64!_] {
    expr out = writer::stdout[];
    format::format_to[out, "{} and {}\n", [1, "two"]]?;
    format::format_to[out, "[{:>6}] [{:<6}] [{:^6}]\n", [42, 42, 42]]?;
    format::format_to[out, "{:05} {:x} {:#x} {:b}\n", [7, 255, 255, 5]]?;
    format::format_to[out, "{:.2f} {:8.3f} {:.2e}\n", [3.14159, 2.0, 1234.5]]?;
    format::format_to[out, "{1} before {0}\n", ["b", "a"]]?;
    return Ok[0];
}
```

```text expect=0
1 and two
[    42] [42    ] [  42  ]
00007 ff 0xff 101
3.14    2.000 1.23e+03
a before b
```

`format_to[writer, format, values]` writes to a
[writer](io.md#writers-and-readers). Output to memory uses a `text_writer` over a
`text::builder`.

## Replacement fields

```text
{ [index] [ : [[fill]align][sign][#][0][width][.precision][type] ] }
```

| Component | Meaning |
|---|---|
| `index` | the position of the value; the next value if omitted |
| `<` `>` `^` | alignment to the left, right, or center; a preceding character is the fill |
| `+` | writes the sign of a positive number |
| `#` | writes the prefix of the base, such as `0x` |
| `0` | pads with zeros |
| `width` | the minimum number of columns |
| `.precision` | with `f` or `e`, the number of fractional digits; for a float without a type, the number of significant digits; for text, the maximum length |
| `x` `X` `o` `b` | hexadecimal, octal, or binary |
| `f` `e` | fixed or exponent notation |

`{{` and `}}` denote literal braces. A malformed format string or a missing value is
returned as an error.

## Relation to f-strings

An f-string, such as `f"{x}"`, does not accept a width or precision (L018). Output that
requires them uses a format string.

## Related modules

| Module | Contents |
|---|---|
| `std::fmt::printf` | format strings in the syntax of C and Go: `formatf_to[w, "%05d", [7]]` |
| `std::fmt::custom` | formatting of user-defined types |
| `std::fmt::named` | named fields, `{name}` |
| `std::fmt::debug` | indented output of nested values |
