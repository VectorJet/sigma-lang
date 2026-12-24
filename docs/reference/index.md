# Sigma documentation

Sigma is a compiled systems language with explicit memory management, checked
arithmetic, and a small runtime library. This documentation has four parts:

| Part | Contents |
|---|---|
| **Learn** | a course in 15 chapters, from a first program to a complete tool |
| **In depth** | one page for each major construct: definition, semantics, uses, and restrictions |
| **Language reference** | the syntax and rules of every construct, by subject |
| **Standard library** | the modules of `std` and their principal functions |

The course begins with [First program](learn/hello.md). The language is specified in full by
the [Sigma book](../book/sigma-book.md).

Every runnable example is compiled and executed by the test suite, and its output is
compared with the page. **Run** executes an example in the browser.
<kbd>Ctrl</kbd>+<kbd>K</kbd> opens the search.

## Learn

1. [First program](learn/hello.md): program structure, brackets, output
2. [Values and bindings](learn/values.md): `expr`, `mut`, types, checked arithmetic
3. [Functions](learn/functions.md): parameters, results, tuples, constants
4. [Control flow](learn/control-flow.md): `if`, `match`, `over`, `limit`, `guard`
5. [Arrays and text](learn/arrays-text.md): arrays, slices, `str`, f-strings
6. [Stores](learn/stores.md): `store`, `op`, defaults
7. [Enums and optionals](learn/enums.md): `store[enum]`, payloads, `?T`
8. [Error handling](learn/errors.md): `T!E`, `?`, `catch`, `defer`
9. [Memory](learn/memory.md): pointers, ownership, allocators
10. [Collections](learn/collections.md): vectors, hash maps, trees
11. [Generics, closures, and interfaces](learn/generics.md): type parameters, captures, dispatch
12. [Modules and projects](learn/modules.md): imports, visibility, `SIGMA.toml`
13. [Tests and contracts](learn/testing.md): `@test`, `pre`, `post`, refined types
14. [Concurrency](learn/concurrency.md): threads, shared handles, channels
15. [A complete program](learn/project.md): a word frequency tool
16. [Worked examples](learn/examples.md): further complete programs

## In depth

One page for each major construct, with its semantics, uses, restrictions, and
diagnostics.

- [`expr`, `mut`, `const` and `set`](concepts/names.md): binding forms and assignment
- [`limit`](concepts/limit.md): general-purpose loop
- [`over`](concepts/over.md): iteration over a range
- [`guard`](concepts/guard.md): condition with mandatory exit
- [`match`](concepts/match.md): selection by pattern
- [`store`](concepts/store.md): aggregate types and operations
- [`store[enum]`](concepts/enum.md): enumerations and tagged unions
- [`?T` and `null`](concepts/optional.md): optional values
- [`T!E`, `?` and `catch`](concepts/result.md): error handling
- [`defer` and `errdefer`](concepts/defer.md): statements executed at scope exit
- [`slice` and `until`](concepts/slice.md): views of sequences
- [`own` and borrowing](concepts/own.md): ownership of memory
- [`store[region]`](concepts/region.md): region allocation
- [`closure`](concepts/closure.md): functions with captured values
- [`interface` and `constraint`](concepts/interface.md): abstraction over types
- [`pre`, `post`, `inv` and `pred`](concepts/contracts.md): contracts and refined types
- [`effect`, `handle` and `with`](concepts/effects.md): effect sets, handlers, and restricted imports
- [`isolated`](concepts/isolated.md): freedom from shared mutable state
- [`@comptime`](concepts/comptime.md): compile-time evaluation
- [`before`, `after` and `timeline`](concepts/timeline.md): order of program steps
- [`@unsafe`](concepts/unsafe.md): unchecked operations

## Basics

- [Programs](basics/program.md): `main`, exit status, order of execution
- [Modules](basics/modules.md): `use`, visibility, interfaces
- [Hooks and timelines](basics/timeline.md): `before[main]`, `after[main]`, `timeline`
- [Lexical structure](basics/lexical.md): encoding, comments, identifiers, literals
- [Keywords](basics/keywords.md): reserved words, contextual words, type names
- [Grammar](basics/grammar.md): the accepted syntax in compact EBNF

## Statements and expressions

- [Bindings](statements/bindings.md): `expr`, `mut`, `set`, compound assignment
- [Scopes](statements/scopes.md): blocks, globals, shadowing, lifetimes
- [Expressions](statements/expressions.md): value categories, order, places, calls
- [Operators](statements/operators.md): precedence, checked arithmetic, short-circuit
- [Control flow](statements/control-flow.md): `if`, `limit`, `over`, `guard`, `match`
- [Patterns](statements/patterns.md): constants, ranges, alternatives, tuples, types
- [Defer](statements/defer.md): `defer`, `errdefer`, reverse order

## Types

- [Types](types/types.md): how types are built, sizes, `any`
- [Integers](types/integers.md): widths, literals, checked and wrapping arithmetic
- [Floats](types/floats.md): `f32`, `f64`, `complex`, IEEE rules
- [Text](types/text.md): `str`, `char`, slices, f-strings
- [Arrays](types/arrays.md): fixed storage, indexing, bounds
- [Slices](types/slices.md): views, ranges, `mut slice`
- [Stores](types/stores.md): fields, ops, construction, static members
- [Enums](types/enums.md): discriminants, backing width, payloads
- [Unions and optionals](types/unions.md): `T | U`, `T | null`, `?T`
- [Casting](types/casting.md): `as`, widening, narrowing checks
- [Assignability](types/assignability.md): equality, widening, subtyping
- [Data layout](types/layout.md): field order, union stores, bitfields
- [Mathematical types](types/math.md): `vector`, `matrix`, `tensor`, `complex`
- [SIMD](types/simd.md): `simd[T, N]`, masks, load and store
- [Builtins](types/builtins.md): `len`, `sizeof`, `@typeInfo`, `@fits`, `addr`

