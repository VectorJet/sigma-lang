# The Sigma language reference

Sigma is a systems language with explicit memory, checked arithmetic, and a
small runtime. This reference states each rule once. Every runnable example is
a test: the gate compiles it, runs it, and compares its output and exit status
with the page.

Use <kbd>Ctrl</kbd>+<kbd>K</kbd> to search. Use **Run** on an example to
run it in your browser: the page boots Linux under unkernel (WebAssembly) and
executes the example compiled for aarch64.

## Getting started

- [Worked examples](examples.md): complete programs: search, sort, ring buffer
- [Programs](program.md): files, `main`, exit status, output
- [Hooks and timelines](timeline.md): `before[main]`, `after[main]`, `timeline`
- [Lexical structure](lexical.md): encoding, comments, identifiers, literals
- [Grammar](grammar.md): the accepted syntax in compact EBNF
- [Keywords](keywords.md): reserved words, contextual words, type names
- [Style](style.md): names, layout, `sigc fmt`, `sigc nit`

## Language fundamentals

- [Values and types](values.md): numbers, text, arrays, tuples, casts
- [Type construction](types.md): pointers, arrays, tuples, functions, aliases
- [Assignability](assignability.md): equality, widening, subtyping, conversions
- [Builtins](builtins.md): `len`, `sizeof`, `@typeInfo`, `@fits`, `addr`
- [Bindings](bindings.md): `expr`, `mut`, `set`, compound assignment
- [Scopes](scopes.md): blocks, globals, shadowing, lifetimes
- [Expressions](expressions.md): value categories, order, places, calls
- [Operators](operators.md): precedence, checked arithmetic, short-circuit
- [Control flow](control-flow.md): `if`, `limit`, `over`, `guard`
- [Patterns](patterns.md): constants, ranges, alternatives, tuples, types
- [Functions](functions.md): signatures, returns, recursion, purity
- [Modules](modules.md): `use`, library modules, separate compilation
- [Visibility](visibility.md): `export`, `private`, module interfaces

## Language common

- [Integers](integers.md): widths, literals, checked and wrapping arithmetic
- [Floats](floats.md): `f32`, `f64`, `complex`, IEEE rules
- [Text](text.md): `str`, `char`, slices, f-strings
- [Casting](casting.md): `as`, widening, narrowing checks, pointer casts
- [Arrays](arrays.md): fixed storage, indexing, bounds
- [SIMD](simd.md): `simd[T, N]`, masks, load and store
- [Slices](slices.md): views, ranges, `mut slice`
- [Pointers](pointers.md): `ptr`, `rawptr`, `voidptr`, address and deref
- [Unions and optionals](unions.md): `T | U`, `T | null`, `?T`
- [Stores and enums](stores.md): records, fields, ops, variants
- [Enums](enums.md): discriminants, backing width, payloads, comparison
- [Data layout](layout.md): field order, union stores, bitfields, enum backing
- [Mathematical types](math.md): `vector`, `matrix`, `tensor`, `complex`
- [Errors](errors.md): `errset`, `T!E`, `?`, `match`
- [Error recovery](error-recovery.md): `catch`, inferred error sets
- [Zork declarations](zork.md): `@zork` codes, raises, runtime reports
- [Defer](defer.md): `defer`, `errdefer`, reverse order
- [Contracts and refinements](contracts.md): predicates, refined types
- [Declarations in English](decl.md): `@decl`, adjectives, `sigc decl`
- [Effects](effects.md): `pure`, `readonly`, `effect`, `defaults`
- [Resource profiles](profiles.md): `@profile[...]`, `no_alloc`, `constant_time`
- [Attributes](attributes.md): `#[foreign]`, `#[unsafe_ffi]`, and the rest
- [C interop](c-interop.md): `foreign`, `internc`, header imports
- [I/O](io.md): `io::print`, `io::println`, descriptors, buffering
- [Strings](strings.md): `std::core::strings`, search, trim, parse
- [Collections](collections.md): vectors, maps, sets, trees, text builders

## Generic programming

- [Function values](function-values.md): `func[...]`, indirect calls
- [Closures](closures.md): capture modes, escape rules
- [Generics](generics.md): type parameters, bounds, monomorphization
- [Meta-types](meta.md): `typeof`, families, `@typeInfo`
- [Interfaces](interfaces.md): runtime dispatch, op tables, `store[I]`
- [Metaprogramming](metaprogramming.md): `@comptime`, `@ast`, reflection
- [Derive and generators](derive.md): `derive[G]`, name splicing, `@make_store`
- [Syntax extensions](syntax.md): `syntax` forms, captures, hygiene
- [Compile time](comptime.md): `const`, folds, `@typeInfo`
- [Compile-time blocks](comptime-blocks.md): `@comptime`, loops, `@fits`

## Memory and runtime

- [Memory](memory.md): arrays, slices, pointers, provenance
- [Ownership](ownership.md): `own`, moves, `take`, `swap`
- [Regions](regions.md): arena stores, whole-region release
- [The unsafe boundary](unsafe.md): `@unsafe`, `bitcast`, `view`, volatile
- [Allocation](allocation.md): heap, arenas, `std::alloc`
- [Concurrency](concurrency.md): threads, tasks, sync, atomics

## Build and toolchain

- [Projects and builds](build.md): `SIGMA.toml`, `build.sig`, `sigc build`
- [Compile-time context](ctx.md): `@ctx[]`: target, pointers, debug, link facts
- [Compilation model](pipeline.md): stages, flags, sigIL
- [Targets](targets.md): triples, ABIs, freestanding GBA
- [ABI](abi.md): registers, aggregates, closures, C compatibility
- [Assembly](assembly.md): `@asm` and `@sigil` bodies
- [Testing](testing.md): `sigc test`, expectation comments, `std::test`
- [Diagnostics](diagnostics.md): Zork, code families, traps

## Design

- [Design notes](design.md): why the rules are what they are
- [Implemented and planned](planned.md): what the current compiler does not take

## Conventions

| Notation | Meaning |
|---|---|
| `[a, b]` | Arguments or parameters, always bracketed |
| `T!E` | `Result[T, E]`: a value or an error |
| `iN`, `uN` | An integer of exactly `N` bits |
| `!` in prose | Not allowed, or an error |
| Block output | Exact standard output, then the exit status |

Constructs that lower to a call, a trap, or a compare say so in a **Lowering**
note. Nothing allocates unless the text says it does.
