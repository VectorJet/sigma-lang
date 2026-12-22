# Keywords

A keyword is reserved in every position. A built-in type name is reserved
only as a type name: a variable, field, or function may use it.

## Declarations and bindings

| | | | |
|---|---|---|---|
| `func` | `store` | `expr` | `op` |
| `const` | `mut` | `type` | `foreign` |
| `export` | `public` | `private` | `pure` |
| `readonly` | `unsafe` | `effect` | `errset` |
| `noescape` | `inout` | `own` | `isolated` |

## Statements and control flow

| | | | |
|---|---|---|---|
| `if` | `elif` | `else` | `guard` |
| `limit` | `match` | `break` | `continue` |
| `return` | `halt` | `set` | `over` |

## Types and values

| | | | |
|---|---|---|---|
| `func` | `closure` | `union` | `null` |
| `void` | `matrix` | `tensor` | `complex` |
| `true` | `false` | `infty` | `addr` |
| `deref` | `and` | `or` | `nor` |
| `xor` | `not` | `as` | `use` |

## Contextual words

These have a meaning only inside one construct and are ordinary names
elsewhere:

| Word | Construct |
|---|---|
| `to`, `step`, `reverse` | the range of `over[...]` |
| `from` | `use[x from m]` |
| `comptime` | an `@comptime` block or function |
| `mode` | a `mode[...]` item |
| `take`, `swap` | `take[place]`, `swap[a, b]` |
| `wrt` | `grad[f wrt x]` |
| `derive`, `defaults` | `derive[...]`, `defaults[...]` |
| `timeline` | a `timeline { }` item |
| `pred`, `predicate`, `constraint`, `interface` | their declarations |

## Rules

- A keyword cannot name a store, alias, error set, or function. `set` is a
  statement and no callable may take that name.
- Built-in type names (`int`, `str`, `array`, `ptr`, `slice`, `num`, `word`,
  ...) are not keywords. `expr raw = 3;` is valid. A store or alias may not
  take one of those names (P001).
- `main` is the entry point name. It is not otherwise reserved.
- `i64`, `u8`, and the other width names are not keywords either. They are
  type names built from the `i`/`u` form.

## Example

Contextual words are usable as names:

```sigma run title="Contextual keywords as names"
use[std::io];

func main[] {
    expr to = 4;
    expr mode = "fast";
    io::print[to, " ", mode, "\n"];
}
```

```text expect=0
4 fast
```

> **Lowering.** Keywords are tokens in the lexer. None of them exists at run
> time; the parser consumes them into nodes.

## Word by word

| Word | Meaning |
|---|---|
| `func` | declare a function |
| `op` | declare a store operation |
| `store` | declare a record, union, enum, or interface implementation |
| `type` | declare a transparent alias |
| `const` | a compile-time value |
| `expr` | an immutable runtime binding |
| `mut` | a mutable binding or field |
| `use` | bind a module or import names |
| `foreign` | declare a C function |
| `internc` | compile C source into the program |
| `errset` | declare an error set |
| `if`, `elif`, `else` | conditional statement |
| `limit` | loop with a condition and step |
| `over` | range loop |
| `match` | pattern match |
| `guard` | early exit when a condition fails |
| `return` | leave the function with a value |
| `break`, `continue` | leave or continue the innermost loop |
| `halt` | end the process immediately |
| `set` | write a place |
| `defer`, `errdefer` | register cleanup for scope exit or error exit |
| `as` | convert a value |
| `addr`, `deref` | take an address, read or write through one |
| `export`, `public`, `private` | visibility of a declaration |
| `pure`, `readonly` | effect markers |
| `effect` | declare an effect, or bound the effects of a function |
| `unsafe` | require or grant the unsafe capability |
| `noescape`, `inout`, `own` | parameter modes |
| `isolated` | a closure with no shared captures |
| `true`, `false` | boolean literals |
| `null` | the absent value of an optional |
| `void` | the empty result type |
| `infty` | float infinity |
| `and`, `or`, `nor`, `xor`, `not` | word forms of the logical operators |
