# First program

This course introduces Sigma in order, from a first program to a complete
command-line tool. Each chapter depends only on the preceding ones. Experience
with another programming language is assumed; knowledge of C or Rust is not.

Every example is a complete program. It can be run in the browser with **Run** or
compiled locally.

## The program

The following program is stored in a file named `hello.sig`:

```sigma run title="First program"
use[std::io];

func main[] {
    io::print["hello, sigma\n"];
}
```

```text expect=0
hello, sigma
```

`sig run` compiles and executes it. `sig` with `-o` writes an executable:

```text
sig run hello.sig
sig hello.sig -o hello && ./hello
```

- `use[std::io];` imports the input and output module of the standard library. Its
  functions are referred to as `io::name`.
- `func main[]` declares the function at which execution starts. A block is
  enclosed in `{ }`.
- `io::print[...]` writes its arguments. It does not append a newline; `\n` in a
  string denotes one.

## Brackets

Calls, parameters, conditions, and type arguments are written in square brackets:

| C-like syntax | Sigma |
|---|---|
| `f(1, 2)` | `f[1, 2]` |
| `if (x > 0) { }` | `if[x > 0] { }` |
| `List<int>` | `slice[i64]` |
| `int f()` | `func f[] return[i64]` |

Parentheses group an expression, as in `(1 + 2) * 3`, or construct a tuple.

## Output of several values

`io::print` accepts any number of arguments of printable types and writes them in
order, without separators:

```sigma run title="Printing values"
use[std::io];

func main[] {
    // A comment runs to the end of the line.
    io::print["6 * 7 = ", 6 * 7, "\n"];
    io::print[1, 2, 3, "\n"];
    io::print[1, " ", 2, " ", 3, "\n"];
}
```

```text expect=0
6 * 7 = 42
123
1 2 3
```

## Diagnostics

The compiler verifies the program before it is executed. A diagnostic contains an
error code, a source location, and an explanation. `sig explain S004` prints the
description of the code S004.

## Exercises

1. Print a name and its length in bytes on one line.
2. Remove a closing quotation mark and examine the diagnostic.

Next: [Values and bindings](values.md)
