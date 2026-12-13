# fmt

`std::fmt` formats values into a caller-selected `io::writer`. It does not choose stdout, allocate by default, or depend on a terminal. The same renderers work with files, sockets, buffered writers and caller-owned memory sinks.

The library has two independent syntax frontends over one `FormatSpec` and value-rendering layer:

- Rust-style brace formatting: `format_to` and `format_to_named`.
- Go-style percent formatting: `formatf_to`.

The design combines Rust's brace fields, fill/alignment, dynamic operands and Debug builders with Go's percent directives, positional indexing, sign-aware zero padding, alternate prefixes, pointer/type/rune verbs and exact binary/hex float forms. Sigma keeps these frontends separate rather than mixing `%` directives into the brace parser.

## Brace formatting

```sigma
use[std::fmt];
use[std::io::writer];

expr w = writer::stdout[];
expr label: str = "sigma";
expr version: i64 = 42;
mut args: array[any, 2] = [label, version];
eval fmt::format_to[w, "{} v{:04d}\n", args[..]]?;
```

`format_to[w, pattern, args]` consumes a `slice[any]` at runtime and returns bytes written or `FormatError`. It is allocation-free. Literal runs are emitted in contiguous slices. If a later field fails, bytes already written are not rolled back.

Fields are `{}` (next argument), `{0}` (zero-based positional argument), `{:spec}`, or `{0:spec}`. `{{` and `}}` emit literal braces. An explicit positional reference advances the implicit cursor past that index; as with Go's indexed formatting, explicit references allow unused arguments.

`format_to_named[w, pattern, positional, named]` additionally accepts `{name}` and `{name:spec}` fields. Construct entries with `@unsafe { fmt::named_arg["name", value] }`. `NamedArg` stores the value's erased type id and borrowed address; the original value must remain alive until all formatting using that entry has completed. Named entries do not consume the positional cursor. Names are hashed with the standard FNV-1a string hash.

## Format specifier

The supported option grammar is:

```text
[[fill]align][sign][#][0][width][.precision][type]
```

| Option | Meaning |
|---|---|
| `*<` / `<` | Fill `*`, left alignment |
| `*>` / `>` | Fill `*`, right alignment |
| `*^` / `^` | Fill `*`, center alignment |
| `+` | Always show a sign for numeric values |
| space | Prefix positive numeric values with a space |
| `=` | Sign-aware alignment: place padding after the sign and radix prefix |
| `#` | Alternate radix prefixes or pretty Debug layout |
| `0` | Sign-aware zero padding for integers and floats |
| `width` | Minimum output width |
| `.precision` | Minimum integer digits, fractional float digits, or maximum text units |
| `*` | Consume the next positional integer as dynamic width/precision |
| `1$` | Use positional argument 1 as dynamic width/precision (zero-based) |
| `width$` | Use a named integer argument as dynamic width/precision |

Dynamic width/precision operands are consumed before the value operand. Negative dynamic width selects left alignment; negative dynamic precision means unspecified precision. Width and precision are capped at 1,000,000. Fill is one Unicode scalar and is encoded as UTF-8 when written. Width counts Unicode code points, not terminal display cells; combining marks and wide East Asian characters are not measured as terminal columns.

Supported brace presentation types:

| Type | Values | Output |
|---|---|---|
| omitted / `v` | Supported primitives | Default display |
| `?` | Primitives and custom values | Debug presentation; strings and chars are quoted |
| `x?` / `X?` | Integer Debug values | Lowercase / uppercase hexadecimal |
| `d` | Integers | Decimal |
| `x` / `X` | Integers, strings | Lowercase / uppercase hexadecimal; strings are bytewise |
| `o` | Integers | Octal |
| `b` | Integers | Binary |
| `f`, `e`, `E`, `g`, `G` | `f32`, `f64` | Fixed, exponential, and general decimal forms |
| `s` | `str`, `cstr`, bool | Text |
| `c` | Integers, `char` | Unicode scalar / character |
| `p` | `fmt::Pointer`, `cstr` | Hexadecimal address |

Supported primitive values are signed and unsigned 8/16/32/64/128-bit integers, `f32`, `f64`, `bool`, `char`, `str` and `cstr`. A null `cstr` displays as `(null)`. Text precision in brace formatting counts UTF-8 code points. The shared decimal float conversion currently caps fractional precision at nine digits; float `e/E/g/G` uses that conversion and the same limit.

## Go-style percent formatting

`formatf_to[w, pattern, args]` implements a separate `fmt.Printf`-style parser. Example:

```sigma
mut args: array[any, 3] = ["sigma", 42 as i64, 255 as u64];
eval fmt::formatf_to[w, "%s v%+08d hex=%#x %%", args[..]]?;
```

Supported verbs are `%v`, `%t`, `%d`, `%b`, `%o`/`%O`, `%x`/`%X`, `%c`, `%q`, `%U`, `%s`, `%p`, `%T`, `%f`/`%F`, `%e`/`%E`, `%g`/`%G`, and `%%`. The Go flags `+`, space, `#`, `0`, and `-`, literal width/precision, dynamic `*` width/precision and one-based `%[n]` operand indexes are supported. Indexes can target width, precision and value operands independently, e.g. `%[3]*.[2]*[1]f`.

