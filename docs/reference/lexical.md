# Lexical structure

A source file is UTF-8 text. LF and CRLF both end a line. A leading BOM is
accepted and ignored. There is no preprocessor and no include directive.

## Syntax

```text
comment   := "//" { any } newline | "/*" { any | comment } "*/"
ident     := ( letter | "_" ) { letter | digit | "_" }
integer   := decimal | "0x" hex | "0b" binary      // "_" may separate digits
float     := digits "." digits [ exponent ]
string    := '"' { any | escape } '"'
escape    := "\\n" | "\\t" | "\\r" | "\\0" | "\\\\" | "\\\"" | "\\x" hex hex
```

## Rules

- Comments nest. `/* a /* b */ c */` is one comment. A comment that is never
  closed is L003.
- Identifiers are case-sensitive. Unicode letters are allowed in identifiers;
  the compiler normalizes nothing, so two spellings are two names.
- `_` alone is a wildcard pattern, not a name. A name cannot start with a
  digit.
- Integer literals may use `_` between digits: `1_000_000`. `0x` and `0b`
  prefixes are binary and hexadecimal. There is no octal form.
- A string literal contains UTF-8 bytes. `\xNN` inserts one raw byte.
  Strings are not null-terminated.
- Keywords are reserved. Appendix B lists them. Contextual words such as
  `value` and `borrow` are not keywords.

## Example

```sigma run title="Comments and number literals"
use[std::io];

/* A block comment /* with a nested comment */ ends here. */
func main[] {
    expr hex = 0x2A;
    expr bin = 0b1010;
    expr big = 1_000_000;
    io::print[hex, " ", bin, " ", big, "\n"];
}
```

```text expect=0
42 10 1000000
```

> **Lowering.** Comments and layout disappear in the lexer. A string literal
> becomes a `data` block of bytes plus its length; no terminator byte is
> added, and no copy is made when it is used.

## Literal forms

| Form | Example | Type |
|---|---|---|
| decimal | `123`, `1_000` | `i64` or the slot's type |
| hexadecimal | `0xFF`, `0x2A` | integer |
| binary | `0b1010` | integer |
| float | `1.5`, `1e9`, `2.5e-3` | `f64` or the slot's type |
| string | `"text"` | `str` |
| byte literal | `b'Z'` | `u8` |
| character | `'Z'`, `'\n'` | `char` |
| boolean | `true`, `false` | `bool` |
| null | `null` | the slot's optional |
| infinity | `infty` | the slot's float |

A string literal may span lines only with an explicit `\n`. A backslash at
the end of a line does not continue a string.

## Escapes

| Escape | Byte |
|---|---|
| `\n` | 10 |
| `\t` | 9 |
| `\r` | 13 |
| `\0` | 0 |
| `\\` | 92 |
| `\"` | 34 |
| `\xNN` | the byte `NN` |

An unknown escape is a lexical error (L002). `\x` takes exactly two
hexadecimal digits; a value above `0x7F` is still one byte, not a UTF-8
sequence.

## Layout and encoding

- A tab is one byte in the source and is not expanded. Column numbers count
  bytes, not display cells.
- A CRLF line ending is accepted; the CR does not become part of a string or
  a comment.
- A UTF-8 BOM at the start of the file is skipped. A BOM elsewhere is a
  character in the source and usually an error.
- Identifiers accept Unicode letters and `_`. Digits are allowed after the
  first character. No normalization is applied.
- There is no line-continuation character and no significant indentation.
- A file with no terminating newline still parses; the formatter adds one.

## Tokens and separation

- Two identifiers need whitespace or punctuation between them: `funcf` is
  one name, not `func f`.
- An operator is a maximal token: `a++b` is parsed as `a ++ b`, which is an
  unsupported array operation (S006), not two additions.
- A comment separates tokens as whitespace does.