## Functions and abstraction

- [Functions](functions/functions.md): signatures, results, parameter modes
- [Function values and closures](functions/closures.md): `func[...]`, captures, escape rules
- [Generics](functions/generics.md): type parameters, bounds, monomorphization
- [Interfaces](functions/interfaces.md): runtime dispatch, op tables, `store[I]`
- [Meta-types](functions/meta.md): `typeof`, families, `@typeInfo`

## Memory

- [Memory](memory/memory.md): storage, provenance, borrowing
- [Pointers](memory/pointers.md): `ptr`, `rawptr`, `voidptr`, address and deref
- [Ownership](memory/ownership.md): `own`, moves, `take`, `swap`
- [Regions](memory/regions.md): arena stores, whole-region release
- [The unsafe boundary](memory/unsafe.md): `@unsafe`, `bitcast`, `view`, volatile

## Errors and correctness

- [Errors](correctness/errors.md): `errset`, `T!E`, `?`, `catch`, inferred sets
- [Contracts and refinements](correctness/contracts.md): `pre`, `post`, `inv`, predicates
- [Effects](correctness/effects.md): `pure`, `readonly`, `effect`, `defaults`
- [Resource profiles](correctness/profiles.md): `@profile[...]`, `no_alloc`, `constant_time`
- [Declarations in English](correctness/decl.md): `@decl`, adjectives, `sigc decl`

## Compile time

- [Compile time](comptime/comptime.md): `const`, folding, `@comptime`, `@eval`
- [Metaprogramming](comptime/metaprogramming.md): `@ast`, reflection
- [Derive and generators](comptime/derive.md): `derive[G]`, name splicing, `@make_store`
- [Syntax extensions](comptime/syntax.md): `syntax` forms, captures, hygiene
- [Compile-time context](comptime/ctx.md): `@ctx[]`: target, debug, link facts

## C and machine code

- [C interop](interop/c-interop.md): `foreign`, `internc`, header imports
- [ABI](interop/abi.md): registers, aggregates, closures, C compatibility
- [Assembly](interop/assembly.md): `@asm` and `@sigil` bodies
- [Attributes](interop/attributes.md): `#[foreign]`, `#[packed]`, and the rest

## Toolchain

- [Projects and builds](toolchain/build.md): `SIGMA.toml`, `build.sig`, `sigc build`
- [Testing](toolchain/testing.md): `sigc test`, expectation comments, `@test`
- [Style](toolchain/style.md): names, layout, `sigc fmt`, `sigc nit`
- [Diagnostics](toolchain/diagnostics.md): code families, traps, `sigc explain`
- [Zork declarations](toolchain/zork.md): user-defined messages
- [Compilation model](toolchain/pipeline.md): stages, flags, sigIL
- [Targets](toolchain/targets.md): triples, ABIs, freestanding GBA

## Standard library

- [Overview](std/overview.md): modules by purpose, and conventions
- [Input and output](std/io.md): `std::io`
- [Formatting](std/fmt.md): `std::fmt`
- [Text](std/strings.md): `std::core::strings`, `std::collections::text`
- [Regular expressions and diffs](std/regex-diff.md): `std::text::regex`, `std::text::diff`
- [Collections](std/collections.md): `std::collections`
- [Core utilities](std/core.md): `option`, `result`, `order`, `math`
- [Allocation](std/alloc.md): `std::alloc`
- [File system](std/fs.md): `std::fs`
- [Processes](std/process.md): `std::process`
- [Time](std/time.md): `std::time`
- [Numbers and identifiers](std/num.md): `prng`, `bigint`, `uuid`
- [Data formats](std/encoding.md): JSON, TOML, YAML, XML, INI, CSV
- [Compression](std/comp.md): `std::comp`
- [Cryptography](std/crypto.md): `std::crypto`
- [Networking](std/net.md): `std::net`
- [HTTP](std/http.md): `std::http`
- [Concurrency](std/concurrency.md): `std::thread`, `std::sync`, tasks
- [Key-value store](std/kv.md): `std::db::kv`
- [Scripts](std/script.md): `std::script`
- [Testing and building](std/test-build.md): `std::test`, `std::build`
- [Terminal](std/term.md): `term`

## About

- [Design notes](about/design.md): the reasons for the principal design decisions
- [Implemented and planned](about/planned.md): features that the current compiler does not accept

## Notation

| Notation | Meaning |
|---|---|
| `[a, b]` | arguments or parameters, always bracketed |
| `T!E` | `Result[T, E]`: a value or an error |
| `?T` | `T \| null`: a value or nothing |
| `iN`, `uN` | an integer of exactly `N` bits |
| `S004`, `R010` | a compile error, a runtime trap; `sig explain S004` describes it |

A **Lowering** note describes the machine-level form of a construct. It is not required for
the use of the construct. Allocation occurs only where it is stated.