`%q` quotes strings and integer rune values; `%U` emits `U+` plus uppercase hexadecimal (`%#U` also emits the quoted rune); `%T` emits Sigma primitive type names and the explicit `fmt::Pointer` / `fmt::CustomValue` names. `%p` requires the explicit `fmt::Pointer` wrapper (or a C string pointer), created with `@unsafe { fmt::pointer_from_raw[p] }`. Go `%s` and `%q` precision counts source bytes, while brace-format text precision counts UTF-8 code points. Float `%b` emits the exact binary significand and power-of-two exponent; float `%x`/`%X` emit exact hexadecimal floating notation. Float decimal `f/e/g` precision shares the nine-digit conversion limit noted above.

This is the Go formatting grammar and common primitive behavior, not Go reflection. Unsupported aggregate values should implement a `CustomValue` callback. Go's `%w` belongs to `fmt.Errorf`, not `fmt.Printf`, and is intentionally not part of `formatf_to`.

## Custom values

`fmt::custom_value[context, callback]` wraps a user-owned context and formatter callback. The callback receives `(context, writer, FormatSpec)` and returns `i64!FormatError`. This is the Sigma extension point inspired by Go's `fmt.Formatter` and Rust's `Display` / `Debug` traits. The context must outlive the `CustomValue` and formatting call.

The callback can inspect `width[]`, `precision[]`, `fill[]`, `align[]`, `sign[]`, `alternate[]`, `zero_pad[]`, `verb[]` and Debug hex options. It owns the representation of its value; fmt never walks arbitrary aggregate memory.

## Debug builders

`fmt::write_list`, `write_set`, `write_tuple`, `write_struct` and `write_map` provide compositional compact Debug output. Their `*_with_options` variants honor alternate (`#`) pretty layout and pass the same options into nested values. They emit forms such as `[a, b]`, `{a, b}`, `Point(a, b)`, `Point { x: a }`, and `{key: value}`. Custom formatters can use these helpers for nested aggregate values.

## Allocator-backed Buffer

`fmt::buffer_new[allocator]` creates a reusable output buffer over an explicit allocator. It supports `append`, `format`, `format_named`, `formatf`, `count`, `capacity`, `clear`, `checkpoint`, `rewind`, `to_owned`, `release` and a normal `io::writer` adapter. `format_buffer` and `formatf_buffer` are Sprintf-style convenience constructors that return a `Buffer`; call `to_owned[]` for an independently owned string.

This takes the useful `Nob_String_Builder` / save-and-rewind pattern from Tsoding's `nob.h`, but keeps allocator ownership explicit and avoids global temporary storage. The buffer must remain at a stable address while a writer made from it is in use. `text[]` is an internal borrowed view, invalidated by mutation; `to_owned[]` returns a separately owned string.

## Modules

| Module | Responsibility |
|---|---|
| `error.sig` | Shared `FormatError` and mapping from `CoreError` |
| `view.sig` | Allocation-free cursor, prefix/delimiter chopping and UTF-8 width helpers |
| `spec.sig` | Parse and store formatting options, named/positional dynamic operands |
| `integer.sig` | Decimal, hex, octal, binary, rune and sign/prefix padding |
| `text.sig` | Text, bool, char, quoting, escaping, bytewise hex and Unicode fill |
| `fp.sig` | Fixed, exponential, general, binary and hexadecimal float rendering |
| `value.sig` | Runtime `any` dispatch, type names and custom formatter dispatch |
| `custom.sig` | Context + callback adapter for user-defined formatters |
| `pointer.sig` | Explicit unsafe raw-pointer wrapper |
| `named.sig` | Named argument entries |
| `debug.sig` | List, set, tuple, struct and map Debug builders |
| `printf.sig` | Go-style percent-format parser |
| `buffer.sig` | Explicit-allocator output builder, Sprintf-style constructors and writer adapter |
| `format.sig` | Rust-style replacement-field parser and writer orchestration |

## Deliberate non-goals

The formatter does not perform terminal display-cell measurement; width is Unicode code-point based. It does not reflect arbitrary Sigma aggregate layouts, implement Go's `fmt.Errorf` `%w` wrapping, or provide compiler-time `format_args!` checking. The decimal float conversion is bounded to nine fractional places for fixed/exponential forms and nine significant digits for unspecified general formatting, rather than implementing a full Ryu/Dragon shortest-roundtrip algorithm. These boundaries are explicit so the runtime formatter does not pretend to provide reflection or a stronger float guarantee than its conversion backend.

## Source formatting

`std::fmt` formats *values*. Formatting *source* is a separate subpackage,
`std::fmt::source` (`sigma/lib/std/fmt/source.sig` and `source/`): the driver
of `sigc fmt` (book 27.12) — which files, `--check`, `-l`, `--diff`, `-j`,
`fmt.rules` (or `[fmt.config]` in SIGMA.toml) — and the one canonical layout itself
(`source/print.sig`, `source/align.sig`), over `std::syntax`'s tokens. The
frontend runs once per process, so each file is formatted by a worker of the
tool. `<lib>/std/fmt/driver.sig` is the default program `sigc fmt` runs when
the project has no `fmt.sig` of its own; a project's `fmt.sig` can call
`source::run[...]` with defaults of its own.
