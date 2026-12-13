# Style

Sigma has one formatter, `sigc fmt`, and one lint driver, `sigc nit`. Style
is not part of the language, but the repository uses one form.

## Rules

- Names: `lower_snake` for functions, fields, locals, and modules;
  `UpperCamel` for stores and type aliases; `SCREAMING_SNAKE` for constants.
- One statement per line. A block opens on the same line as its keyword and
  closes on its own line. The closing brace of an `if` chain takes `;`.
- Calls and declarations use brackets for every argument list, including an
  empty one: `main[]`, `f[x]`, `io::print[a, b]`.
- Indent with four spaces. Do not align declarations with extra spaces.
- Write the type on the binding when it is not obvious from the initializer:
  `expr n: i64 = 0;`. Omit it when the initializer states it.
- Prefer `expr` to `mut`. Add `mut` only when the value changes.
- Keep a function short enough to read on one screen. A store owns its
  behavior; a free function should not reach into a store's fields to do what
  an op should do.
- Comments state a rule or a reason, not what the next line does. A comment
  that names a book section is fine.
- Run `sigc fmt` before `sigc nit`. `fmt` reports and rewrites layout; `nit`
  reports lint findings and can fix some of them.
- A file ends with one newline. There is no trailing whitespace.

## Commands

    sigc fmt [--check] FILE...
    sigc nit [--fix] [--deny-warnings] FILE...

`fmt.rules` and `nit.rules` at the project root hold the project's settings.
`SIGMA.toml` points to them. A project without those files uses the built-in
defaults.

> **Note.** The formatter and linter are Sigma programs in `std::fmt` and
> `std::nit`. They are not part of the compiler binary; `sigc fmt` runs the
> project's driver.

## Names

| Kind | Form | Example |
|---|---|---|
| function, op | `lower_snake` | `read_line` |
| local, parameter | `lower_snake` | `byte_count` |
| field | `lower_snake` | `file_size` |
| store, type alias | `UpperCamel` | `FileHandle` |
| constant | `SCREAMING_SNAKE` | `MAX_PATH` |
| module | `lower_snake` | `std::file::path` |
| error set | `UpperCamel` | `IOError` |
| error variant | `UpperCamel` | `NotFound` |
| generic parameter | single capital | `T` |

A name says what the value is, not its type: `count`, not `count_i64`.
A boolean reads as a predicate: `is_open`, `has_data`.

## Layout

```sigma
store Point {
    mut x: i64;
    mut y: i64;

    op move[self: inout ptr[Point], dx: i64, dy: i64] {
        self.x += dx;
        self.y += dy;
    }
}

func main[] {
    mut p = Point[x = 1, y = 2];
    p.move[3, 4];
    if[p.x > 0] {
        io::print[p.x, "\n"];
    };
}
```

- Four spaces per level. One blank line between the fields and the ops of a
  store, and between top-level items.
- A block's `{` stays on the keyword's line; the closing `}` is alone. An
  `if` used as a statement ends with `};`.
- A call's brackets touch the callee: `f[x]`, not `f [x]`.
- A comma is followed by one space; no space before a comma or a `;`.
- A binary operator has one space on each side. A unary operator does not.
- Group long argument lists one per line with a trailing comma, as
  `io::print` does in this reference.

## Imports

- Put `use` lines first, one per line, in path order: `std::alloc`, `std::io`,
  `std::core::strings`.
- Prefer a selective import when a module uses one name: `use[println from
  std::io]`. Prefer a full import when the module prefix aids reading.
- Do not import a module that the file does not use. `nit` reports it.

## Comments and documentation

- `//` for a comment; `///` for a declaration's documentation.
- A documentation block states the contract: what the function needs, what
  it does, what it returns, and what it may fail with.
- Keep a line at 100 columns or less. `fmt` does not reflow comments.
- Do not leave commented-out code. Version control holds it.
