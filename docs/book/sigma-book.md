<p align="center"><img src="assets/cover.svg" width="360" alt="The Sigma Programming Language"></p>

# The Sigma Programming Language

## A Complete Specification of Types, Semantics, and the Self-Hosting Compiler

---

**Edition PRE-1-0** (describes `sigc` 0.1)

This book is the formal specification of the Sigma programming language. It
describes the type system, expression and statement semantics, the module and
package model, compile-time execution, the standard library, and the internal
architecture of the compiler, from the source text to the final binary.

---

## Preface

Sigma is a general-purpose, compiled programming language with an emphasis
on mathematical and scientific computing. Programs compile to native code
and link against a small runtime library (Chapter 31); there is no garbage
collector. Safety checks are performed at compile time where the compiler
can prove them, and at run time otherwise.

The first Sigma compiler was a hand-written x86-64 assembly program of
roughly thirty thousand lines. That program is now a frozen seed: it builds
a minimal Sigma compiler, which builds `sigc`, the compiler written in
Sigma that this book describes (Chapter 32).

This book specifies the language and toolchain as they ship: the type
hierarchy, the semantics of every construct, the memory model, the
standard library, and the architecture of the compiler from source text to
binary. Designs that are planned but not yet implemented are collected in
Appendix D; the main text describes only what is implemented.

### How this book is organized

The book is divided into six parts.

Part I, *Foundations*, establishes the type hierarchy, the rules for
constructing and comparing types, the compile-time and runtime value models,
and the memory layout and ABI.

Part II, *Expressions and Statements*, defines expressions and operators,
numeric conversions, assignment, places (l-values), statements and control
flow, and the calling model.

Part III, *Types in Depth*, returns to the type system with the full treatment
of unions, function types, stores, mutability and operations, and type
inference and generics.

Part IV, *Program Structure*, covers modules and namespaces, scope and name
lookups, visibility and exports, compile-time execution, meta-programming,
diagnostics, and projects and builds.

Part V, *The Standard Library and Interoperability*, describes the standard
library, the C ABI and foreign function interface, and the debugging,
profiling, and tooling ecosystem.

Part VI, *Implementation*, documents the compilation pipeline, the sigIL
intermediate representation, the architecture-specific backends, the runtime
library, and the bootstrapping and self-hosting path.

Four appendices close the book: a consolidated reference of error and
warning codes, a list of reserved words, a glossary of terms, and the
planned features.

### Conventions

Sigma source and intermediate-language examples appear in code blocks.
Diagnostics appear in the form produced by the compiler's diagnostic system,
Zork, with a phase banner, an error or warning code, and a location.
Error codes are namespaced by phase: `P` for parser errors, `S` for semantic
errors, `C` for codegen errors, `D` for driver and module-splicer errors,
`L` for lexical errors, `R` for runtime errors, `K` for linker errors, `N`
for lints, `E` for fatal internal compiler errors, and `W` for warnings
(`H` is reserved for the planned package manager).
Throughout the book, a reference of the form "S012" or "W005" points to the
consolidated code tables in Appendix A.

The word "specification" is used in its ordinary sense: the rules stated here
are normative. Where the main text mentions a feature that is not yet
implemented, it says so and points to Appendix D, where the design is
described.

---

## Table of Contents

**Part I — Foundations**

1. The Type Hierarchy
2. Type Construction
3. Type Equality and Assignability
4. Values, Evaluation, and Literals
5. Memory Model, Layout, and the ABI

**Part II — Expressions and Statements**

6. Expressions and Operators
7. Numeric Conversions
8. Assignment Semantics
9. Places (L-values)
10. Statements and Control Flow
11. Calls

**Part III — Types in Depth**

12. Unions and Nullability
13. Function Types
14. Stores and Store Instances
15. Mutability and Operations
16. Type Inference and Generics
17. Contracts and Static Verification

**Part IV — Program Structure**

18. Modules and Namespaces
19. Scope and Name Lookups
20. Visibility and Export Controls
21. Compile-Time Execution
22. Meta-Programming
23. Error Handling and the Zork Protocol
24. Projects and Builds

**Part V — The Standard Library and Interoperability**

25. The Standard Library
26. C ABI and Foreign Function Interface
27. Debugging, Profiling, and Tooling

**Part VI — Implementation**

28. The Compilation Pipeline and Compiler Frontend
29. sigIL: The Intermediate Language
30. Architecture-Specific Backends
31. The Runtime Library
32. Bootstrapping and Self-Hosting

**Appendices**

A. Error and Warning Codes
B. Reserved Words
C. Glossary
D. Planned Features

# Part I — Foundations

# Chapter 1: The Type Hierarchy

Sigma organizes types as a hierarchy: concrete memory layouts sit beneath
broader meta-types. Every type is an instantiation of a concrete layout, a
composition of smaller types, or a compile-time constraint attached to a
value. This chapter defines the hierarchy. Chapter 2 describes how individual types
are constructed, and Chapter 3 defines how types are compared.

> **Day-one types.** The full hierarchy below is reference material. To
> read and write ordinary Sigma code you need only these:
>
> | Type | Use it for | Example |
> |---|---|---|
> | `i64`, `u8`, … `iN` / `uN` | Integers of any width | `expr n: i64 = 42;` |
> | `f64` | Floating-point numbers | `expr x: f64 = 3.14;` |
> | `bool` | Conditions and comparison results | `expr ok: bool = n > 0;` |
> | `str` | Text | `expr name: str = "sigma";` |
> | `array[T, N]` | Fixed-size collections | `expr xs: array[i64, 4];` |
> | `ptr[T]` / `ptr[T][N]` | Checked pointers to one / N items | `expr p: ptr[i64] = addr[n];` |
> | `store` | Records with fields and ops | `store point { x: i64; y: i64; }` |
> | `func[P...] return[R]` | Function values | `expr f: func[i64] return[i64] = addr[double];` |
> | `T!E`, `Option[T]` | Results that can fail or be absent | `return[Config!IOError]` |
>
> Everything else (meta-types, refinements, `rawptr`, `vector`/`matrix`/
> `tensor`, closures) can wait until a program needs it.

## 1.1 Meta-types

The type system is organized around meta-types rather than treating every
keyword type as an independent root. A meta-type is a classification: it
groups the concrete types that share a family of operations and a common
purpose. `num`, for example, is the meta-type for numeric types; `typeof int`,
`typeof float`, and `typeof complex` all resolve to `num`, and future
scientific number types belong under it as well.

Types therefore have types. Keywords are not only names for concrete types;
they participate in a higher-level classification system. The full set of
meta-type families is:

| Meta-type | Concrete members | Purpose |
|---|---|---|
| `num` | `int` (arbitrary-width), `float`, `complex` | Numeric computation |
| `word` | `str`, `cstr`, `char` | Text and character data |
| `logical` | `bool`, logical operators | Boolean values and operations |
| `array` | `array[T, D...]`, `tuple[T1, T2, ...]` | Fixed-size collections |
| `container` | `array[T, D...]` | Uniform indexed collections (plain storage) |
| `mathematical` | `vector`, `matrix`, `tensor` | Mathematical objects with invariants (zero-cost array wrappers) |
| `aggregate` | `structype`, `optype` (stores) | Structured records with fields and behavior |
| `callable` | `func`, `closure`, `pred`, `op` | Invocable entities |
| `ptr` | `ptr[T][N]`, `own ptr[T][N]`, `rawptr[T]`, `voidptr` | Pointers (nullable is `ptr[T] \| null`; `own` marks the unique owner of a heap block, Section 5.10) |
| `union` | `T1 \| T2 \| ...` | Sum types and nullability |
| `variable` | `expr`, `mut`, `const` | Bindings and storage |

Two more keywords govern the type graph itself rather than any family of
values: `any`, the top type, and `void`, the bottom type (Section 1.9).

The hierarchy determines assignability
(Chapter 3): a concrete type is a subtype of its meta-type, and a meta-type
may appear wherever one of its members is expected, provided the compiler can
treat the meta-type as a category rather than a representation.

## 1.2 Meta-type semantics

Three rules define how meta-types behave.

1. Concrete types are subtypes of their meta-types. `int` is a subtype of
   `num`, and so are `float` and `complex`.
2. Meta-types are valid types themselves. A declaration such as `return num`
   tells the compiler to accept any value belonging to one of `num`'s
   subtypes: `int`, `float`, `complex`, and future numeric subtypes. The
   compiler uses `num` as the category relation during checking, not as a
   concrete numeric representation, because `num` itself is never a value a
   program produces at runtime. Concretely:
   - a parameter typed by a meta-type is an implicit generic parameter
     bounded by it: `func f[x: num]` means `func f[T: num][x: T]`, one
     instance per argument type (Chapter 16);
   - `return[num]` is deduced from the body: the first value returned fixes
     the concrete return type of each instance, and a later return of
     another type is S047;
   - `expr x: num = v` constrains rather than declares: `x` takes `v`'s
     concrete type, which must belong to `num`.
3. Meta-types are not concrete, so they cannot be instantiated. There is no
   such thing as a `num` slot in memory; there is a `u64` slot, an `f64`
   slot, and so on. A meta-type where storage or a signature needs a
   concrete type — a store field, an array or slice element, a pointee, an
   `as` target, an explicit type argument, a meta-typed binding without an
   initializer, or any binding or parameter declared bare `callable` — is
   S086.

The same pattern repeats across every family. `word` accepts `str`, `char`,
and `cstr`; `container` accepts `array` and every mathematical type;
`mathematical` (a sub-family of `container`) accepts `vector`, `matrix`,
and `tensor`; `aggregate` accepts any store; `callable` accepts
functions, closures, predicates, and operations. `array` (the meta-type)
accepts `array[T, D...]` and `tuple`.

### 1.2.1 The typeof ladder

The `typeof` ladder maps types to their classification, one step at a
time:

```sigma
typeof i64          // num   — i64 is a concrete numeric type
typeof int          // num
typeof str          // word
typeof num          // meta  — num is itself a category, not a value type
typeof (typeof i64) // meta  — asking about the classifier's own type
```

This gives three levels:

```
value type        int      — a slot holds an integer value
    │
    ▼
meta-type         num      — a slot accepts any member of the numeric
    │                        family (int, float, complex, ...)
    ▼
meta              meta     — describes categories in the type system
```

A type and a type category are not the same thing, and the ladder makes
that explicit in reflection: `typeof i64` answers "what family does this
value type belong to?", while `typeof (typeof i64)` answers "what is the
type of the classifier itself?".

Concretely:

- `expr x: int` — x contains an integer value.
- `T: num` — T accepts any member of the numeric family.
- `meta` — describes categories in the type system.

The ladder is also the mechanism for generic constraints:

```sigma
func sum[T: num][x: T, y: T] return[T] { ... }
```

means "T must be a member of the numeric family", replacing a pile of
special cases with the category relation itself.

Reflection through `typeof` stays compile-time. Navigating the ladder is
navigation of the compiler's type graph during semantic analysis; no
runtime type objects are carried anywhere, and the ladder erases before
codegen. The compiler understands structure without runtime overhead.

## 1.3 Absolute primitives

At the bottom of the system, outside any meta-type family, sit the absolute
primitives `byte` and `bit`. These are raw hardware units. They have no
higher classification, because everything else at the hardware level is
ultimately built from bits and bytes.

```
byte   — 8-bit raw memory unit
bit    — single bit
```

Neither belongs to `num`, `word`, `logical`, `container`, `array`, or `ptr`.
`byte` is the raw memory unit used for buffers and byte-level access; it is
not in the `word` family, which is reserved for text.
`bit` is a primitive type: it can appear as a
variable type annotation (for example `expr b: bit = 1`), and it can appear
in typed fields, including packed structs and bitfields.

### 1.3.1 `bit`, `bool`, and `u1`: three distinct types

Sigma keeps three types that deal with single-bit values, and they are
not interchangeable:

| Type | Family | Value domain | Arithmetic | Bitwise ops | Logical ops |
|---|---|---|---|---|---|
| `bit` | absolute primitive (outside `num`) | raw 0/1 hardware unit | no | yes (`&`, `\|`, `^^`, `~`) | no |
| `bool` | `logical` meta-type | `true` / `false` | no | no | yes (`&&`, `\|\|`, `!`) |
| `u1` | `int` under `num` | unsigned integers `{0, 1}` | yes (checked) | yes | no |

All three support `==` and `!=`. The split follows one principle:
**`bit` is to `u1` what `byte` is to `u8`.** `bit` and `byte` are raw
storage (flags, reserved bits, buffer contents) that you mask and test but
never do arithmetic on. `u1` and `u8` are numbers. `bool` is a truth value,
not a number, so `true` and `1` are never interchangeable.

Choosing between them:

- A flag or reserved bit in a hardware register or packed header: `bit`.
- A one-bit field that holds a count or an index: `u1`.
- A condition, the result of a comparison, a branch decision: `bool`.

Rules:
- `u1` and `bool` require explicit conversion: `as[bool]` converts a `u1`
  to `bool` (0 to false, 1 to true); `as[u1]` converts a `bool` to `u1`
  (false to 0, true to 1).
- `bit` and `u1` occupy the same physical storage (1 bit in a packed
  context) but `bit` is a raw hardware unit with no arithmetic semantics.
  They are separate types requiring explicit conversion.
- `bit` is not under `num` and does not participate in widening rules.
- Logical operators (`&&`, `||`, `!`) require `bool` operands. Applying
  them to `u1` requires an explicit `as[bool]` first.

## 1.4 The `num` family

The `num` scope rule is strict: `num` contains only hardware-representable
numeric types. Non-hardware or multi-part mathematical structures belong
elsewhere.

```
num
 ├── int          — arbitrary-width integers: int[signed, width]
 ├── float        — floating-point numbers (f32, f64, ...)
 └── complex      — hardware/scalar complex numbers
```

The integer family is unified. There is no `smallint`/`bigint` split. The
type constructor `int[signed, width]` accepts any positive compile-time
integer width, and the compiler handles the physical representation
automatically: native registers for narrow widths, multi-limb stack
structures for widths exceeding the target's native register size.

Common widths have sugar forms: `i8`, `u8`, `i16`, `u16`, `i32`, `u32`,
`i64` (the default `int`), `u64`, `i128`, `u128`. Arbitrary widths use the
bracketed constructor: `u[13]`, `i[256]`, `u[1000]`. The canonical form is
`int[signed=S, width=N]`, where `N` is any positive `CTV_Int`.

```
int
 ├── Signed:   i8, i16, i32, i64 (default), i128, i[N] for any N
 └── Unsigned: u8, u16, u32, u64, u128, u[N] for any N
```

The compiler's arbitrary-precision integer arithmetic (Section 2.2.5.3)
handles exact arithmetic at compile
time for any width. There is **no language-level width ceiling**:
`u65535`, `u65536`, and computed widths such as `u[2^1000]` are all
ordinary types. A type system bounded by a finite ceiling (for example, a
65,535-bit cap) offers only a slice of Sigma's continuous integer family.
Resource limits belong to the user's machine, not to the language. If the
compiler cannot represent or lower a width with the memory available, it
stops with diagnostic S039 (integer width exceeds available compiler
resources), naming the type and the width. It never crashes, and it never
rounds a width down or truncates a value.

Unsuffixed integer literals default to `i64` at runtime. Compile-time
constant folding is unlimited: `2^1000` folds to an exact CTV regardless of
the target runtime width, and so does `2^100000`.

Two mathematical types are not members of `num`. `rational` is a
composite type, a generic store (`store rational[T: int] { n: T; d: T; }`),
not a primitive. `irrational` is a symbolic property inside compile-time `sym`
space; runtime floats are IEEE approximations, so irrationality is not
modeled as a runtime primitive.

Refinement contracts such as `prime`, `even`, and `positive` apply uniformly
to integers of any width, because they are predicates on mathematical
values and do not depend on physical storage. Refinements themselves are
defined in Chapter 2.

## 1.5 The `logical` family

`logical` is the meta-type for boolean and logical-operation types. `bool`
is its concrete subtype; the logical operators are members of the family as
well, and they produce `bool` results.

```
logical
 ├── bool        — concrete boolean type (values: true / false)
 ├── and
 ├── or
 ├── nor
 ├── xor
 └── ... other logical operations
```

Both keyword and symbol forms are valid for the logical operators:

| Keyword | Symbol |
|---|---|
| `and` | `&&` |
| `or` | `\|\|` |
| `xor` | `^^` |
| `nor` | (reserved, symbol to be decided) |
| `not` | `!` |

`^` is exponentiation, so bitwise XOR gets its own symbol, `^^`, for both
the integer (bitwise) and boolean (logical) operations. This prevents a
single symbol from silently meaning two different operations.

## 1.6 The `word` family

`word` is the meta-type for text and character types. It divides into
concrete layout subtypes and compile-time refinement contracts.

```
word
 ├── Concrete Layouts
 │    ├── str          — fat pointer { data: rawptr[u8], len: u64 } (default string)
 │    ├── cstr         — thin pointer rawptr[u8] (null-terminated C-interop string)
 │    └── char         — u32 Unicode scalar value (concrete value type)
 └── Refinements (Compile-Time Contracts)
      ├── ascii        — all codepoints in 0..127 (applies to str, cstr, char)
      ├── utf8_valid   — guaranteed well-formed UTF-8
      ├── empty / nonempty — length invariants
      └── printable    — contains no control characters
```

`str` is the default string: a fat pointer `{ data: rawptr[u8], len: u64 }`,
length-delimited, so length operations are O(1) and no `\0` scanning is
needed. `cstr` is the null-terminated thin pointer `rawptr[u8]`, kept for C FFI and
OS syscall interop. `char` is a concrete `u32` value type representing a
Unicode scalar value; it is a value, not a pointer. `byte` remains strictly
outside `word` as a raw hardware memory unit.

Refinements attach compile-time invariants without altering memory layout:
`ascii` proves all codepoints lie in `0..127`; `utf8_valid` guarantees a
well-formed UTF-8 byte stream; `empty` and `nonempty` constrain string
length; `printable` rules out control characters. String literals infer the
narrowest matching refinement automatically: `"hello"` infers `ascii`.
Assigning a dynamic runtime value to a refined slot requires an explicit
boundary check, for example guarding with `if[str.is_ascii[s]]` before the
assignment; unguarded assignments are rejected or demoted by the compiler.
`char` is strictly a Unicode scalar: raw bytes must use `byte` (raw storage)
or `u8` (a byte used as a number). A byte literal `b't'` is a `u8`, since it
is normally compared or computed with.

## 1.7 Container, array, and aggregate meta-types

Container types, array types, and aggregate (store) types are kept
strictly separate. This avoids forcing vector types into the store
namespace, which would require artificial fields such as `len`.

`array` is the meta-type for fixed-size collections:

```
array
 ├── array[T, N]         — homogeneous collection: same element type
 └── tuple[T1, T2, ...]  — heterogeneous fixed collection: each element may
                           have a different type
```

A tuple is a safe immutable array of types, forced into the array
meta-type rather than being a separate collection concept. Its value and
element types are calculated entirely at compile time (comptime):
`const t = (42, "hello", 3.14);` produces `tuple[i64, str, f64]`, known to
the compiler together with the length of every element's offset. Tuples
are immutable by default; the `mut` keyword opts in to element mutation,
while the shape stays fixed because it is part of the type.

Tuple mutation versus pointee mutation are separate properties. For
`mut tuple[ptr[int], ptr[int]]`, `mut` permits changing which pointers sit
in the tuple's slots; mutating data through those pointers is governed by
the pointer's own mutability, not the tuple's.

`container` is the meta-type for uniform indexed storage:

```
container
 ├── array[T, D1, D2, ...] — plain ND storage, no implied mathematics
 └── mathematical          — vector, matrix, tensor
```

The mathematical meta-family (`vector`, `matrix`, `tensor`) layers
invariants on top of array layout as zero-cost wrappers; it is a
sub-family of `container`, so a `T: container` generic indexes all of
them, while `T: mathematical` admits only the wrappers. Containers are
intrinsic, uniformly indexed, and independent of stores, so that indexing
primitives never mix with record and object semantics. Their construction
is specified in Chapter 2.

`aggregate` (historically `storetypes`) is the meta-type for structured
memory definitions introduced with `store`. Its concrete classification
depends on whether operations are declared within the store:

```
aggregate (storetypes)
 ├── structype    — fields only (no ops)
 └── optype       — fields + op declarations / dispatch
```

When a store has only field declarations, `typeof storename` resolves
to `structype`; when it declares operations, it resolves to `optype`. Stores
and their instances are specified in Chapter 14.

## 1.8 The `callable` and `union` meta-types

`callable` is the unified meta-type for every invokable construct:

```
callable
 ├── func         — thin function pointers (potentially pure, generic return)
 ├── closure      — environment-bearing callables (capture list explicit)
 ├── pred         — predicates (pure, returns bool)
 └── op           — operations and store ops (impure, side-effect oriented)
```

Purity is an attribute of a callable, not a separate branch of the hierarchy:
`pred` is the pure subcategory returning `bool`, `func` is the potentially
pure subcategory with generic return types, and `op` is the impure,
side-effect-oriented subcategory. `callable` itself is strictly a
compile-time classification, not a concrete runtime type. You cannot declare
a variable as bare `callable`; concrete signatures are always required for
bindings and parameters. A `store` itself is not callable, but the `op`s
declared inside it are, which is exactly why an `optype` store brings the
`callable` subcategory to the aggregate. The full treatment of callable
types is Chapter 13.

Closures are a distinct callable category: `closure[P...] return[R]` is a
fat `{ code, env }` pair, structurally incompatible with thin `func`
pointers. The capture list is explicit at the source level, and the
lifetime/ownership consequence is statically knowable. Conversion from
closure to `func` is forbidden unless the closure has zero captures and
the conversion is explicit.

`union` is the top-level meta-type constructor for sum types (tagged
unions):

```
union
 ├── Multi-type sum variants (e.g. str | int, int | float | complex)
 └── Nullable unions (T | null — the "optional" pattern)
```

Variants such as `str | int` carry no absence semantics: they represent a
value that is concretely one of several types, with a runtime discriminant
tag identifying the active variant. `optional` is not an independent
meta-type; it is a convenience label for any union with a `null` branch
(`T | null`). Future syntax may provide `?T` as sugar for `T | null`.
Unions are specified in full in Chapter 12.

## 1.9 Top and bottom types

`any` and `void` do not belong inside any value-space meta-type. They
represent the structural bounds of the type graph itself:

```
Top Type:    any    — unrestrained, explicit escape hatch from static checks
Bottom Type: void   — represents "no value"
```

`any` is the universal supertype, an escape hatch from static type checking
when one is explicitly needed. Its cost is fixed and visible: an `any`
value is a 16-byte pair `{ type_id: u64, addr: rawptr[u8] }`, a
compile-time type identifier plus the address of the value it describes
(Section 5.3). Making an `any` never allocates or copies; it points at
storage that already exists, so the usual escape rules apply to it. `void` represents the complete absence of a
value, as in procedures with no return value. Both are kept as primitive
reserved keywords governing the type graph, sitting outside the normal
value-space meta-types.

# Chapter 2: Type Construction

A type constructor is a compile-time function that takes zero or more type
arguments (and possibly compile-time value arguments) and produces a type.
Type constructors are not first-class values; they exist purely at compile
time to build the type graph. This chapter defines the built-in constructors,
the user-defined constructors, and the rules for writing type expressions.

## 2.1 Constructor syntax

```
<constructor_name>[<type_args...>][<value_args...>]
```

Two properties follow from the syntax:

- Bracket-delimited: consistent with Sigma's syntax for parameters and type
  annotations.
- Positional: arguments are ordered, with optional named arguments reserved
  for future extensibility.

## 2.2 Built-in type constructors

### 2.2.1 The pointer meta-type

`pointer` is a meta type (Chapter 1) whose members replace a single
universal C-style pointer. All of them are first-class types. Every pointer
kind is one address word in the current compiler; the kind says how the
pointer is checked, not how it is represented. Pointer capability
categories keep Sigma's rule that the unsafe thing must be explicit:

```
pointer
├── ptr[T][N]           default safe typed pointer (checked)
│    └── own ptr[T][N]  unique owner of a heap block (Section 5.10)
├── rawptr[T]           C-style address pointer, contract-bearing
│    └── rawptr[cstr]
└── voidptr             opaque pointer, safe
```

#### `ptr[T][N]` — default safe typed pointer

- Arguments: one type `T`, the pointee type, and an optional extent `N`.
- Produces: a checked typed pointer. Every `ptr` is one machine word; it
  carries no runtime metadata.
- The compiler accepts the extent brackets but does not retain or enforce
  `N`: `ptr[u8]`, `ptr[u8][4]` and `ptr[u8][8]` are the same type.
  Pointer indexing (`p[i]`) is not bounds-checked at run time; array and
  slice indexing carry the bounds checks.
- Aliases:
  - `*T` is sugar for `ptr[T]` in type positions only (declarations and
    annotations). `*i32` means `ptr[i32]`: the safe pointer, never the C
    model (that is `rawptr`).
  - The sugar nests to any depth: `**T` is `ptr[ptr[T]]`, `***T` is
    `ptr[ptr[ptr[T]]]`, and so on. Indirection depth is not limited.

The pointee slot accepts other meta or concrete types: `ptr[num]` points to
any numeric type, `ptr[word]` to any word or string type, `ptr[bool]` to a
boolean, and so on. `ptr` is a meta-type constructor, not a concrete type
on its own.

#### Pointer representation is thin

Every pointer kind is represented by one address-sized machine word on the
current targets; no fat-pointer layout is emitted. The pointer kind is a
type-level classification; the value carries only the address.

All pointer kinds are first-class types: they can appear anywhere a type
is expected, in generics, stores, parameters, and returns, subject to the
equality and subtyping rules of Chapter 3.

#### Pointer representation is not configurable

The compiler has no pointer-layout options: there are no `-C pointer-thin`
or `-C pointer-fat` flags. Every pointer is thin, as described above, and
the source language is unchanged by representation.

`-C unsafe-pointers` is a checking option, not a layout option. It makes
every function an unsafe context, relaxing the capability rules that
otherwise require `@unsafe` for raw pointers and similar operations:

```bash
sigc -C unsafe-pointers main.sig
```

It does not change any layout and does not disable array or slice bounds
checks. Like every unsafe feature in Sigma, it is visible in the build
configuration, never silently default. The flag is a single-compilation
option and can also be set in `SIGMA.toml` for a whole project, matching
how `-C bounds-check` (Section 27.5.1) and `-C unsafe-union-cast`
(Section 12.6) are used elsewhere in this book.

#### `rawptr[T]` — the C model, contract-bearing

`rawptr` says "I need exactly the C model": FFI, syscalls, memory-mapped
hardware, and existing C libraries. It is a thin address-only pointer; the
compiler loses pointee typing across it, which makes it noisy in
diagnostics by design.

A `rawptr` is not "unsafe because the compiler knows nothing". It is unsafe
because the programmer supplies lower-level facts instead. The current
compiler accepts a single type argument, `rawptr[T]`; it does not accept a
second, extent argument. The readable region and termination rules are the
programmer's contract, argued at the use site and in `@unsafe` code.

#### `voidptr` — opaque, safe

`voidptr` is Sigma's replacement for `void *`: an opaque address that can
be stored and passed but never dereferenced directly. Conversion back to a
typed pointer is explicit and checked:

```sigma
expr p: voidptr = ...;
expr q: ptr[int][1] = p as ptr[int][1];   // explicit, checked conversion
```

There is no silent cast path from `voidptr` to `ptr[T][N]`; the checked
`as` conversion is the only route.

#### Null pointers: `ptr[T] | null`

The explicit absence type is `ptr[T] | null`, and `null` (the language's
single absence value, Section 4.4.6) is the only way to write the null
address:

```sigma
expr p: ptr[int] | null = null;   // nullable: may be absent
expr q: ptr[int] = addr[x];       // non-null by construction
```

`ptr[T] | null` costs nothing extra: address `0` encodes `null`, so the
slot is the size of the pointer itself (Section 12.3). Being a union it is
not itself dereferenceable: `deref[]` needs a pointer (S006), so the value
is first extracted as a `ptr[T]`, with an `as` conversion or with a `match`
whose non-null arm binds the pointer. Comparing a `ptr[T] | null` with
`null` is S004; the `== null` / `!= null` test is written on a plain
`ptr[T]`, which the compiler also lets hold `null` directly. A plain
pointer is therefore not a static non-null guarantee; prefer
`ptr[T] | null` whenever absence is possible. Only pointers from outside the type system (`rawptr`, foreign
code) carry a runtime null check.

#### Declaration versus usage

The `*` sugar applies to type declarations only: type annotations,
parameter types, and return types. Both `*T` and `&x` are resolved at
compile time: the compiler inspects what pointer kind the expression or
annotation denotes and elaborates it to the concrete member of the
`pointer` meta-type before any code is generated. Pointer usage has its own
operators:

| Purpose | Syntax | Notes |
|---|---|---|
| Declare pointer type | `*num`, `ptr[num][1]`, `rawptr[u8]` | Type annotation |
| Take address of a value | `&x` (sugar for `addr[x]`) or `addr[x]` | Produces a pointer |
| Typed dereference | `deref[ptr]` | Sized automatically to `sizeof(pointee_T)` |
| Explicit sized dereference | `deref[ptr, type]` | Overrides access width with a concrete `type` (W015) |

The legacy `qword[ptr]` spelling is gone: `qword` is not a builtin name, so
`qword[p]` is C020, an undefined name. Write `deref[p]`, or
`deref[p, i64]` for an explicit 8-byte access.

`&` is an address-of operator at the usage level, sugar for `addr[]`; both
forms are valid. `deref[]` is the unified, type-driven dereference operator,
specified in Chapter 6. This mirrors the boundary already present in Sigma:
`*` in a type position means "pointer to", while `&` at runtime means
"address of".

#### Nested pointers

For `ptr[ptr[num]]` (that is, `**num`), each pointer is a separate value
and the inner pointer's type is fully known at compile time. Both levels
have the same thin representation.

### 2.2.2 `array[T, D1, D2, ...]` — fixed-size array (plain storage)

- Arguments: one type `T` and one or more compile-time constant integers
  `D_i` (each >= 0).
- Produces: a contiguous multidimensional array of elements of type `T`, in
  row-major order (the rightmost dimension varies fastest).
- Layout: `sizeof(T) * product(D_i)` bytes.
- Semantics: none beyond storage and indexing. An `array[i32, 4]` is "a
  contiguous 1D collection of four i32 values"; an `array[f64, 4, 4]` is
  "a 4×4 grid of f64 values". No implied mathematics: whether an
  `array[f64, 4, 4]` holds a coordinate transform, a covariance matrix,
  a rotation matrix, or a random table of numbers is entirely outside the
  type system.
- Rank must be known at compile time; dynamic ranks are not supported.
- Indexing: `a[i][j]` or, equivalently, `a[i, j]`; `a[i]` alone is the
  row `array[T, D2, ...]`.
- Specializations: `array[u8, N]` is a byte buffer; `array[i64, N]` is a
  qword array.

#### `tuple[T1, T2, ...]` — heterogeneous fixed collection

A tuple is a safe immutable array of types. It lives in the same `array`
meta-family because it shares the essentials: fixed size, indexable, laid
out sequentially. What differs is that each slot has its own type:

```sigma
const t = (42, "hello", 3.14);
// t : tuple[i64, str, f64]

t[0]   // i64
t[1]   // str
t[2]   // f64
```

The index carries type information: the compiler knows the tuple's length,
every element type, and every element's offset at compile time.

- Comptime value: a tuple's value is calculated at compile time. Tuples
  participate in meta-programming directly — `const fields = (x, y, z);`
  evaluates during compilation — without needing a separate reflection
  system.
- Immutability by default. The `mut` keyword opts in to changing elements:
  `mut t: tuple[int, str];` allows `set t[0] = 10;`. The shape can never change;
  there is no `append`, because the shape is part of the type.
- Mutation is per-slot only. For `mut tuple[ptr[int], ptr[int]]`, `mut`
  permits swapping which pointers occupy the slots; mutating data through
  those pointers follows the pointee's own mutability, not the tuple's.
- Layout: sequential, `sum(sizeof(T_i))` plus standard alignment padding,
  identical to an equivalent store of the same fields.

### 2.2.3 Mathematical types: `vector`, `matrix`, `tensor`

`vector`, `matrix`, and `tensor` are mathematical types. `array` describes
only data layout; these types also define mathematical operations:

```sigma
array[i32, 4]        // four i32s in a row
vector[f64, 3]       // a 3-dimensional mathematical vector
matrix[f64, 4, 4]    // a mathematical matrix
tensor[f64, rank=2, dims=[3, 3]]   // a mathematical tensor object
```

The operations of a `vector[f64, 3]` are vector addition, scalar
multiplication, dot product, cross product where the dimension permits,
and norm. Its layout is that of `array[f64, 3]`.

The operators are: `+` and `-` between
two values of the same type, `*` and `/` by a scalar, `matrix * matrix`
when the inner dimensions agree, and `matrix * vector`. `vector * vector`
is not defined (S007): write `dot[v, w]` or `cross[v, w]`, so the code
says which product it means. `norm[v]` and `transpose[m]` complete the
set; elements are read with `v[i]` and `m[i, j]`.

`array[f64, 4, 4]` and `matrix[f64, 4, 4]` have the same layout but are
different types: only the second supports matrix operations, and neither
converts implicitly to the other.

#### Representation and variance

Mathematical types are zero-cost wrappers around arrays: same layout,
same size, same alignment, explicit conversion only. There is no implicit
conversion in either direction between `array[T, D...]` and its
mathematical counterpart; the conversion operators (`as`) state the intent:

```sigma
expr a: array[f64, 3] = ...;
expr v: vector[f64, 3] = a as vector[f64, 3];   // explicit
```

Variance behavior can be encoded as type arguments where needed, so a
tensor can carry its transformation law instead of assuming one:

```sigma
tensor[f64, rank=2, dims=[2, 3], variance=covariant]
```

Whether a given variance attribute is checked statically or enforced at
runtime depends on what can be proven at compile time, following the same
rule as refinements (Section 2.3.3): static proof where possible,
explicit runtime guard otherwise.

### 2.2.3a Machine vectors: `simd[T, N]` and `mask[N]`

`vector[T, D]` is a mathematical object; `simd[T, N]` is a machine
object: `N` independent lanes of `T` that one instruction processes
together. Its operations are lane-wise and include the ones mathematics
does not define, such as comparing two vectors lane by lane or picking
lanes with a mask.

```sigma
simd[f32, 8]       // 8 lanes of f32
simd[u8, 16]       // 16 lanes of u8
mask[8]            // 8 boolean lanes: the result of comparing two simd[_, 8]
```

- `T` is one of `i8 u8 i16 u16 i32 u32 i64 u64 f32 f64`; `N` is a
  compile-time constant from 1 to 4096. `N` is not tied to a register
  width: `simd[f32, 7]` is valid, and the compiler splits or pads it for
  the target (Section 29.15). Widths that match the target's registers
  give the best code.
- `simd[T, N]` has the layout of `array[T, N]`, and `mask[N]` that of
  `array[bool, N]`. They convert to and from those arrays, and `simd[T, N]`
  to and from `vector[T, N]`, only with `as`.
- Lanes are read with `v[i]` and written with `set v[i] = x` on a `mut`
  binding, like array elements.

**Operators.** Both operands have the same `simd` type, or one of them is
a scalar of the lane type, which applies to every lane:

| Operators | Lanes | Result |
|---|---|---|
| `+ - * /`, unary `-` | all | `simd[T, N]` |
| `%`, `+% -% *%`, `& \| ^^ ~`, `<< >>` | integer | `simd[T, N]` |
| `== != < <= > >=` | all | `mask[N]` |

Every lane follows the scalar rules of Chapter 6, including their traps:
integer `+ - *` trap with R010 if any lane overflows (`+% -% *%` wrap),
and integer `/` and `%` trap as the scalar operators do. A shift count is
taken modulo the lane width. Float comparisons are ordered, so a NaN lane
compares false except under `!=`.

`mask[N]` takes `& | ^^ ~` lane by lane.

**Builtins.**

```text
select[m, a, b]           // simd: lane i is a[i] where m[i], else b[i]
                          // (a or b may be a scalar of the lane type)
any[m]                    // bool: some lane of m is set
all[m]                    // bool: every lane of m is set
shuffle[a, b, [3, 4, 1]]  // simd[T, 3]: lanes picked from a then b
load[simd[T, N], xs, i]   // simd[T, N]: the N elements xs[i] .. xs[i + N - 1]
store[xs, i, v]           // writes v's lanes to xs[i] .. xs[i + N - 1]
sum_unordered[xs]         // T: the sum of an f32 / f64 array or slice, in any order
dot_unordered[xs, ys]     // T: the sum of xs[i] * ys[i], in any order
```

`shuffle` concatenates `a` and `b` (`a`'s lanes first) and takes one lane
per index; the indices are compile-time constants below `2N`, and the
result has as many lanes as indices.

`load` and `store` move a `simd` value to and from any offset of an
array or slice whose element type is the lane type; `i` need not be a
multiple of `N`. `store` needs a `mut` array or a `mut slice[T]`. Both
trap with R001 unless `i + N` is at most the length, a check the
compiler removes when it can prove it, as for indexing (Section 6.10).
A constant `i` into an array is checked at compile time (S007).

```sigma
func saxpy[a: f32, xs: slice[f32], ys: mut slice[f32]] {
    mut i: u64 = 0;
    limit[i + 8 <= len[xs]][i += 8] {
        store[ys, i, load[simd[f32, 8], xs, i] * a + load[simd[f32, 8], ys, i]];
    };
}
```

Floating-point addition is not associative, so the compiler adds a float
sum strictly in source order, one element after another, and cannot spread
it across SIMD lanes. `sum_unordered[xs]` gives up the order explicitly:
the elements of an `f32` or `f64` array or slice are added in whatever
order is fastest (partial sums in vector lanes, folded pairwise, the
elements left over added last). The result can differ from the in-order
sum in the last bits; it depends only on the values and the length, so
every target computes the same one. Integer sums have no such builtin (an
integer `+` traps on overflow in order, S007); wrapping sums (`+%`) are
vectorized as written.

`dot_unordered[xs, ys]` is the same for the products `xs[i] * ys[i]` of
two arrays or slices with one element type (`f32` or `f64`). Each product
is rounded before it is added (no fused multiply-add, which only some
targets have). Two arrays of different lengths are an error (S007); two
slices of different lengths trap with R001.

```sigma
func mean[xs: slice[f64]] return[f64] {
    return sum_unordered[xs] / len[xs] as f64;
}
```

```sigma
func clamp_add[a: simd[i32, 8], b: simd[i32, 8], hi: i32] return[simd[i32, 8]] {
    expr s = a +% b;
    return select[s > hi, hi, s];
}
```

### 2.2.4 `slice[T]` — the dynamic-length view

A slice is a pointer with known extent. It describes access, not
ownership: a slice always views storage owned by something else (a static
array, a store field, a runtime allocation), and contributes only bounds
information of its own.

The layout is the fat pair the language already uses for `str`:

```
slice[T]  ≈  { addr: rawptr[T], len: u64 }
```

Three forms exist:

| Form | Layout | Indexing | Writing |
|---|---|---|---|
| `slice[T]` | ptr + length | bounds-checked (R001) | no |
| `mut slice[T]` | ptr + length | bounds-checked (R001) | yes (`set`) |
| `rawslice[T]` | ptr only (the same type as `ptr[T]`) | none — pointer indexing | through the pointer |

```sigma
mut values: array[int, 10];      // mut: a writable view needs a writable array

expr view: slice[int] = values[:];    // read-only view of all 10 elements
expr mview: mut slice[int] = values[:];    // writable view
expr bare: rawslice[int] = values[:];    // pointer only; the same type as ptr[int]
```

Slices are created by slicing (Section 6.10): `values[:]`, `values[a..b]`,
`values[..b]`, `values[a..]`. A `str` literal viewed as bytes is a
`slice[u8]`; `str` itself remains the canonical fat-pointer type. Because
both are `{ data, len }`, `s as slice[u8]` and `bytes as str` convert
between them explicitly, copying nothing.

Design rules:

- No ownership, no garbage collection, no hidden allocation. Creating a
  slice never allocates; it pairs an existing address with an extent.
  The one owning form is `own slice[T]` (and `own str`), which an
  allocating function returns. It owns its buffer and is borrowed as a
  plain slice (Section 5.10).
- As a parameter, a slice is implicitly `noescape` (Section 5.9.1).
- The provenance rules of Chapter 5 apply to the underlying pointer. A
  slice of stack storage, or of a block reached through an owned pointer,
  is scoped and cannot outlive its root, exactly as if the address had
  been taken directly. A slice into a buffer that may be reallocated dies
  when that buffer's owner is lent `inout` (Section 5.11).
- A `rawslice` carries sequence intent but no safety information. The
  compiler resolves `rawslice[T]` to `ptr[T]`: no length is retained, so
  `r[i]` is plain pointer indexing with no bounds check (Chapter 6), and
  `r.len` does not exist.
- Rebuilding a slice from raw parts requires both the pointer and an
  explicit length (`expr s = view[p, n];`); the compiler never invents bounds.
- Slices do not covary on the element type (Section 3.3.5).

The planned dimension form `array[T, dyn]` (Appendix D.5.2) would describe
the same runtime-extent storage a slice views; the compiler does not parse
it yet (`dyn` is an undefined name, C020).

### 2.2.5 `int[signed=S, width=N]` — arbitrary-width integer

Arbitrary-width integers are a first-class type family. An integer type
is identified by exactly two facts: its signedness and its bit-width.
Every other integer type is a special case of this one form, which is
what the type system stores and compares.

- Arguments: `signed` is 0 (unsigned) or 1 (signed); `width` is any
  positive compile-time integer value.
- Produces: an integer type of exactly `N` bits.
- Sugar forms:
  - Postfix identifiers: `i8`, `u8`, `i16`, `u16`, `i32`, `u32`, `i64`,
    `u64`, `i128`, `u128`, and so on — the pattern holds for **any**
    width: `i7`, `u13`, `u256`, `i4096` are all ordinary types.
  - Bracketed constructors: `i[N]` and `u[N]` where `N` is any CTE
    expression.
- All three spellings are semantically identical, and each has a use the
  others cannot cover: `u7` for literal widths, `u[N]` for widths computed
  from an expression, and `int[signed=S, width=N]` when the signedness is
  itself computed (generic code). The canonical form is
  `int[signed, width]`, which is what the type system stores and compares.

```sigma
// All three are the same type:
int[signed=0, width=7]
u[7]
u7
```

Integer arithmetic operators are specified in Chapter 6, and conversions
between integer widths in Chapter 7.

#### 2.2.5.1 Width forms

The `i`/`u` + digit shorthand matches the convention in Zig, but extends
it to every positive width and to bracket expressions. The two rules:

- **Postfix:** `i` or `u` followed by decimal digits names that width —
  `i7` is signed 7-bit, `u256` is unsigned 256-bit.
- **Bracketed:** `u[N]` where `N` is any compile-time expression, so the
  width can itself be computed (Section 2.2.5.4) rather than spelled out.

There is no fixed list of "the" integer types and no special-casing of
host-word sizes: `i64` enjoys no more semantic privilege than `i61`; it
only happens to be a native machine width. A value's valid range is always
exactly `-2^(N-1) .. 2^(N-1)-1` (signed) or `0 .. 2^N-1` (unsigned).
Checked operators trap when a result leaves that range; the wrapping
operators (`+%` and its siblings) wrap at exactly `N` bits (Section 6.3).

#### 2.2.5.2 No fixed width ceiling

Sigma places no hard upper bound on `N` in the language itself. There is
no analogue of the 65,535-bit cap a fixed-width type scheme might impose:
type construction, folding, and the proof machinery all run
on the compiler's arbitrary-precision integer arithmetic
(Section 2.2.5.3). Widening `u[100]` to `u[10000]` is the same operation
as `u[8]` to `u[16]` — a larger exact bound, not a different feature.

Consequently `u65535` and `u65536` are ordinary types, like `u8`. The
compiler carries values and widths exactly at every magnitude (Section
2.2.5.3), so there is no maximum width. Where a ceiling-bound language must shard a
large value to fit one of its primitives, Sigma types the whole magnitude
and lets the backend realize it with no cap.

Practical limits therefore come from the target, not from the type
system: what storage and register lowering can address (Section 2.2.5.6)
and what the backend's multi-limb emission supports (Section 30.10). A width
the compiler cannot realize with the resources available stops with
diagnostic S039, naming the type and the width (Section 1.4) — never
silently truncated by a language cap.

#### 2.2.5.3 Exact compile-time arithmetic

The compiler contains an arbitrary-precision integer library, written in
Sigma (`sigma/compiler/core/bigint.sig` and `mpn.sig`): sign-magnitude integers of 64-bit limbs, with
schoolbook, Karatsuba and Toom-3 multiplication and Knuth division. It
runs inside the compiler process. It is used for three things in this
type family:

1. **Value arithmetic.** Any integer literal and any compile-time
   foldable integer expression is carried as an arbitrary-precision value
   (`CTV_Int`, Section 21.1), not as a host primitive. `2^200`,
   `factorial[50]`, and products of `u[300]` values are exact, with no
   intermediate overflow.
2. **Type construction.** Computing `int[signed, width]` for a computed
   `width` is itself an exact computation, so type sizes are always exact.
3. **Proofs.** Range and conversion proofs (`@fits[T][x]`, Section 7.6)
   are discharged against the exact width, so a value
   that fits `u[300]` but not `u[255]` is decided exactly at compile time.

Because the engine is inside the compiler, this costs no toolchain hops:
the same binary that parses Sigma does the big-integer math inline, at
native speed, for any magnitude. This is the mechanism behind the "no
ceiling" guarantee: precision lives in the compiler's own numeric core, so
a compile-time product of `u[4096]` values, a `@fits[u[65536]]` proof, or
an `int[signed, 300000]` type is exact with no capability drop at any
width.

#### 2.2.5.4 Compile-time width computation

Because `N` is any compile-time expression, widths are computed like any
other compile-time value:

```sigma
const W = 2 * 13;
expr x: u[W] = 0;   // u26 at compile time
```

The width expression is folded to a CTV (Chapter 21); a width that cannot
be resolved at compile time is the standard P031 diagnostic. This closes
the loop with the meta-programming machinery of Chapter 22: a comptime
generator can produce `i[k]` and `u[k]` types for computed `k`, exactly
as it can produce any other type, and the result is a normal,
fully-typed integer type.

#### 2.2.5.5 Representation and storage

A width-`N` integer needs only `N` bits; the type records `N` exactly and
does not round it up in its identity. In storage a width up to 64 bits
takes the smallest number of bytes that holds `N` bits, `ceil(N/8)`,
packed: its alignment is the largest power of two dividing that size, so
an `i24` is three bytes aligned to 1 and an `i48` six bytes aligned to 2,
and arrays of them have no padding. Wider integers are arrays of whole
64-bit limbs (Sections 2.2.5.6 and 29.14). This is why `u7` and `u8` are different types even
though both may occupy one byte: their declared ranges differ, so
assignability and wrapping differ.

#### 2.2.5.6 Runtime arithmetic and lowering

At runtime, operations on a width-`N` integer lower through the backend's
non-native-width machinery (Section 30.10):

| Width range | Strategy |
|---|---|
| `N <= 64` | Native instructions; the compiler masks/extends to enforce exactly `N` bits |
| `N > 64` | An array of `ceil(N/64)` limbs in memory, passed by pointer at call sites; each operation is a limb routine |

The source language stays unaware of the strategy: the programmer writes
`u[1000]` and the backend emits the correct multi-limb operations with
carry propagation. Wide constants are embedded in `.data` limb arrays.
Overflow behaves exactly as at native widths: checked operators trap, and
the wrapping operators wrap at exactly `N` bits (two's complement for
signed), matching the exact range the type promises.

The lowering is graded so that common widths cost nothing: a width at or
below the native register compiles to the same instructions a fixed-width
language would emit, and a two-limb width to a simple carry chain. Beyond
that the limb machinery continues without bound — the wide path simply
adds limbs. Small programs get native speed; large programs are always
exact, never truncated to a ceiling.


### 2.2.6 `func[P1, P2, ...] return[R]` — function type

- Arguments: zero or more parameter types `P_i` and a mandatory
  `return[R]` clause.
- Produces: a function pointer type, a thin 8-byte code address.
- Special cases:
  - `func[] return[void]` is a void function with no parameters.
  - `func[i32, i64] return[bool]` takes two arguments and returns `bool`.
- Equality: structural; two function types are equal when their parameter
  types and return type are structurally equal.
- A function type has no effect set: the code that makes the value has the
  function's effects (Section 17.9.4).

Function types are specified in full in Chapter 13.

### 2.2.7 `closure[P1, P2, ...] return[R]` — closure type

- Arguments: zero or more parameter types `P_i` and a mandatory
  `return[R]` clause.
- Produces: a closure value, a fat `{ code, env }` pair, distinct from
  thin `func` pointers.
- Closure values carry an environment pointer alongside the code address.
  They are structurally incompatible with `func[...]` types.
- Conversion to `func[...]` is forbidden unless the closure has zero
  captures and the conversion is explicit (`as func[...] return[...]`).
- Equality: structural by callable signature; two closures with the same
  signature share a type regardless of environment layout. The environment
  layout is opaque to user code.

Closure types are specified in full in Chapter 13.

### 2.2.8 `union[T1, T2, ...]` — sum type (tagged union)

- Arguments: two or more types `T_i`.
- Produces: a tagged union with a runtime discriminant.
- Layout: `{ tag: u8, payload: max_size(T_i) }`, aligned to the maximum
  alignment.
- Special case: `T | null` is sugar for `union[T, null]`, where `null` is
  represented as zero rather than a separate tag where the representation
  permits (Chapter 12).

## 2.3 User-defined type constructors

### 2.3.1 `store[constraint]` — aggregate (struct) type

A store declaration defines a record type with named fields. The bracket
becomes a constraint slot that tells semantic analysis what is allowed
inside:

```sigma
store[int] Counter {       // can only contain ints and int-ops
    mut value: int;
    op increment[self: Counter] { set self.value += 1; }
}

store Packet {             // no constraint: compiler determines category
    id: u32;                // from contents — inferred form, common case
    name: str;              // stays clean
    enabled: bool;
}
```

- Type name: the store's name (`Packet`) is the type constructor.
- Instance syntax: `Packet[id = 1, name = "a", enabled = true]` produces a
  value of type `Packet`.
- Field access: `p.id`, dot syntax.
- Mutability: fields are immutable by default; a `mut` prefix makes them
  mutable.

The constraint slot layers on top of the structype/optype classification:
the constraint restricts contents at declaration; fields-vs-ops remains the
representation category underneath.

### 2.3.1.1 Specialized store categories

Enums, bitfields, vectors, and tagged results are specialized store
categories, not separate language constructs. One pipeline handles all of
them: `store[constraint] Name { fields; operations; }`, where the
constraint tells semantic analysis what is allowed inside:

```sigma
store[int] Counter {       // only ints and int-domain ops
    mut value: int;
    op increment[self: Counter] { set self.value += 1; }
}

store[enum] Color {        // variants; discriminant layout
    Red;
    Green;
    Blue;
}

store[bitfield] Flags {    // packed bits, one per variant
    Read;
    Write;
    Execute;
}

store[enum] Result {       // variants with payloads: tagged union layout
    Ok[int];
    Err[Error];
}

store[vector] Vec3 {       // numeric fields + vector math semantics
    x: f32;
    y: f32;
    z: f32;
}

store[region] arena {      // memory released only as a whole (Section 5.12)
    op alloc[self: noescape ptr[arena], nbytes: i64] return[voidptr] { ... }
    op reset[self: inout ptr[arena]] { ... }
}
```

This avoids a keyword explosion. Instead of `struct`, `class`, `enum`,
`union`, `bitfield`, and `vector` as separate constructs, there is one
core concept with compile-time categories.

For the bare/inferred form (no constraint), the compiler classifies from
contents:

```
fields only      → structype
fields + ops     → optype
variants         → enum-like store
numeric fields   → numeric store
```

An ambiguous/unclassifiable inferred store is a compile-time error, with a
diagnostic suggesting an explicit constraint.

The compiler infers representation; the programmer can always state
semantics explicitly. When two stores look identical but need different
behavior, write the constraint — `store[enum] Error { NotFound;
PermissionDenied; }` — so identical-looking declarations never silently
behave differently.

Stores are classified into two meta-categories (Chapter 1): `structype`,
a store with only fields, which is passive data, and `optype`, a store with
`op` blocks, which is behavioral. Both are subtypes of the
`aggregate` meta-type. Stores are specified in full in Chapter 14.

### 2.3.2 `type` alias — named type synonyms

```sigma
type Point = array[i64, 2];
type Buffer = array[u8, 1024];
```

- Usage: `expr p = Point[0, 0];` constructs an array of two i64s.
- Type equality: the alias is transparent; `Point` and `array[i64, 2]` are
  identical to the type system.
- Visibility: aliases follow the module rules of Chapter 20: public by
  default, hidden with `private type Name = ...`.

### 2.3.3 `predicate` — refinement type constructor

```sigma
predicate Positive[x: i64] = x > 0;
predicate Even[x: i64] = x % 2 == 0;
```

- Usage: `Positive[i64]` produces a refined type, an `i64` with an attached
  predicate.
- Semantics: the compiler enforces that values assigned to a refined slot
  satisfy the predicate, either by static proof at compile time or by a
  runtime assertion when static proof is impossible.
- Limitation: predicate functions must be pure and compile-time evaluable:
  no I/O, no mutation.

A set of built-in refinements is predefined for common contracts:
`ascii`, `utf8_valid`, `empty`, `nonempty`, and `printable` over the `word`
family (Chapter 1), and `prime`, `composite`, `positive`, `nonnegative`,
and `even` over integers. A refinement applies to a base type with bracket syntax,
`Refinement[Base]`, for example `prime[i32]` or `ascii[str]`. The
adjective form, as in `prime i32` or `ascii str`, is accepted as sugar for
the same construction. Refinements are compile-time contracts, not distinct
memory layouts: a refined type inherits the exact bit width and ABI layout
of its base type. A `const p: prime[i64] = 7;` is valid and proven at compile time;
`mut p: prime[i64] = 7; set p = 9;` is a compile-time error. Assigning a dynamic
runtime value to a refinement type requires an explicit runtime predicate
guard, such as `if[is_prime[val]]`, which either asserts, demotes the
variable to the plain base type, or binds a proven refinement inside the
guarded block.

## 2.4 Type expressions

Type expressions are parsed from identifiers, keywords, and constructor
brackets:

```
int                    // Primitive type
*str                   // ptr[str]
array[i64, 10]         // Fixed-size array
func[i32, f64] return[bool]   // Function type
func[i32, f64] return[bool] | null   // Union (nullable function pointer)
point                  // Store name (user-defined aggregate)
Positive[i64]          // Refinement (i64 with Positive predicate)
```

Precedence and associativity:

1. Parentheses (type)
2. Type constructors `T[args]` (left-associative)
3. Pointer sugar `*T` (unary prefix)
4. Union `|` (left-associative)

## 2.5 Container dimensions

Container dimension specifiers are compile-time constant integer
expressions, folded to known compile-time values, and are written as
positional arguments of the type constructor (`array[T, N]`). The
dimension arguments must be compile-time values, and strict sizing is
enforced: `array[i32, 10]` is a completely different type from
`array[i32, 11]`, with no implicit coercion between them.

Only static compile-time constants are supported. Runtime-sized data is a
`slice[T]` view or a library `vector`; a `dyn` dimension is planned
(Appendix D.5.2).

## 2.6 Compile-time type evaluation

All type construction happens during semantic analysis. No type-related
computation survives to code generation; types are erased. The compiler's
type graph is built once per module, and type constructors are evaluated
eagerly, yielding concrete type nodes.

Type constructor arguments that are compile-time constant expressions, such
as `N` in `array[T, N]`, are evaluated by the constant folder. If a dimension
expression cannot be resolved because it depends on a runtime value, the
compiler emits error P031, "dimension must be compile-time constant".

## 2.7 Reserved type names

The following names are reserved as type names and cannot be used as
user-defined store, alias or error-set names:

```
int, float, complex, byte, bit, bool, char, str, cstr, ptr, rawptr,
voidptr, matrix, tensor, func, closure, union, null, void, any, sym,
num, word, logical, container, callable, aggregate, structype, optype,
array, tuple, variable, slice, rawslice, raw
```

These are the meta-types and primitive types from Chapter 1. Only `func`,
`closure`, `union`, `null` and `void` are keywords. The others name the
type in a type position and are ordinary names elsewhere, like `i64`: a
local `expr raw = ...` or a field `word: i64` is fine (Appendix B.3).

## 2.8 Constructor summary

| Constructor | Arguments | Produces | Notes |
|---|---|---|---|
| `ptr[T][N]` | type (+ extent) | Checked typed pointer | `*T` sugar; the compiler accepts N but does not retain it |
| `rawptr[T]` | type | Thin C-style pointer | Contract-bearing; noisy diagnostics |
| `voidptr` | none | Opaque safe pointer | Checked `as` to `ptr[T]` |
| `int[S, W]` | 0/1 + int | Arbitrary-width integer | `iN`/`uN` sugar |
| `array[T, D...]` | type + ints | Fixed-size ND array (storage) | Row-major |
| `tuple[T1, T2, ...]` | types | Heterogeneous fixed collection | Comptime value; immutable by default; `mut` per-slot |
| `vector[T, D...]` | type + dims | Mathematical vector | Zero-cost array wrapper; math ops |
| `matrix[T, M, N]` | type + 2 ints | Mathematical matrix | Zero-cost array wrapper; math ops |
| `tensor[T, ...]` | type + rank/dims/variance | Mathematical tensor | Transformation rules in the type |
| `func[P...] return[R]` | 0+ types + return | Thin code pointer | Structural equality |
| `closure[P...] return[R]` | 0+ types + return | Fat `{code, env}` pair | Distinct from func |
| `union[T1, T2, ...]` | 2+ types | Tagged union | `T \| null` sugar |
| `store[C] Name` | constraint + fields | Aggregate | User-defined |
| `type Name = T` | type | Type alias | Transparent |
| `predicate Name[x: T] = cond` | predicate | Refinement type | Compile-time only |

# Chapter 3: Type Equality and Assignability

Type equality in Sigma distinguishes strict structural identity from
assignability, which is subtyping. The compiler uses both during semantic
analysis: strict equality for type-safe unification, such as matching
function signatures, and assignability for value flow, such as assignments,
argument passing, and return statements.

## 3.1 Core definitions

**Strict equality (≡).** Two types are strictly equal if they resolve to
the exact same node in the type graph after:

- expanding type aliases (transparent),
- normalizing unions (commutative, associative, idempotent),
- reducing refinement predicates to their canonical form,
- comparing nominal types by their unique declaration ID.

**Assignability (≤).** Type A is assignable to type B if a value of type A
can be used safely wherever a value of type B is expected. This is a subtype
relation, not symmetric. Assignability may require the compiler to insert
implicit coercions, such as widening or tag-setting
for unions.

## 3.2 Strict structural equality

### 3.2.1 Primitive types

Two primitives are equal if and only if their kind and width match exactly.

| LHS | RHS | Equal? |
|---|---|---|
| `i32` | `i32` | yes |
| `i32` | `u32` | no |
| `f64` | `f64` | yes |
| `f32` | `f64` | no |
| `bool` | `u8` | no (distinct nominal kinds) |
| `char` | `u32` | no (distinct nominal kinds) |
| `void` | `void` | yes |
| `any` | `any` | yes |

### 3.2.2 Pointers

`ptr[T][N] ≡ ptr[U][M]` if and only if `T ≡ U` and `N ≡ M`. Extent is part
of the type: a pointer to one item and a pointer to many are different
types, with no implicit conversion between them.

- `ptr[i32][1] ≡ ptr[i32][1]`: yes.
- `ptr[i32][1] ≡ ptr[u32][1]`: no.
- `ptr[i32][4] ≡ ptr[i32][8]`: no.
- `voidptr ≡ voidptr`: yes.
- `*i32` (sugar) expands to `ptr[i32][1]` before comparison.

### 3.2.3 Containers

- `array[T, N] ≡ array[U, M]` if and only if `T ≡ U` and `N == M` as
  compile-time constants.
- `matrix[T, M, N] ≡ matrix[U, P, Q]` if and only if `T ≡ U`, `M == P`, and
  `N == Q`.
- Tensor equality follows the same rule: element type, rank, dimensions,
  and variance must all match.
- `array`, `matrix`, and `tensor` share the same underlying layout, but
  they are distinct types: `array[f64, 4, 4]`, `matrix[f64, 4, 4]`, and a
  rank-2 `tensor` are never equal, and converting between them is an
  explicit `as` (Section 2.2.3). The layout is shared; the meaning is not.

### 3.2.4 Function and closure types

`func[P1..Pn] return[R] ≡ func[Q1..Qm] return[S]` if and only if:

- `n == m`,
- `Pi ≡ Qi` for all `i`, where a parameter's type includes its mode:
  `own`, `noescape`, or `inout` (Section 5.9.1),
- `R ≡ S`,
- both have the same effect level (Section 17.9.1).

There is no contravariance or covariance at the strict equality level.
Signatures must match exactly.

`closure[P1..Pn] return[R]` follows the same structural equality rule for
its callable signature. The environment layout is opaque and does not
participate in type equality. Two closures with the same signature share a
type regardless of what they capture.

`func` and `closure` are never equal, even with matching signatures. A
`closure` is not assignable to `func` unless the closure has zero captures
and an explicit `as func[...] return[...]` conversion is applied.

### 3.2.5 Store types (aggregates)

Store types are nominal:

- `store point { x: i64; y: i64; }` and `store coord { x: i64; y: i64; }` are
  not equal, even though their field layouts are identical.
- Equality is by declaration ID (or fully qualified name): `point ≡ point`,
  `point ≡ coord` is false.
- The same store imported from two different modules along the same path is
  equal, canonicalized by the module splicer.

### 3.2.6 Type aliases

Aliases are transparent:

- `type Point = array[i64, 2];` makes `Point ≡ array[i64, 2]`.
- `type Point = array[i64, 2]; type Coord = array[i64, 2];` makes
  `Point ≡ Coord`, since both resolve to the same underlying type.

### 3.2.7 Union types

Union equality is defined on normalized sets. A union `union[T1, T2, ..., Tn]`
is normalized by:

1. flattening nested unions: `union[union[T1, T2], T3]` becomes
   `union[T1, T2, T3]`;
2. removing duplicates: `union[T1, T1]` becomes `union[T1]`;
3. sorting variants deterministically, by type ID or a stable ordering.

Two unions are equal if and only if their normalized variant lists are
structurally equal. `T | null` is sugar for `union[T, null]` after
normalization.

Examples:

- `int | float ≡ float | int`: yes.
- `(int | float) | str ≡ int | float | str`: yes.
- `int | null ≡ null | int`: yes.
- `int | float ≡ int | float | int`: yes, the duplicate `int` is removed.

### 3.2.8 Refinement (predicate) types

Two refined types are equal if and only if they refer to the same predicate
declaration and their base types are equal. Predicate bodies are compared
structurally, or by a unique predicate ID assigned during semantic analysis.

- `Positive[i64] ≡ Positive[i64]`: yes.
- `Positive[i64] ≡ Positive[i32]`: no (different base).
- `Positive[i64] ≡ Even[i64]`: no (different predicate).

## 3.3 Assignability (subtyping) rules

### 3.3.1 Reflexivity

`A ≤ A` for every type: each type is assignable to itself.

### 3.3.2 Primitive widening

**Implicit (silent) widening** for integers is permitted only when:
- The source and target types have the **same signedness**, AND
- The target width is **strictly greater than** the source width.

Examples:
- `u7` to `u13`: implicit widening
- `i8` to `i64`: implicit widening
- `u13` to `u7`: narrowing, requires explicit `as[u7]`
- `u8` to `i16`: sign change, requires explicit `as[i16]`
- `i8` to `u8`: sign change, requires explicit `as[u8]`

**Explicit narrowing / sign-changing conversion** uses the `as[T]` cast
syntax. `as` is a checked cast: the compiler checks at compile time (via
exact compile-time arithmetic) whether the value provably fits the target type; if it
does, the cast is a no-op. If it cannot be proven, a runtime range check
is emitted that traps on failure (R013). `as` never silently truncates.
For intentional truncation (hashing, modular arithmetic), use
`as[truncate, T]` (Section 7.3.1) to suppress the check. See Section
7.3 for the full semantics table.

The existing finite widening tables for `i8..i128` / `u8..u128` are replaced
by this parameterized rule. The rule is defined on the canonical
`int[signed, width]` form, not a finite list.

Other widening rules:

| From | To | Allowed? |
|---|---|---|
| `f32` | `f64` | yes |
| `u8` | `char` | no (use an explicit `as char`) |
| `char` | `u32` | yes (same bit pattern) |
| `i64` | `u64` | no (use an explicit `as u64`) |

The default integer and float types are concrete: `int` is `i64` and `float`
is `f64` for equality and assignability.

### 3.3.3 Meta-types

- `num`: any concrete numeric type (`i*`, `u*`, `f*`, `complex`) is
  assignable to `num`. `num` is an abstract classifier; the compiler treats
  it as the union of all numeric types for subtyping. `num` cannot be
  assigned to `i64` without an explicit cast, since that would lose kind.
- `word`: `str`, `char`, and `cstr` are assignable to `word`.
- `callable`: `func`, `pred`, and `op` (as a type) are assignable to
  `callable`.
- `container`: `array`, `vector`, `matrix`, and `tensor` are assignable
  to `container` (`mathematical` is a sub-family of it).
- `aggregate`: any store (`structype` or `optype`) is assignable to
  `aggregate`.

Meta-types are not concrete. You cannot instantiate a `num` slot; it is an
abstract concept for constraints and generic contexts (S086, Section 1.2).

### 3.3.4 Pointers

- `ptr[T] ≤ voidptr` for all `T`: any pointer is assignable to the opaque
  `voidptr`. No other implicit pointer subtyping is permitted: `ptr[i32]`
  is not assignable to `ptr[i64]`, and `voidptr` back to `ptr[T]` requires
  an explicit checked cast `as[ptr[T]]` (runtime check, traps via Zork on
  failure). Use `bitcast` for explicit reinterpretation without a check
  (Section 7.9, `@unsafe` code only).
- `own ptr[T]` is not a subtype of `ptr[T]`. Using an owned pointer where
  `ptr[T]` is expected *borrows* it (Section 5.10); assigning it to
  another `own` slot *moves* it. `own ptr[T] ≤ own voidptr`, so
  `mem::free` accepts any owned pointer. A checked cast keeps the `own`
  qualifier and the provenance of its operand.
- `ptr[S] ≤ I` when the store `S` is declared `store[I]` for the
  interface `I`: the pointer becomes an interface value `{ self, table }`
  (Section 17.13). No other conversion produces an interface value.

### 3.3.5 Containers

- `array[T, N] ≤ array[U, M]` if and only if `T ≡ U` and `N == M` (strict
  equality).
- There is no covariant subtyping on the element type, for memory safety.
- `array[T, N]` does not decay to `ptr[T]`: passing an array where a
  pointer is expected is S007, and `as ptr[T]` is S006. The catalog
  reserves W012 ("array decay loses length"), which the current compiler
  does not emit.
- `array[T, N]` is assignable to `slice[T]` (and to `mut slice[T]` when the
  array is mutable): the slice pairs the array's address with its known
  length, so nothing is lost and no warning applies. The reverse is never
  implicit; a slice cannot invent a compile-time length.
- `slice[T]` is assignable to `rawslice[T]` and to `ptr[T]`: both discard
  the length. The catalog reserves W012 for these conversions and marks
  W033 retired; the current compiler emits neither. The reverse
  conversions require an explicit length (`view[p, n]`) and are unsafe
  capabilities.
- Slices follow the same strictness as arrays on elements:
  `slice[T] ≤ slice[U]` only when `T ≡ U`. There is no covariant element
  subtyping on slices.

### 3.3.6 Function and closure types

Functions and closures are invariant in both parameter and return types:

- `func[P] return[R] ≤ func[Q] return[S]` if and only if `P ≡ Q` and
  `R ≡ S`.
- `closure[P] return[R]` follows the same invariance rule.
- `func` is not assignable to `closure` and vice versa.
- A zero-capture closure may be explicitly converted to a `func` via
  `as func[...] return[...]`.
- A return value cannot be silently discarded: a function returning `T` is
  not assignable to a function returning `void` without an explicit
  `as void`.
- A function taking no parameters (`func[]`) is distinct from
  `func[void]`, and one is not assignable to the other.
- Effect levels are the one exception to invariance. A function or
  closure is assignable to a type with a less restrictive effect level:
  `pure ≤ isolated ≤ stateful ≤ unsafe` and
  `pure ≤ readonly ≤ stateful`. A `pure` closure may therefore be passed
  where an `isolated closure[] return[void]` is expected (Section 25.5.8),
  but not the reverse.

### 3.3.7 Stores (aggregates)

- Nominal: `point ≤ point` only for the same store.
- A `structype` is not assignable to an `optype`: `optype` has behavior,
  and a passive store cannot suddenly gain operations.
- A store instance `point` is assignable to the `aggregate` meta-type.

### 3.3.8 Union subtyping

- A type `T` is assignable to a union if `T` is assignable to at least one
  variant in the normalized union.
- A union `U` is assignable to a type `T` if all variants of `U` are
  assignable to `T`.
- `null` is assignable to any union that contains `null` in its normalized
  set.

Examples:

- `i32 ≤ int | float`: yes.
- `int | float ≤ int`: no, the `float` branch fails.
- `int | null ≤ int | null`: yes.
- `int ≤ int | null`: yes.
- `null ≤ int | null`: yes.

### 3.3.9 Refinements (predicates)

- `Predicate[Base] ≤ Base`: a refined value can be used as a plain base
  value.
- `Base ≤ Predicate[Base]`: no, the base may violate the predicate; a static
  proof or runtime check is required.
- `Predicate1[Base] ≤ Predicate2[Base]` if and only if `Predicate1` implies
  `Predicate2`. Compile-time theorem proving for implications is future
  work; for now, only equal predicates are assignable, unless the compiler
  can fold the implication.

### 3.3.10 `any` (top) and `void` (bottom)

- `T ≤ any` for any type `T`: every value can be treated as `any`.
- `void ≤ T` for no type except `void` itself. `void` is uninhabited; you
  cannot produce a value of type `void`.
- `any ≤ T` is not allowed, since it would require a runtime cast. Use an
  explicit `as T` with a runtime check.
- `void ≤ void`: yes.

## 3.4 Assignability in contexts

| Context | Rule |
|---|---|
| Initialization (`expr x: T = v`) | `type(v) ≤ T` |
| Function argument (`f[arg]`) | `type(arg) ≤ param_type` |
| Function return (`return expr`) | `type(expr) ≤ return_type` |
| Store field init | `type(init) ≤ field_type` |
| `match` case | discriminant type must equal the case's value type (strict equality; no subtyping for literals) |
| Assignment (`set lhs = rhs`) | `type(rhs) ≤ type(lhs)` |

## 3.5 Implementation in the type graph

- Each type node carries a canonical ID.
- Aliases are resolved during parsing; the alias node points to its
  underlying type, and equality traverses the pointer.
- Unions are normalized at construction time (flattening, dedup, sorting),
  so `int | float` and `float | int` produce the same node ID.
- Refinements carry a predicate pointer and a base type pointer; equality
  compares both.
- Nominal stores get a unique ID at declaration time, stable across the
  compilation unit.

The assignability algorithm, in pseudocode:

```
if A ≡ B: return true
if B is any: return true
if A is void: return false
if A is refined Pred[Base] and B == Base: return true
if B is union U:
    return all(variants in normalized(A) → ∃ variant V in U where A ≤ V)
else if A is union U:
    return for_all(variants V in normalized(U)): V ≤ B
else if B is num and A is numeric: return true
else if B is word and A in {str, char, cstr}: return true
else if B is callable and A is func/pred/op: return true
else if B is container and A is array/matrix/tensor: return true
else if B is aggregate and A is store: return true
else: return false
```

## 3.6 Error codes

| Code | Scenario |
|---|---|
| S004 | Binary/bitwise expression type mismatch (operands not assignable) |
| S005 | Binding initializer not assignable to the declared type |
| S006 | Return type mismatch (expr not assignable to return type) |
| S007 | Call argument type mismatch (arg not assignable to param) |
| S011 | Store field type mismatch (init/value not assignable to field type) |
| S037 | Typed expr bind type mismatch (signature mismatch) |

# Chapter 4: Values, Evaluation, and Literals

Every value in Sigma is either known to the compiler at compile time or
resident in memory at runtime. This chapter defines the two value models,
the l-value and r-value distinction that the semantic pass tracks, and the
rules by which literals are resolved, refined, and lowered.

## 4.1 Compile-time values (CTV)

A compile-time value is a compiler-internal node representing a value known
at compile time. CTVs come from three sources: `const` bindings, pure
compile-time-evaluable function calls (constant folding), and symbolic `sym`
expressions. They are represented as an IR constant DAG, or, for `sym`, as
a graph of operations (such as differentiation and integration) that the
compiler manipulates directly.

CTVs have two defining properties:

- They are typelessly concrete: the compiler knows their exact bit pattern
  (or algebraic identity).
- They are locationless: a CTV has no address and does not exist in the
  machine's memory map.

A CTV lives strictly within the compiler's IR. It is never emitted to
`.data` or `.bss` unless it is explicitly flowed into a runtime variable,
which is the process of materialization described in Chapter 21.

## 4.2 Runtime values (RTV)

A runtime value is a concrete value resident in memory or in a register
during execution. RTVs come from mutable locals (`expr` with `mut`), heap
allocations, `array` and `matrix` slots, function parameters, and dereferenced
pointers. They have a concrete memory layout (size and alignment) per the
target ABI: stack slots, registers, or static storage. `str` and `slice`
carry a length word beside the address; other pointers are a single
address word.

RTVs are addressable. The compiler tracks their l-value status, and
assignment requires an RTV target. Their lifetime is bound to their
activation frame (stack), heap lifetime, or the overall program duration
(static).

## 4.3 Value categories: l-value and r-value

The semantic pass explicitly models two value categories:

- **L-value (location).** An expression whose address is known at compile
  time, even if only as a stack offset or base-plus-offset. Examples:
  `p.field`, `deref[p]`, `arr[i]`, and `mut` locals. L-values
  must satisfy operation constraints, such as validity as an assignment
  target.
- **R-value (ephemeral result).** A transient value. Examples: literals,
  arithmetic results, and function return values. An r-value cannot be the
  target of `set`.

### 4.3.1 Transference and invariants

The two models interact through well-defined transfers:

- **CTV to RTV initializer.** The compiler emits the literal or constant
  into machine instructions or storage.
- **CTV to CT symbolic.** Pure algebraic reassociation and expression-graph
  transformations.
- **RTV to CTV.** An RTV can never become a CTV; doing so in general is
  equivalent to the halting problem.

The core model of the compiler is a cycle: CTVs are pure information known
to the compiler, RTVs are resident memory known to the hardware. The
compiler purifies RTVs into CTVs when statically provable (constant
propagation and folding) and materializes CTVs into RTVs when necessary
(load-time and runtime initialization).

## 4.4 Literal resolution and inference

When a literal appears in source, the compiler resolves it to a CTV and then
lowers it according to its context. The rules below define the inferred
types, the compile-time representation, and the runtime lowering for each
literal form.

### 4.4.1 Integer literals

| Context | Inferred type | Notes |
|---|---|---|
| No type hint (standalone `expr`) | `i64` (default) | Unsuffixed literals are `CTV_Int` (exact compiler integer); materializes to `i64` at runtime |
| Bound or assigned to a typed slot | the slot's type | Range is checked at compile time; `expr b: u8 = 300;` is rejected (S005) |
| In `const` with explicit type | the explicit type | Compile-time range validation |
| In `sym` expression | `sym` | Stored as an exact symbolic integer node (CTV) |
| Suffixes / radix | suffixes reserved for future (`42_u32`, `0xDEADBEEF_i64`) | Until then, give the binding a type or use `as` |

An integer literal is first a `CTV_Int` (exact compiler integer); it
materializes to `int[signed, width]` when a target type is required. The
default runtime type (`i64`) is only a convenience default; any width can
be targeted, `u65536` as easily as `u64`. There is no promotion-to-bigint
path and no ceiling: the compiler handles arbitrary-precision values at
compile time, and any width exceeding the native register is lowered to
multi-limb representations automatically (Sections 2.2.5, 30.10).

### 4.4.2 Float literals

| Context | Inferred type | Notes |
|---|---|---|
| No type hint | `f64` (default) | IEEE 754 double precision |
| Assigned to an `f32` l-value | `f32` | Truncation to single precision emits warning W006 |
| In `sym` expression | `sym` | Preserved as an exact rational or symbolic representation |

### 4.4.3 String literals

| Context | Inferred type | Notes |
|---|---|---|
| Default | `str` (fat pointer) | `{ data: rawptr[u8], len: u64 }`; O(1) length, no null terminator required |
| Assigned to a `cstr` l-value | `cstr` (thin pointer) | The compiler emits a null-terminated buffer `rawptr[u8]` and discards the length word |
| Assigned to `ptr[u8][N]` | `ptr[u8][N]` | The address of the first byte; `N` must equal the literal's byte length |

String literals also infer the narrowest matching refinement (Chapter 1):
`"hello"` infers `ascii`.

### 4.4.4 Character and byte literals

`'t'` is a `char`, a u32 Unicode scalar value, not a u8. Raw bytes use the
explicit `b't'` syntax.

| Literal | Inferred type | CTV representation | RTV lowering | Notes |
|---|---|---|---|---|
| `'t'` | `char` | `u32` constant (codepoint `0x74`) | Emitted as a `.data` dword (`dd 116`). If assigned to a `str` buffer, encoded as UTF-8 bytes upon materialization | A Unicode codepoint under `word` |
| `b't'` | `u8` | `u8` constant | Emitted as a `.data` byte (`db 116`) | Raw byte primitive; preserves low-level assembly behavior |

Assignment and coercion rules:

- `expr c = 't';` infers `c` as `char` (`u32`).
- `set ptr_u8 = 't';` is rejected (type mismatch S006). Use `b't'` or an
  explicit cast `'t' as u8`.
- `set char_slot = b't';` is rejected (type mismatch S006). `b't'` is
  `u8` and does not widen implicitly to the `u32` `char`. Use `'t'` or
  `b't' as char`.
- Explicit casts require the `as` keyword: `'t' as u8` (truncates or masks
  high bytes) or `b't' as char` (zero-extends).

Interaction with strings: a string literal `"t"` is a `str`, a fat pointer
to UTF-8 encoded bytes. The codepoint `'t'` (`0x74`) is distinct in the
type system: `str` and `char` are different types. Compile-time
concatenation such as `"Hello" ++ ' ' ++ "World"` (Section 6.6) converts the `char` to its
UTF-8 byte sequence for the resulting string allocation.

Bootstrapping compatibility: the old assembly `sigc` bound `'t'` to `u8`.
The production compiler deprecates `'t' -> u8` (warning W008) in favor of
`char`, directing developers to `b't'` for raw byte literals.

### 4.4.5 Boolean literals

| Context | Inferred type | Notes |
|---|---|---|
| Default | `bool` (`u8`) | Native boolean type |
| Assigned to an integer slot | rejected (S006) | `bool` is not a number; convert explicitly with `as[u1]` (or `as[u8]`) |

### 4.4.6 The `null` literal

| Context | Inferred type | Notes |
|---|---|---|
| No type hint | compile error | Ambiguous; an explicit target type is required |
| Assigned to `T \| null` | null branch of the union | Uses the zero-cost null pointer or discriminant encoding (Chapter 12) |
| Assigned to `ptr[T]` | accepted (plain pointer) | The compiler does not prove a plain `ptr[T]` non-null; declare `ptr[T] \| null` when absence is possible |
| Assigned to a scalar (`i64`, `f64`) | rejected (S006) | `null` cannot be assigned to non-nullable scalar types |

## 4.5 Escape sequences

String and character literals share a canonical set of escape sequences:

| Escape | Byte value (dec) | Description |
|---|---|---|
| `\n` | 10 | Newline (line feed) |
| `\t` | 9 | Horizontal tab |
| `\r` | 13 | Carriage return |
| `\0` | 0 | Null byte |
| `\\` | 92 | Literal backslash |
| `\"` | 34 | Literal double quote |
| `\xNN` | hex `NN` | Direct hex byte value (0 to 255) |

Interpretation during lowering:

- **In `str` literals**, escapes decode into the underlying UTF-8 or byte
  sequence. `\xNN` yields the raw byte value without immediate UTF-8
  validation at escape time. A string containing `"\xE2\x82\xAC"` produces
  three raw bytes (length 3, the encoding of the euro sign); refinement
  contracts such as `utf8_valid` are verified separately.
- **In `char` literals**, an escape produces a Unicode scalar value (`u32`):
  `'\n'` is scalar `10`, `'\x7F'` is scalar `127`, and `'\x80'` is scalar
  `128`, a valid scalar codepoint.
- **In multiline strings** (`"""..."""`), the same escapes apply. Literal
  newlines in source are preserved directly as `\n` bytes, and indentation
  is preserved as written.
- **Unicode escapes** (`\u{XXXX}`, future) are reserved for explicit
  codepoint escapes in strings, such as `"\u{03C0}"` for pi, decoding to
  UTF-8 at compile time.

| Literal form | Inferred type | Escape handling |
|---|---|---|
| `"\n"` | `str` | Decodes to byte `0x0A` |
| `'\n'` | `char` | Decodes to Unicode scalar `10` (`0x0A`) |
| `"\x41\x42"` | `str` | Two raw bytes: `0x41`, `0x42` |
| `'\x41'` | `char` | Codepoint `65` (`'A'`) |
| `"""\n"""` | `str` | Escapes decoded identically; literal source newlines kept as LF bytes |

## 4.6 Raw string literals

For non-assembly contexts, such as regex patterns, Windows file paths, and
embedded raw text, raw string literals disable escape processing entirely:
a backslash remains a backslash. They are delimited by `r"..."` for
single-line form and `r"""..."""` for multiline form; unescaped double
quotes inside require `""` syntax. The type is `str`, and refinements are
inferred: `ascii` if all bytes are below 128, `utf8_valid` if compile-time
UTF-8 validation passes, and otherwise an unrefined raw `str`.

```sigma
expr regex = r"\d+\.\d+";   // Backslashes are literal '\' characters
expr path  = r"C:\Users\";   // No escape processing
```

### 4.6.0 C string literals

`c"..."` is a `cstr` literal: the bytes of the text, escapes decoded as in
`"..."`, followed by a NUL. It is typed `cstr` on its own, where a plain
literal becomes a `cstr` only where one is expected (a `cstr` parameter or
binding):

```sigma
expr name = c"/dev/null";            // cstr, no annotation needed
expr fd   = sys::open[name, 0, 0];
expr s: str = c"abc";                // a cstr still converts to str
```

### 4.6.1 Interpolated string literals

An interpolated literal, `f"..."` (or `f"""..."""` across lines), writes a
list of items as one piece of text. `{expr}` holds any expression; the text
around the braces is ordinary string text, escapes decoded as in `"..."`.
`{{` and `}}` are literal braces.

```sigma
io::print[f"{name}: {count} lines\n"];
// is exactly
io::print[name, ": ", count, " lines\n"];
```

The literal **is** its item list, spliced where it stands: in a call it is
that many arguments, in an array literal that many elements. It allocates
nothing and calls nothing; the lexer writes the items and the parser never
sees an f-string, so anything that accepts the list form accepts it
(`io::print`, `io::eprint[[f"..."]]`, writers, zork messages), and an item
with no formatter is the same diagnostic the list form gives, at the item.
Text pieces that are empty are left out; `f""` is `""`. An `f"..."` with
no braces is one string item.

- An expression may contain strings and nested f-strings
  (`f"a {f"b {x}"}"`); a single-line literal's expression ends on its
  line.
- A `{` with no `}`, a single `}`, and an empty `{}` are L018.
- Format specs (`{x:spec}`) are reserved and are L018 for now: format
  the value first.
- `sigc fmt` keeps the literal as written.

## 4.7 `@asm` strings and backtick deprecation

`@asm` blocks are retained for low-level platform code: custom syscalls and
tight optimization loops. They lower to target-specific assembler syntax
(x86-64 NASM, AArch64 GNU `as`, RISC-V). Standard double-quoted strings
inside `@asm` pass text through with escape sequences preserved.

Backtick strings (`` `...` ``) are deprecated (warning W009). They are
treated identically to `"..."` inside `@asm`, and in a future release they
will trigger a syntax error. Backticks have no other role in the language:
code quotation uses a block, `@ast { ... }` (Section 22.4). For standard
library and syscall wrappers, the preferred mechanism is direct `@sigil`
blocks (Section 29.10) emitting intermediate representation, rather than
raw inline `@asm` (Chapter 15).

| Feature | Deprecated? | Preferred alternative | Notes |
|---|---|---|---|
| Backtick strings in `@asm` | yes (W009) | `"..."` inside `@asm` | Emits a deprecation warning; parses as a standard string |
| Raw strings (single-line) | no | `r"..."` | No escape processing |
| Multiline strings (escaped) | no | `"""..."""` | Standard escape decoding, literal LF newlines |
| Multiline raw strings | no | `r"""..."""` | No escape decoding, literal LF newlines |
| C strings | no | `c"..."` | Typed `cstr` (NUL-terminated); escapes decoded |
| Interpolated strings | no | `f"...{x}..."` | Its item list (Section 4.6.1); escapes decoded |

## 4.8 Special sentinels

### 4.8.1 The `infty` literal

`infty` is strictly a `sym`-space concept: positive infinity in symbolic
algebra and calculus, not an arbitrary runtime value. Its lowering is
context-aware. In a numeric float context, such as `expr x = infty` where
`x` is `f64`, the compiler lowers `infty` directly to the IEEE 754 `+inf`
bit pattern (`0x7FF0000000000000`). In a `sym` expression, such as
evaluating `grad f[x] wrt x` at `x = infty`, it remains a symbolic node in
the IR DAG without coercing to float. The token is the single reserved
literal `TT_INFTY`, with no suffixes.

### 4.8.2 The `unknown` sentinel

`unknown` is an internal type-inference sentinel used solely during semantic
analysis to mark types pending unification or constraint resolution. It is
never user-visible and cannot be written in source code. The semantic pass
must resolve every `unknown` to a concrete type; if any remain after
inference completes, the compiler emits the fatal error E034, "type
inference failed". `unknown` is completely eliminated before IR generation
and codegen. Because it can never be written, `unknown` is not a reserved
word (Appendix B).

## 4.9 Summary: CTV representation versus RTV lowering

| Source | CTV representation | RTV lowering |
|---|---|---|
| Integer literal | `CTV_Int` (arbitrary precision) | Immediate operand or `.data` qword / multi-limb array |
| Float literal | `f64` (exact decimal to binary) | `.data` qword (IEEE 754 double) |
| Character literal (`'t'`) | `u32` (Unicode scalar codepoint) | `.data` dword (4 bytes, e.g. `dd 116`); encoded as UTF-8 if flowed into `str` |
| Byte literal (`b't'`) | `u8` (raw 8-bit value) | `.data` byte (1 byte, e.g. `db 116`) |
| String literal | `str` (length + bytes) | `.data` section with length dword/qword preceding bytes |
| `infty` | `sym` constant (positive infinity) | Lowered to `f64` `+inf` (`0x7FF0000000000000`) in float context; otherwise symbolic |
| `null` | null type tag | Lowered to `0` for pointers; tagged union representation for `T \| null` |

# Chapter 5: Memory Model, Layout, and the ABI

This chapter specifies how values occupy memory: the storage classes in
which they live, the layout rules for every type family under the LP64 model
(x86-64 and AArch64), and the compile-time memory-safety model: provenance
tracking, owned heap memory, exclusivity, regions, thread isolation, and
initialization (Sections 5.8-5.16). For non-dynamic variables, stack
and static allocation sizes and offsets are fixed at compile time, which
lets the compiler reserve stack frames and static BSS exactly.

## 5.1 Storage classes

Sigma uses three primary storage classes, plus two special cases:

1. **Static** (`.bss` / `.data`). Top-level `const`, store fields, global
   `array` declarations, and global instances. Zero-initialized at program
   load; named `var_<name>` in assembly.
2. **Stack**. Function-local variables: `expr` bindings, `array`
   declarations, and loop variables. Managed by the function prologue and
   epilogue, addressed relative to the frame pointer.
3. **Heap**. Dynamic allocations from `malloc.alloc` and the arena
   allocator. Addressed through owned pointers and the borrows taken from
   them (Sections 5.10-5.12).
4. **Register (promoted)**. Bindings that are never addressed may be
   promoted to registers; they occupy no memory at all. If the address is
   taken, or a `mut` binding is written in a way that needs an address, the
   variable is demoted to the stack (Chapter 9).
5. **Literal (rodata)**. String literals and constants live in `.rodata`.
   They are not mutable; taking the address of a literal is disallowed
   except for strings.

## 5.2 Core numeric types

### Standalone variables (non-packed context)

A standalone variable of type `u[N]` or `i[N]` aligns to the next
power-of-two byte size:

| Semantic width `N` | Physical storage | Alignment |
|---|---|---|
| 1 | 8 bits (1 byte) | 1-byte |
| 2-8 | 8 bits (1 byte) | 1-byte |
| 9-16 | 16 bits (2 bytes) | 2-byte |
| 17-32 | 32 bits (4 bytes) | 4-byte |
| 33-64 | 64 bits (8 bytes) | 8-byte |
| 65-128 | 128 bits (16 bytes) | 16-byte |
| `N > 128` | `ceil(N/64) * 8` bytes | 8-byte (limb-aligned) |

The physical storage is always at least as large as the semantic width.
Unused high bits are zero for unsigned types and sign-extended for signed
types.

The table continues for every `N` with no ceiling: the `N > 128` row
applies to `u65536` (an 8 KiB limb array on a 64-bit target) exactly as it
does to `u129`. A width is storage of `ceil(N/64)` limbs in standalone
context (and exactly `N` bits packed), so increasing the width grows the
array — it never changes the layout rule.

| Type | Size (bytes) | Alignment (bytes) | Notes |
|---|---|---|---|
| `i8` / `u8` | 1 | 1 | |
| `i16` / `u16` | 2 | 2 | |
| `i32` / `u32` | 4 | 4 | |
| `i64` / `u64` | 8 | 8 | |
| `i128` / `u128` | 16 | 16 | |
| `u[N]` (N > 128) | `ceil(N/64) * 8` | 8 | Multi-limb stack structure |
| `f32` | 4 | 4 | IEEE 754 single precision |
| `f64` | 8 | 8 | IEEE 754 double precision |
| `complex` | 16 | 8 | Two `f64` fields (real, imag) |
| `bool` | 1 | 1 | Stores 0/1; arrays use byte stride |

### Packed struct/bitfield context

When `u[N]` or `i[N]` appears as a field in a packed struct or bitfield,
it occupies exactly `N` bits with no padding; a `bit` field occupies one
bit. Use `bit` for flags and reserved bits (raw bits you mask and test) and
`u[N]` for fields that hold numbers (Section 1.3.1). Fields are laid out in source
declaration order. The backing integer for the enclosing packed struct has
a width equal to the total of all field widths.

```sigma
store[bitfield] header {
    version: u4;      // bits 0..3 (a number)
    readable: bit;    // bit 4 (a flag)
    writable: bit;    // bit 5
    executable: bit;  // bit 6
    reserved: bit;    // bit 7
}
// total: 8 bits; backing type u8
```

### Very large integers (N > 64 on 64-bit targets)

For widths wider than the target's widest native register, the compiler
emits a multi-limb representation automatically:

- The value is stored as an array of native-width limbs (`u64` on 64-bit
  targets) on the stack or in static storage.
- Function calls pass such values by pointer, transparently to the
  programmer.
- The source language remains unaware of the limb layout; the programmer
  writes `u[1000]` and the compiler handles everything.
- There is no explicit heap allocation for large integers at the language
  level. Heap allocation happens only if the value is stored in a
  heap-allocated aggregate.

Default-width rules: `int` without a suffix is `i64` (8 bytes, 8-byte
aligned). `float` is `f64` (8 bytes, 8-byte aligned). `complex` is the
`f64` complex (16 bytes, 8-byte aligned).

## 5.3 Pointers and words

| Type | Size (bytes) | Alignment (bytes) | Notes |
|---|---|---|---|
| `cstr` / `rawptr` | 8 | 8 | Raw address only; the readable region is the programmer's contract |
| `ptr[T][N]` / `*T` | 8 | 8 | A checked typed pointer: one address word. The compiler accepts `N` but does not retain it (Section 2.2) |
| `voidptr` | 8 | 8 | Opaque address, no dereference without a checked `as` conversion |
| `any` | 16 | 8 | `{ type_id: u64, addr: rawptr[u8] }`: the value's compile-time type id plus its address; never allocates, and carries the provenance of `addr` |
| `str` | 16 | 8 | `{ data: rawptr[u8], len: u64 }` (default length-delimited string) |
| `char` | 4 | 4 | Unicode scalar value (UTF-32 code unit) |

## 5.4 Static containers and aggregates

For static containers (`array`, `matrix`, `tensor`):

- Size = `sizeof(T) * product(dimensions)`.
- Alignment = `alignof(T)`.
- Example: `array[i32, 10]` occupies 40 bytes aligned to 4 bytes.

For aggregate (store) fields, fields are laid out sequentially with padding
inserted to satisfy each field's alignment requirement, and the total struct
size is rounded up to the struct's maximum field alignment. The full store
layout rules are given in Chapter 14.

## 5.5 Compile-time-only types

`sym` and other compile-time-only types have zero runtime footprint; they
evaporate before machine codegen. If one is explicitly flowed or evaluated
into a runtime slot, it lowers to its evaluated numeric type and takes that
type's concrete ABI layout (Chapter 21).

## 5.6 Closure environments

A closure value is a fat `{ code, env }` pair: a code pointer plus an
environment pointer. The environment stores captured values in source
order, with each field obeying normal Sigma alignment and size rules.

Environment rules:

- Capture entries are laid out in source order.
- Each field obeys normal Sigma alignment and size rules.
- The environment contains only actually captured bindings; unused outer
  names are not present.
- Zero-capture closures may use a null/zero environment pointer and can
  be explicitly converted to a thin function pointer.
- The environment is opaque to user code; only compiler-generated closure
  body code may access it.

A closure that captures by value copies the current value into the
environment at closure creation time. A closure that borrows captures a
reference to the binding, but only if the compiler can prove the captured
storage outlives every possible use of the closure. Borrow-capturing
closures cannot escape the defining scope.

## 5.7 Union layout

A general sum type combining N concrete types is laid out in memory as a
tagged union:

```
{
    tag: u8,                  // discriminant (0..N-1)
    padding: ...,             // alignment padding to payload
    payload: max_size(N)      // space for largest variant
}
```

- Alignment: `max(alignof(T1), alignof(T2), ..., alignof(TN))`.
- Total size: `(1 + padding + max(sizeof(Ti)))`, rounded up to the union's
  maximum alignment.
- Example (`str | int`): `sizeof(str)` = 16 (align 8), `sizeof(int)` = 8
  (align 8). Size = 1 (tag) + 7 (padding to 8) + 16 (payload) = 24 bytes,
  aligned to 8 bytes.

The full union semantics, including construction and safe access, are in
Chapter 12.

### 5.7.1 Nullable union optimizations

- **Pointer nullability** (`ptr[T][N] | null`, `*T | null`): the zero-cost
  null pointer optimization applies. Address `0` represents `null`, and any
  non-zero value represents a valid pointer. No separate tag byte is
  needed; the slot is 8 or 16 bytes directly.
- **Scalar nullability** (e.g. `i32 | null`): the value
  is stored in a `u64` slot where `0` represents `null` and valid values are
  offset by `+1`, adjusted transparently during load and store.

## 5.8 Pointer provenance tracking

Sigma catches common memory errors at compile time, without runtime
overhead and without garbage collection. This is best-effort checking, not
a guarantee of memory safety: the rules have not been proven sound. The
semantic pass tags every *pointer-bearing* r-value with its **provenance**. A value is
pointer-bearing if it contains an address: `ptr`, `voidptr`, `slice`, a
`str` that views non-literal storage, `any` (Section 5.3), and a closure
with `borrow` captures.

| Provenance | Produced by | Root |
|---|---|---|
| `PROVENANCE_STACK` | `addr[local]`, slicing a local array, `any` of a local | the local |
| `PROVENANCE_STATIC` | `addr[global]`, `const`, a top-level `expr`, a string literal | none |
| `PROVENANCE_HEAP` | an `own` pointer itself (Section 5.10) | the binding that holds it |
| `PROVENANCE_BORROW` | dereferencing, indexing, or slicing through an `own` pointer; allocating from a region (Section 5.12) | the binding that holds the `own` pointer or the region |
| `PROVENANCE_UNKNOWN` | `rawptr`, pointer arithmetic, `bitcast`, foreign returns, `@asm` | none (a plain `deref[]` is the programmer's contract; a width-forcing `deref[p, T]` that widens or reinterprets needs `@unsafe`) |

`PROVENANCE_STACK` and `PROVENANCE_BORROW` pointers are **scoped**: they
are valid only while their **root** is. A root is always a binding of
the *current* function, either a local or a parameter. It is never a
location in another frame. Because of that, every check in this chapter
is intraprocedural and runs in time linear in the function body.

Parameters are roots too. A pointer that a function receives through a
`noescape` or `inout` parameter `p` (Section 5.9.1) is scoped, with root
`p`. Inside the callee, it is checked exactly like the address of a
local.

**Loads.** A pointer read out of memory takes its provenance from the
place it is read from:

- From a local binding or a field of a local store: the provenance the
  compiler recorded when the value was stored there. This is tracked per
  field and is flow-sensitive.
- From memory reached through a scoped pointer with root `r`: scoped, with
  root `r`.
- From static memory: `PROVENANCE_STATIC`. Owned pointers held in static
  memory are the exception (Section 5.10).
- From memory reached through a `PROVENANCE_UNKNOWN` pointer: only
  possible in `@unsafe` code.

As a result, every pointer that safe code can dereference either has a
known root in the current function or is static. Safe code may hold and
pass a `PROVENANCE_UNKNOWN` value only as an opaque `voidptr`, such as a
handle returned by a foreign library. Dereferencing it, or casting it to
`ptr[T]`, happens only inside the unsafe boundary of Section 5.15.

## 5.9 Escape invariants (S012-S015)

A scoped pointer must not outlive its root. Four invariants enforce this:

1. **No return escape (S012).** A scoped pointer, or any composite
   containing one, cannot appear in a return expression, except under the
   single-source rule of Section 5.9.1. The caller's frame outlives the
   callee's frame.
2. **No global storage escape (S013).** A scoped pointer cannot be stored
   into a static or global l-value (`const`, a top-level `expr`, or static
   memory). Global storage persists for the whole program.
3. **No deref-target escape (S014).** A scoped pointer cannot be written
   through a `deref[...]` target, as in `set deref[p] = addr[local]`.
   Because `p` may point anywhere, the compiler rejects indirect stores of
   scoped pointers. The one exception is the same-root store into a
   region (Section 5.12).
4. **No argument escape (S015).** A scoped pointer, or any composite
   containing one, can be passed only to a `noescape` or `inout`
   parameter. Passing one to any other parameter is S015,
   whether the call is a statement or part of an expression. In return, a callee may treat the non-owning
   pointers embedded in its other parameters as `PROVENANCE_STATIC`,
   because the caller has checked that they are. This avoids interprocedural
   analysis and keeps compile times deterministic and fast.

### 5.9.1 Parameters that accept scoped pointers

Three exceptions relax S015, all deliberate:

- **Inline assembly (`@asm`)** is exempt from provenance analysis, since
  assembly blocks are under explicit programmer control (Section 5.15).
- **`noescape` parameters.** A parameter declared `noescape`, as in
  `buf: noescape ptr[u8]`, may receive a scoped pointer. The compiler
  checks the callee's body instead. Inside it, the parameter is a root:
  it may be read, written through, and passed on to other `noescape`
  parameters, but never stored outside the frame or passed where it could
  escape (S012-S015 apply inside the callee). A `noescape` parameter
  grants access, not ownership. The callee cannot `take`, `swap`, or free
  owned memory reached through it, and cannot lend it `inout` (S019,
  Section 5.11).
- **`inout` parameters.** `p: inout ptr[T]` is a `noescape` parameter
  that also holds **exclusive** access to its root for the duration of the
  call. Through an `inout` parameter, the callee may move owned values out
  (`take`, `swap`) and release memory. The caller pays for this
  exclusivity at the call site (Section 5.11).

**Implicit `noescape`.** Two kinds of parameter are `noescape` without
being marked:

- *View parameters*, of type `str`, `slice[T]`, `mut slice[T]`, or `any`.
  A view describes access, not ownership (Section 2.2.4), so a callee
  never needs to keep one. `func open[path: str]` accepts a literal, a
  stack buffer, or a view of a heap string alike.
- *By-reference passing* that the ABI introduces: containers and large
  aggregates are passed as a pointer to the caller's copy (Section 13.3).
  The callee sees a value parameter, and the hidden pointer never
  escapes.

`ptr[T]` and `voidptr` parameters must be marked `noescape` or `inout`
explicitly. An unmarked pointer parameter accepts only
`PROVENANCE_STATIC` pointers and owned values passed to `own`.

**Single-source return.** A function with exactly one pointer-bearing
`noescape` or `inout` parameter may return a scoped pointer whose root is
that parameter. At the call site, the result is scoped with the root of
the corresponding argument. This rule is what makes getters and allocator
calls expressible without annotations:

```sigma
store vec {
    mut data: own ptr[i64][1024] | null;
    mut len: i64;

    // one noescape pointer parameter: the result is rooted at the caller's argument
    op at[self: noescape ptr[vec], i: i64] return[ptr[i64]] { ... }
}

expr e = v.at[3];      // v: own ptr[vec]; e is scoped, root v
```

A function with two or more pointer-bearing `noescape`/`inout` parameters
has no single root to elide. It names the parameters its result may borrow
from after the return type:

```sigma
func longer[a: str, b: str] return[str from a, b] {
    if[a.len > b.len] {
        return a;
    };
    return b;
}
```

Returning a value rooted at a parameter that is not named is S012, and so
is naming something that is not a pointer-bearing `noescape`, `inout` or
view parameter. At the call site the result is rooted at the tightest of
the named arguments' roots: a local of the caller over a parameter, and a
parameter the caller may not return over one it may. The result therefore
never outlives any of its possible sources. A function that forwards the
result names its own parameters in turn
(`func f[x: str, y: str] return[str from x, y] { return longer[x, y]; }`).
With no `from` clause the elision above applies, and a function with two
or more such parameters cannot return a scoped pointer (S012).

An `own` result is a fresh allocation, not a borrow: whatever the
parameters, a call whose result type is `own` returns an unscoped value.

There is no list of trusted library functions. `io::readln` accepts a stack
buffer because its parameter is declared `noescape` (Section 25.5.2), and
any user function can do the same.

### 5.9.2 Integration with the l-value / r-value model

- `addr[local]` produces an r-value tagged `PROVENANCE_STACK` with root
  `local`.
- `set lhs = rhs` checks the RHS r-value's provenance against the LHS
  l-value's storage class (stack, static, or deref target).
- Store instance fields reside inside their allocated instance, which may
  be on the stack or the heap. Storing a scoped pointer into a field of a
  local store instance is permitted within that frame. S013 targets
  static and global storage strictly.
- No place names a union payload (Section 12.5.1). `match` bindings are
  snapshots, so `addr[binding]` is a `PROVENANCE_STACK` pointer to the
  snapshot, never a pointer into the union.

## 5.10 Owned heap memory

A heap block has exactly one owner: a value of type `own ptr[T][N]` (or
`own voidptr`). The allocator is the only source of owned pointers.
`mem::malloc` returns `own voidptr!AllocError`, since allocation can fail
and Sigma does not hide failure. The checked cast `as ptr[T][N]` keeps the
`own` qualifier. An owned pointer has the same representation as the
corresponding `ptr`; ownership exists only at compile time.

`own` is a qualifier on declarations (bindings, parameters, fields, and
return types), not part of type identity: `own ptr[T]` and `ptr[T]` are
the same type, and the ownership rules below follow the qualifier through
the program.

**Owned views.** `own` also qualifies views: `own str` and `own slice[T]`
own a heap buffer together with its length. They are what an allocating
function returns, for example `fs::read_all` and `string::concat`. An owned
view follows every rule below. It is borrowed as a plain `str` or
`slice[T]`, and `own str ≤ own voidptr` lets `mem::free` release it.

**Owned closures.** `own closure[...]` owns a closure's heap environment
(Section 31.1.1): it is initialized only from a closure literal, another
owned closure or an own result (S020 otherwise), and `drop[c]` frees the
environment and moves `c`.

Owned values are **affine**: they can be moved, never copied.

- Initializing or assigning from a binding, passing to an `own`
  parameter, returning, and `move[x]` capture (Section 13.16.2) all
  *move* the value. Afterward the source binding is unavailable, and
  using it is S017. Assigning a new value to a moved-from `mut` binding
  makes it available again.
- Nothing duplicates an owned value. A `value[x]` capture of an owned
  value, or any other implicit copy, is S020.
- A store type with an `own` field is itself affine. Passing it by value
  moves it.
- `mem::free[p]` takes `own voidptr`, so it moves `p`. A second `free` of
  the same pointer is a use after move (S017). Double free cannot be
  written in safe code.
- Not freeing is allowed. An owned block that is never freed leaks, as
  Section 25.5.3 states. Overwriting an owned place that may still hold a
  block warns (W038) and leaks the old block. It never frees it.

**Borrowing is implicit.** Using an owned binding `x` where a non-owning
pointer is expected (dereferencing, field access, indexing, slicing, or
passing to a `noescape` or `inout` parameter) produces a
`PROVENANCE_BORROW` pointer rooted at `x`. There is no borrow syntax and
no lifetime to write.

**Moving out of memory.** Only a local binding or parameter can be moved
from directly. To move an owned value out of a field, an array element,
or a `deref` target, use one of two built-ins:

- `take[place]`: the place's type is `own ptr[T] | null`. Returns the
  current value and leaves `null` behind.
- `swap[place, v]`: returns the current value and stores `v`.

Reading such a place without `take` or `swap` yields a borrow, not a
move. Any other attempt to move out of memory is S020.

**Owned pointers in static storage.** Borrowing through an owned pointer
held in static memory is S020, because no local binding could serve as
its root. Move it into a local with `take`, use it, and put it back with
`swap`.

```sigma
func make_node[v: i64] return[own ptr[node]!AllocError] {
    expr n = (mem::malloc[sizeof(node)]?) as ptr[node];   // n: own ptr[node]
    set n.value = v;                              // borrow rooted at n
    set n.next = null;
    return Ok[n];                                        // n moves to the caller
}

func drop_list[head: own ptr[node] | null] {
    if[head != null] {                    // head narrowed to own ptr[node]
        expr rest = take[head.next];   // move the tail out of the block
        mem::free[head];                   // head moves into free
        drop_list[rest];                  // rest moves into the call
    }
}
```

The runtime checks R005 (use-after-free) and R006 (double free) remain
for debug `malloc` builds. They are meant for `@unsafe` and foreign code,
which the compiler cannot check.

## 5.11 Exclusivity and invalidation

Escape invariants keep a scoped pointer from *leaving* its root. Temporal
safety also requires that the memory a scoped pointer refers to is not
released while the pointer is still in use. Memory reachable from a root
`r` is released or moved only by four kinds of **invalidation event**:

1. `r` itself is moved or freed;
2. `take` or `swap` is applied to a place reached through `r`;
3. `r`, or any pointer rooted at `r`, is passed to an `inout` parameter;
4. `set r = ...` rebinds a `mut` root that holds a pointer (an owned
   pointer, a view, or any other pointer-bearing value): the memory the old
   value reached may now be unreachable. Rebinding a root of a plain value
   type, such as `set x = 2` for an `i64` `x`, releases nothing, so a
   pointer to `x` stays valid.

After an invalidation event for `r`, every binding that holds a pointer
rooted at `r` is dead. Using one is S018. Taking a fresh borrow afterward
is fine. The check is ordinary forward dataflow over the function body,
the same shape as definite assignment.

**Exclusivity at calls (S019).** At each call, the compiler checks three
things:

- An argument passed to an `inout` parameter must not share its root with
  any other argument of the same call.
- A pointer rooted at a `noescape` parameter cannot be passed to an
  `inout` parameter. A callee cannot grant exclusivity it does not hold.
- Inside a callee, `take`, `swap`, and `free` through a `noescape`
  parameter are rejected. Only `inout` and `own` parameters permit them.

These are local, syntactic checks on access paths. The callee assumes its
`inout` parameter aliases nothing else it was given, and the caller has
proven exactly that.

The classic iterator-invalidation bug becomes a compile-time error:

```sigma
// op push[self: inout ptr[vec], x: i64]   (may reallocate `data`)

expr first = v.at[0];      // first: rooted at v
v.push[7];              // v lent inout: invalidates `first`
expr y = deref[first];     // S018: `first` was invalidated by the inout use of `v` above
```

```sigma
v.append_from[v.at[0]];  // S019 if `append_from` takes self inout:
                            // the second argument shares the root `v`
```

**Why this works.** This is the reasoning behind the rules, not a proof.
Every pointer in safe code has a root (Section 5.8). Memory reachable from a root is released or relocated only by an
invalidation event. `noescape` callees cannot cause one, and `inout`
callees cannot hold any other pointer to the same root (S019). So between
invalidation events, every live scoped pointer refers to live memory of
the type it names. Union retagging, the remaining way to change a type in
place, is covered by the snapshot rule of Section 12.5.1. A union payload
never has an address.

## 5.12 Regions (arenas)

Owned pointers form trees: each block has one owner. Graphs, cyclic
structures, and parent pointers need memory that many pointers can refer
to. Sigma provides that memory through **regions**: memory that is
released only as a whole.

A region is a store declared with the `region` category,
`store[region] arena { ... }` (Section 2.3.1.1). The standard arena is
`mem::arena` (Section 25.5.3). A region store's ops must satisfy two
rules:

- Every op that releases or recycles memory takes `self` as `inout` or
  `own` (S022 otherwise).
- Allocation ops take `self: noescape ptr[...]`. By the single-source
  rule, the pointers they return are rooted at the caller's region
  binding.

Regions also relax S014. A pointer rooted at a region binding `a` may be
stored through another pointer rooted at `a`, so a region's memory may
point into itself freely:

```sigma
expr a = mem::arena_new[1 << 20]?;                    // a: own ptr[arena]
expr n1 = (a.alloc[sizeof(gnode)]?) as ptr[gnode];   // rooted at a
expr n2 = (a.alloc[sizeof(gnode)]?) as ptr[gnode];   // rooted at a
set deref[n1].peer = n2;                             // same-root store: allowed
set deref[n2].peer = n1;                             // a cycle, in safe code
walk[n1];                                            // walk[g: noescape ptr[gnode]]
a.reset[];                                        // inout: n1 and n2 are now dead
a.release[];                                      // own: a is consumed
```

The implementation of a region store manages raw chunks and is written
with `@unsafe` ops. The `region` category is the author's promise, checked
at the signature level, that nothing releases memory except through
`inout` or `own`.

## 5.13 Threads and data races

Two rules reject data races in safe code at compile time, without a
runtime cost:

- **Spawned code is `isolated`.** `thread::spawn` takes an `isolated`
  closure (Section 25.5.8). `isolated` is an effect level (Section
  17.9.1): the function may read and write memory reachable from its
  parameters and captures, and may perform I/O, but it may not touch
  mutable globals or call non-`isolated`, non-`pure` functions. Mutable
  globals are therefore accessed only by the thread that never runs
  `isolated` code: the main thread. `const` and immutable globals are
  shared freely.
- **Captures are sendable (S021).** A spawned closure may capture only
  two kinds of value. `value[x]` captures are allowed for values that
  contain no pointers, or only `PROVENANCE_STATIC` pointers to immutable
  data. `move[x]` captures are allowed for owned values, including
  affine stores. `borrow[x]` captures and scoped pointers are rejected.

Data therefore crosses threads only by transfer. A moved value is
unavailable to the sender (S017), so at any moment exactly one thread
can reach it. Shared mutable state between threads is built on the safe
`std::sync` layer: mutex, rwlock, semaphore, channel and thread operations
carry the synchronization without requiring `@unsafe` at the use site.

## 5.14 Initialization

A type is **zero-valid** if the all-zero bit pattern is a valid value of
that type. The following types are zero-valid:

- integers, floats, `bool`, `bit`, and `char`;
- `T | null` for pointer `T`, because zero is `null`;
- `str` and slices, because zero is the empty view;
- arrays and stores whose element and field types are all zero-valid;
- unions whose first variant (tag 0) is zero-valid.

`func` and `closure` values are never null, so they are not zero-valid.
`ptr` and `own ptr` values are not zero-valid either, even though the
compiler allows `null` to be written for them explicitly. Neither is any
aggregate that contains one.

- A local or top-level binding declared without an initializer is
  zero-initialized if its type is zero-valid. The compiler omits the
  zeroing when every path writes the binding before reading it.
- Otherwise, the binding must be definitely assigned on every path
  before it is read or has its address taken (S023).
- In store construction, an omitted field takes its field initializer.
  If it has none, it takes `0` if its type is zero-valid, and is S023
  otherwise.

These rules are there to keep uninitialized memory, and forged nulls in
non-null types, out of safe code.

## 5.15 The unsafe boundary

The boundary is spelled with `@`, like the other constructs that step
outside ordinary Sigma (`@asm`, `@comptime`): a block is `@unsafe { ... }`
and a declaration is `@unsafe func` or `@unsafe op`, after any other
modifiers (`public isolated @unsafe func`). The bare word `unsafe` is an
ordinary name: written where the keyword would stand, it is P040, with the
fix.

*Safe code* is everything outside `@unsafe` functions (Section 17.9.1) and
`@asm` blocks. These capabilities exist only inside the boundary:

- dereferencing a `PROVENANCE_UNKNOWN` pointer (a plain `deref[p]` on a
  `rawptr` is not gated by the compiler: the readable region is the
  programmer's contract);
- `bitcast` (Section 7.9);
- rebuilding a slice from raw parts (`view[p, n]`, Section 3.3.5);
- a typed dereference `deref[p, T]` whose target type is pointer-bearing,
  or wider than the pointee (Section 9.1);
- calling a `foreign` function without a contract (Section 26.9).

The build flags `-C unsafe-pointers`, `-C unsafe-union-cast`, and
`-C bounds-check=off` turn checks off for a whole build. They are visible
in the build configuration, never a silent default.

**What the checks aim for.** In a program that uses none of the
capabilities above and none of those flags, the checks are there to stop
the program from doing any of the following. This is a design goal, not a
proven guarantee:

- dereference a `T | null` union value directly (S006); the pointer is
  extracted with `as` or with a `match` binding first, and a plain `ptr[T]`
  also accepts `null` explicitly in the current compiler;
- access an array, `str` or slice out of bounds: the index is rejected at
  compile time when provable, and otherwise stops at run time with R001
  (pointer indexing has no such runtime check);
- use stack, heap, or region memory after it is released (S012-S018);
- free memory twice (S017);
- observe a union payload at the wrong type (Section 12.5.1);
- race on memory (Section 5.13);
- read uninitialized memory (S023).

A runtime check that fires (R001, R003, R011) stops the program safely.
It is a failure, not undefined behavior.

## 5.16 What this design costs

The checks above need no lifetime parameters and no interprocedural
inference. The only annotations are the keywords `own`, `noescape`,
`inout`, and `isolated`, plus the `from` list on a borrowed result. Every
check is linear in the size of one function. The cost is reduced expressiveness:

- A function whose result may point into more than one argument must name
  them, as in `return[str from a, b]` (Section 5.9.1).
- Non-owning pointers cannot be stored in heap structures except within a
  region (Section 5.12). Use owned trees, regions, or index handles.
- Lending a root `inout` ends every other pointer into it (Section 5.11),
  even pointers into parts the callee does not touch. Split the data into
  separate roots when that matters.
- Shared mutable state across threads needs `@unsafe` for now (Section
  5.13).

These rules are there to reject, at compile time, returning a pointer to a
stack buffer, use after free, double free, iterator invalidation, union
type confusion, and data races. They do not prove that a program is free of
them.

# Part II — Expressions and Statements

# Chapter 6: Expressions and Operators

This chapter defines how every expression, from arithmetic to function calls, is
classified, folded, typed, and lowered to runtime code, and it specifies the
fixed operator set: every operator's precedence, associativity, and type
signature. Sigma has no operator overloading: every operator behaves
exactly as defined here, and no type can redefine an operator's meaning.
The mathematical types of Chapter 2 define additional operator meanings,
which are fixed by the language, not by user code.

## 6.1 Expression categories

Every expression is classified along three independent axes:

| Axis | Categories | Description |
|---|---|---|
| Value category | l-value / r-value | An l-value resolves to an address; an r-value yields a concrete value |
| Purity | pure / impure | Pure has no side effects (deterministic, compile-time evaluable); impure modifies state (I/O, `set`) |
| Evaluation phase | CTV (compile-time) / RTV (runtime) | CTV is known and folded at compile time; RTV requires emitted machine code |

Classification rules:

- Literals, constants, and addresses of globals are CTV pure r-values.
- `set`, `io::out`, and calls to impure functions are impure RTV.
- A call to a pure function is pure: if the arguments are CTV it folds to
  CTV, otherwise it emits RTV code.

## 6.2 Precedence and associativity

The parser resolves expressions with the following precedence, highest to
lowest:

| Level | Operators | Associativity | Evaluation order |
|---|---|---|---|
| 1 (highest) | `()` grouping, `[]` index, `.` member | left | |
| 2 | `addr`, `deref`, `~`, `!`, `-` (unary) | right | Unary prefix |
| 3 | `^` (exponentiation) | right | LHS fully evaluated, then RHS, then operator applied |
| 4 | `*`, `/`, `%`, `**` (array multiply) | left | LHS fully evaluated, then RHS, then operator applied |
| 5 | `+`, `-` (binary), `++` (array concatenate) | left | LHS, then RHS, then result |
| 6 | `<<`, `>>`, `<<\|`, `>>\|` | left | LHS, then RHS, then shifted |
| 7 | `<`, `>`, `<=`, `>=` | none (chained comparisons allowed) | LHS, then RHS, then bool |
| 8 | `==`, `!=` | none (chained comparisons allowed) | LHS, then RHS, then bool |
| 9 | `&` (bitwise AND) | left | LHS, then RHS, then AND |
| 10 | `^^` (bitwise XOR) | left | LHS, then RHS, then XOR |
| 11 | `\|` (bitwise OR) | left | LHS, then RHS, then OR |
| 12 | `&&` or `and` (logical AND) | left | Short-circuit: LHS; if false, skip RHS |
| 13 (lowest) | `\|\|` or `or` (logical OR) | left | Short-circuit: LHS; if true, skip RHS |

The keyword spellings `and` and `or` are exact synonyms of `&&` and
`||`; both parse to the same AST nodes.

Unary prefix operators (`-`, `!`, `~`, `addr`, `deref`) bind tighter than
any binary operator. For non-short-circuiting operators, Sigma evaluates
the LHS fully, including all side effects, before the RHS. This removes
C's undefined order of evaluation.

## 6.3 Arithmetic operators

Operand requirements:

- Both operands must be numeric: `iN`, `uN`, `float`, or `complex`.
- Mixed numeric types are promoted to the widest type present:
  - `i32 + i64` promotes both to `i64`, and the result is `i64`.
  - `f32 + f64` promotes both to `f64`, and the result is `f64`.
  - `i64 + f64` converts the `i64` to `f64`, and the result is `f64`.
  - Mixed signed and unsigned operands, such as `i64 + u64`, are rejected
    (S004) unless an explicit cast is used. This avoids subtle overflow
    bugs.
- `%` (modulo) requires integer operands only; float modulo is not defined.

Division by zero:

- If the divisor is a CTV constant known to be zero, the compiler reports
  P031 at compile time and halts.
- If the divisor is a runtime value, integer `/` and `%` are checked:
  a zero divisor traps (R009) on every target. Hardware does not agree
  on this (amd64 faults; arm64 and rv64 return 0), so Sigma never leaves
  the result to it. The optimizer removes the check when it proves the
  divisor non-zero, as it does for a constant divisor.
- The signed quotient `MIN / -1` does not fit its type and traps (R010),
  as an overflowing `+`, `-` or `*` does; `MIN % -1` traps the same way.
- `std::core::math::safe_div` returns an error value instead of
  trapping.

Overflow:

- Integer overflow during CTV folding is an error (P031 if out of range).
- At runtime, the plain operators `+`, `-`, `*`, and unary `-` are checked:
  overflow traps (R010). Wrapping (`+%`, `-%`, `*%`) and saturating (`+|`,
  `-|`, `*|`) behavior is always spelled out with its own operator, so the
  intent is visible at the use site.

| Operator | Operands | Result | Notes |
|---|---|---|---|
| `+` | numeric | same (widened) | checked addition (trap on overflow) |
| `+%` | ints only | same | wrapping addition |
| `+\|` | ints only | same | saturating addition |
| `-` | numeric | same | checked subtraction |
| `-%` | ints only | same | wrapping subtraction |
| `-\|` | ints only | same | saturating subtraction |
| `*` | numeric | same | checked multiplication |
| `*%` | ints only | same | wrapping multiplication |
| `*\|` | ints only | same | saturating multiplication |
| `/` | numeric | same | division (integer truncates toward zero) |
| `^` | numeric | same | exponentiation (right-associative); the exponent is an integer, non-negative for unsigned bases. Checked: overflow traps (R010). A float base is computed by repeated squaring; a float exponent is `std::core::math::pow` |
| `%` | integer only | integer | remainder (sign follows dividend) |
| `-a` | integer | same | checked negation |
| `-%a` | integer | same | wrapping negation |

Wrapping and saturating forms apply strictly to integers. Float operands
with `+%` / `+|` are compile-time errors; float clamping is expressed
with min/max instead. These operators work generically over any width `N`,
including multi-limb integers.

Each binary arithmetic operator has a compound assignment form with the
target on the left: `a += b`, `a +%= b`, `a +|= b`, and likewise for `-`,
`*`, `/`, `%`, shifts, and bitwise operators. The compound form is exactly
the non-compound operation followed by a store; it evaluates the target
place once.

#### Grouping

Parentheses group: `(a + b) * c`. For operands that are ints of any width
or floats, the compiler evaluates the expression tree by precedence
(brackets, orders, division/multiplication, addition/subtraction), using
arbitrary-width exact arithmetic where the operands are compile-time
values. There is no separate grouping form; Sigma once had `eval[expr]`,
and it did nothing parentheses don't.

## 6.4 Bitwise operators

- Operand requirement: both operands must be integer types (`i*` or `u*`).
  Bitwise operations on `float`, `bool`, or `char` are S004.
- Promotion: same as arithmetic, the widest integer type wins; mixing
  signed and unsigned is rejected.
- Shifts (`<<`, `>>`):
  - The shift count is masked to the operand's bit width. On x86, an `i64`
    shift masks the count to 6 bits and an `i32` shift to 5 bits; Sigma
    exposes this behavior, so `i64 << 64` behaves as `i64 << 0` in
    hardware. For CTV, shifting by the width or more is an error (P031).
  - `>>` is arithmetic for signed integers (sign-extends) and logical for
    unsigned integers (zero-fills).
- Bitwise NOT (`~`) computes the one's complement, inverting all bits; the
  operand must be an integer.

| Operator | Operands | Result | Notes |
|---|---|---|---|
| `&` | integer | integer | bitwise AND |
| `\|` | integer | integer | bitwise OR |
| `^^` | integer / bool | integer / bool | bitwise XOR on integers; logical XOR on booleans (keyword form: `xor`) |
| `~` | integer | integer | bitwise NOT (one's complement) |
| `<<` | integer, integer | integer | shift left (count masked to width) |
| `>>` | integer, integer | integer | shift right (arithmetic for signed, logical for unsigned) |
| `<<\|` | integer, integer | integer | saturating shift left (result clamps instead of losing high bits) |
| `>>\|` | integer, integer | integer | saturating shift right |

Saturating shift forms exist only for integers and have compound
assignment spellings (`<<|=`, `>>|=`).

## 6.5 Comparison operators

- Operands must be comparable: the same numeric type, pointer type, string
  type, or store type.
- Mixed numeric promotion rules apply before comparison.
- Pointers are compared by address only.
- Strings compare lexicographically by byte sequence (`memcmp`). This is a
  runtime operation for runtime strings; constant strings fold at compile
  time.
- The result type is always `bool` (a `u8` in memory).
- The Unicode spellings `≤` and `≥` are exact aliases of `<=` and `>=`;
  both parse to the same AST nodes.
- Enums and error sets whose variants carry no payload compare with `==`
  and `!=`: `if[c == Color.Red]`, `if[e != Fail.Denied]`. Both sides must
  have the same enum type. Variants have identity, not an order, so `<` on
  them is S004.
- Null checks are ordinary comparisons on pointer types: `a == null`
  tests for absence and `a != null` is the non-null check. On a `T | null`
  union the comparison is S004 ("Convert one side with `as`"); the payload
  is extracted with `match` or `as` (Section 12.5).

Comparability matrix:

| Type pair | Comparable? |
|---|---|
| Numeric (same width and signedness) | yes (promoted) |
| `int` to `float` | yes (int promoted to float) |
| `str` to `str` | yes (lexicographic memcmp) |
| `ptr[T]` to `ptr[U]` | yes (address only; W014) |
| `ptr[T]` to `null` | yes (null is address 0); a `T \| null` union needs `as` (S004) |
| enum or `errset` without payloads, same type | `==` and `!=` only (compares the variants) |
| `union` with payloads | not yet: S004; compare with `match` (Section 12.5) |
| `store` to `store` | yes (field-wise comparison) |
| `func` to `func` | yes (address comparison) |

Chained comparisons: `a < b < c` is parsed as `(a < b) && (b < c)`
semantically, but the parser generates a single `AST_CHAINED_COMPARE` node
for better error messages. The compiler evaluates `b` only once.

## 6.6 Array operators

Two binary operators work on arrays and tuples as whole values:

| Operator | Operands | Result | Notes |
|---|---|---|---|
| `++` | two arrays of compatible element type | concatenated array | `a ++ b` appends b's elements to a's |
| `**` | array, integer | repeated array | `a ** n` repeats a's elements n times |

Both produce a new value; lengths must be compile-time known and the
result length folds at compile time. On strings, `++` therefore joins
compile-time constants (`"Hello, " ++ "world"` is a new literal). Joining
runtime strings needs memory, so it is an explicit library call
(`string::concat`, `string::join`): there is no hidden allocation. In type positions `*T`, `**T`, and
deeper nestings remain pointer sugar (Chapter 2); the operator meanings apply only in
expression contexts.

## 6.7 Logical operators

- Operands must be `bool` (an `i1` in sigIL). Using `i64` directly in a
  logical expression is S004; write the comparison (`n != 0`) instead.
- Short-circuiting: `&&` evaluates the LHS and, if false, skips the RHS;
  `||` evaluates the LHS and, if true, skips the RHS. The RHS is not
  evaluated when the short-circuit condition is met, preserving the
  operational semantics of branching.
- `!` evaluates its operand and inverts it.
- There is no implicit conversion to `bool`: integers and pointers are
  tested with an explicit comparison (`!= 0`, `!= null`). `bool` is not a
  number (Section 1.3.1).

## 6.8 Address-of and dereference

- `addr[expr]`:
  - The expression must be an l-value, with an address.
  - Returns a `ptr[T]`, a single address word.
  - Provenance tagging (Chapter 5) is attached to the resulting r-value.
- `deref[expr]`:
  - The expression must be a `ptr[T]`, or assignable to one.
  - The return value is an r-value of type `T`. The compiler emits a load
    of `sizeof(T)` bytes from the address.
  - If the expression is `voidptr`, `deref` is an error (S006); you must
    cast to a concrete pointee type first.
  - If the expression is `ptr[T] | null`, it is a union, not a pointer:
    extract the pointer first with `as` or a `match` binding arm; a direct
    `deref` is S006.
- Explicit typed dereference, `deref[expr, T]`, forces the access width to
  `sizeof(T)` regardless of the pointer's declared pointee. It is reserved
  for low-level bit manipulation and emits warning W015.

### 6.8.1 The unified dereference model

`deref[ptr]` automatically reads and writes exactly `sizeof(pointee_T)`
bytes based on the static pointee type:

- `ptr[i32]` reads and writes 4 bytes.
- `ptr[f64]` reads and writes 8 bytes.
- `ptr[array[byte, 16]]` reads and writes 16 bytes, copying the entire
  aggregate value.
- `ptr[u8]` reads and writes 1 byte, preserving the previous 1-byte
  behavior.

The return type of `deref[p]` is strictly `T`, the pointee type, so
`expr x = deref[p]` statically infers `x` as type `T`. Compound operations
on dereferenced locations, such as `set deref[p] += 1`, are fully
type-aware: they generate a load, perform arithmetic in `T`'s domain, and
store respecting `T`'s size and alignment.

`deref[ptr, type]` forces access of `sizeof(type)` bytes, where `type` must
be a concrete primitive type (`u8`, `i32`, `f64`, and so on). For example,
`deref[p, i32]` reads 4 bytes regardless of `p`'s declared pointee type. It
replaces the legacy `qword` operator and provides safe, explicit access
across byte, word, dword, and qword boundaries. The compiler emits a
warning if `p`'s pointee type mismatches `type` without an explicit
`bitcast`.

Writing through a dereferenced pointer enforces the pointee type
constraint: `set deref[p] = 42;` is valid only if `42` fits in `T` (or
coerces validly), and `set deref[p, u16] = 0xFFFF;` performs an
explicit 2-byte store.

### 6.8.2 Removal of `qword[ptr]`

`qword[ptr]` is gone. `qword` is not a builtin name, so `qword[p]` is C020,
an undefined name; the spelling the compiler accepts is `deref[p]`, or
`deref[p, i64]` for an explicit 8-byte access. The catalog marks W005
retired.

ABI and codegen lowering: on x86-64 the compiler emits native sized memory
operands, such as `mov DWORD PTR [...]`. On AArch64 and other
strict-alignment targets it emits natural loads and stores (`ldr` / `str`);
unaligned accesses lower safely through byte or halfword sequences
(`ldrb` / `strb`) or shift-mask sequences when required.

## 6.9 Member access

**Array indexing (`arr[i]`).** The base must be a container type
(`array`, `matrix`, `tensor`) and the index an integer type. The result is an
l-value of the element type when the container is an l-value, otherwise an
r-value. A bounds check is emitted when the dimension is known at compile
time, controlled by the `-C bounds-check` flag (Chapter 27).
Multi-dimensional access: `m[i][j]` is sugar for `m[i * cols + j]`, since
matrices are row-major.

**Dot access (`p.x`).** Resolved by the unified access model of Chapter 19:
if `p` is an aggregate (store instance), `p.x` returns an l-value of the
field; if `p` is a module, `p.x` resolves to a const, function, type alias,
or other module member.

**Module member access** is handled entirely at compile time: the module's
symbol table is consulted and no memory location is involved.

## 6.10 Slicing and range expressions

The slicing operator produces a view of a container without copying it.
It applies to arrays, slices, and `str`:

```sigma
expr values: array[int, 10];

expr s: slice[int] = values[:];       // full view: ptr to values[0], length 10
expr t: slice[int] = values[2..7];    // elements 2,3,4,5,6,7 — length 6
expr head: slice[int] = values[..5];  // 0..5 — length 6
expr tail: slice[int] = values[3..];  // 3..9 — length 7
expr mid: slice[int] = values[2 until 7]; // elements 2,3,4,5,6 — length 5
```

Range bounds are inclusive, matching the range semantics used everywhere
else in Sigma (match arms, refinement bounds, `over` iteration): the
length of `values[a..b]` is `b - a + 1`. The open forms cover the common
cases; `values[..]` is the full view. A degenerate range whose end is one
below its start (`values[5..4]`) yields an empty slice of length 0;
anything wider than that is error S093.

`values[a until b]` is the half-open form, as `until` is in `over`
(Section 10.8.1): it excludes `b`, so its length is `b - a` and it is
empty when `a = b`. It is the form for counts, where the inclusive range
would need the inverted `values[0..n - 1]` at `n = 0`:

```sigma
func sum_first[xs: slice[int], n: int] return[int] {
    mut total: int = 0;
    expr head = xs[0 until n];        // empty when n = 0
    over[i = 0 until head.len] { set total += head[i]; };
    return total;
}
```

An end below the start (`values[5 until 4]`) is S093.

Bounds are known statically where possible. When the base is a
fixed-length array and both bounds are compile-time constants, out-of-range
slicing is rejected at compile time, also as S093. For runtime bounds, every indexing
operation on a slice carries an implicit bounds check that traps through
the standard runtime path (R001) exactly like array bounds checks
(Chapter 30):

```sigma
expr x = s[i];   // requires 0 <= i < s.length at run time
```

The compiler eliminates the check whenever it can prove validity:

- loop analysis: after `over[i = 0 to s.length - 1]`, every `s[i]` in the
  body is proven in range;
- contracts: `pre[s.length > 0]` proves `s[0]` valid (Chapter 17);
- match patterns and prior comparisons that pin the index against the
  length.

A check is removed only when the proof succeeds; the same expression
keeps its check if the proof does not go through. Where a proof is
impractical, `#[unchecked]` removes the checks for one function
(Section 27.5.1).

**Ranges.** A range is written `a..b`; in an `over` loop it is spelled
with `to` or `until` (Section 10.8.1). `sigc` 0.1 accepts a range literal
only as a `match` pattern: in value position `0..10` is S006 ("This
expression is not supported yet"), and `range[T]` in a type position is
C051 (unknown type). A planned `range[T]` value, holding `start` and `end`
as a compile-time value (CTV, Chapter 4) for use as a container dimension
or a contract condition, is described in Appendix D.5.5. `step` and
`reverse` are iteration modifiers (Section 10.8.1), not part of the value.

**Interaction with pointers.** A slice can expose its base pointer:
`addr[s[0]]` yields a `ptr[T]`. The pointer carries no length, while the
slice itself keeps its bounds information. The catalog reserves the W012
family for the loss; the current compiler does not emit it. Going the other
direction never happens implicitly: a raw pointer cannot invent bounds.

**Multidimensional views.** A slice of slices (`slice[slice[int]]`)
gives row-wise views of nested arrays. Strided two-dimensional views over
flat storage belong to the mathematical types (`matrix`, `tensor`,
Section 2.2.3) and their standard-library view abstractions.

## 6.11 Function calls

- A call may appear in r-value position whether the function is pure or
  impure; only pure calls with constant arguments fold at compile time. A
  call whose result is not used is written as a statement (Section 10.11).
- Argument lists evaluate left to right, strictly.
- If the function is compile-time evaluable (all arguments are CTV
  constants), the call folds to a CTV result (constant propagation).
- Otherwise, codegen emits a call instruction: `call` for direct calls,
  `call rax` for function pointers.
- Function pointers: `fp[args]`, where `fp` has type `func[...]`, is an
  indirect call. A nullable `func[...] | null` must be proven non-null
  before it can be called.
- `mod.op[...]` can appear in r-value context when the op declares a
  return type; it is an ordinary function call.

The full calling model, including name resolution and codegen, is Chapter
11.

## 6.12 Constant folding

During semantic analysis the compiler aggressively folds pure expressions:

| Expression | Foldable if... | Result |
|---|---|---|
| Integer literal | always | CTV `CTV_Int` node (arbitrary precision) |
| Float literal | always | CTV `f64` node |
| String literal | always | CTV `str` fat pointer (resides in `.data`) |
| `+`, `-`, `*`, `/`, `%`, `^`, `&`, `\|`, `^^`, `<<`, `>>`, `~` | both operands are CTV constants of compatible types | computed CTV constant |
| Comparisons (`==`, `<`, ...) | operands are CTV | CTV `bool` constant |
| Logical `&&`, `\|\|`, `!` | operands are CTV `bool` | CTV `bool` constant |
| `addr[global]` | the global's address is known at link time | CTV pointer constant |
| Pure function call | body is compile-time evaluable, no side effects, all arguments CTV | CTV result of evaluation |

Limitations: CTV folding does not execute impure code, I/O, or loops.
Recursive pure functions fold up to a fixed depth, configurable and default
1024. If a constant expression fails (division by zero, overflow,
undefined reference), the compiler reports P031. The error is fatal;
compilation stops.

## 6.13 Runtime lowering to sigIL

Every expression that survives to codegen is lowered to sigIL instructions:

| Sigma expression | sigIL lowering |
|---|---|
| `a + b` (`i64`) | `%r = add i64 %a, %b` |
| `a * b` (`f64`) | `%r = mul f64 %a, %b` |
| `a < b` (`i64`) | `%r = cslt i64 %a, %b` |
| `a && b` (short-circuit) | `%cond = ceq i1 %a, 1; jnz %cond, @lhs_true, @end; @lhs_true: %r = copy i1 %b; jmp @end; @end: ...` (phi node) |
| `deref[p]` (load) | `%r = load T, ptr(T) %p` |
| `addr[x]` (stack) | `%p = addr %x` (sigIL address intrinsic) |
| `arr[i]` (index) | `%ptr = elem ptr(array) %arr, %i; %r = load T, %ptr` |
| `p.x` (field load) | `%fptr = field ptr(store) %p, offset_x; %r = load T, %fptr` |

The sigIL backend then handles register allocation, stack slot assignment,
and instruction selection (Chapters 29 and 30).

## 6.14 Context-dependent type inference

The type of an expression can be influenced by its context:

- In `if[cond]`, `cond` must be `bool`. An integer condition is S004; write
  the comparison (`x != 0`).
- In `set lhs = rhs`, the RHS is typed against the LHS's expected type
  (assignment compatibility, Chapter 3). This may force promotions or
  generate `bitcast` instructions.
- In `return expr`, the expression is checked against the function's
  declared return type.
- An unsuffixed numeric literal defaults to `i64` (or `f64` for floats)
  unless the context expects a smaller type; `expr b: u8 = 42;` folds to a
  `u8` CTV without overflow.
- `as` casts convert explicitly and are checked: `expr x = 42 as u16;`
  proves the value fits (or emits a runtime check) and never truncates
  (Chapter 7).

## 6.15 Expression-related error and warning codes

| Code | Scenario |
|---|---|
| S004 | Binary expression type mismatch (operand not compatible with operator) |
| S006 | Return type mismatch / deref of void / ambiguous null |
| S007 | Call argument type mismatch |
| P031 | Compile-time evaluation failure (division by zero, overflow, undefined name) |
| S093 | Invalid slice range provable at compile time (end below start − 1, or a constant range outside a fixed-size array) |
| W012 | Array decay in expression (`array` to `ptr`) |
| W033 | *(retired: `rawslice[T]` is `ptr[T]`, so no length is discarded)* |
| W014 | Pointer comparison ignores metadata |
| W015 | Explicit typed dereference (`deref[ptr, T]`) |

# Chapter 7: Numeric Conversions

Numeric conversions transform a value from one numeric type to another.
Sigma distinguishes three kinds: safe widening, which is implicit; unsafe
narrowing, which requires explicit syntax; and reinterpretation, which
preserves bits and also requires explicit casts. This chapter defines the
rules across the full numeric hierarchy: arbitrary-width integers, floats,
and complex numbers.

## 7.1 Terminology

| Term | Definition |
|---|---|
| Promotion | Implicit conversion to a wider type (safe, no loss of precision or value) |
| Narrowing | Explicit conversion to a narrower type (may lose range or precision) |
| Reinterpretation | Bit-preserving cast (same bits, different type interpretation) |
| Saturation | Clamping the value to the target type's min or max instead of wrapping |

The golden rule: implicit conversions are allowed only when the target type
can represent all values of the source type. Every other conversion
requires an explicit `as` cast or a built-in conversion function.

## 7.2 Implicit promotions

These conversions are applied automatically during assignment, argument
passing, and arithmetic.

**Integer widening (parameterized rule):**

Implicit widening is permitted only when:
- The source and target types have the same signedness, AND
- The target width is strictly greater than the source width.

Examples:
- `u7` to `u13`: implicit widening (same signedness, wider target)
- `i8` to `i64`: implicit widening
- `u13` to `u7`: narrowing, requires explicit `as[u7]`
- `u8` to `i16`: sign change, requires explicit `as[i16]`
- `i8` to `u8`: sign change, requires explicit `as[u8]`

The existing finite widening tables for `i8..i128` / `u8..u128` are
replaced by this parameterized rule. The rule is defined on the canonical
`int[signed, width]` form, not a finite list.

**Float widening:**

```
f32 → f64
```

The value is preserved exactly, since every `f32` is representable in `f64`.

**Integer to float:**

- `i8..i32 → f64` is implicit and exact, because `2^53 > 2^32`.
- `i64 → f64` and `u64 → f64` require an explicit `as`, because not every
  64-bit integer is representable in `f64`; the `as` rounds to nearest.

## 7.3 Explicit narrowing with `as`

Every conversion that may lose information must be written with the `as`
keyword:

```sigma
expr x = 42 as u8;           // i64 → u8 (42 fits: proven, no check)
expr y = 3.14 as i32;        // f64 → i32 (fraction dropped toward zero)
expr z = 1000 as f32;        // i64 → f32 (rounds to nearest)
```

Semantics of `as`:

| Source to target | Behavior |
|---|---|
| Integer to narrower integer, or a sign change | Exact when the value fits the target; otherwise P031 at compile time or a trap at runtime (R013). Never truncates |
| Integer to wider integer | Zero- or sign-extends (based on source signedness); also implicit when the signedness matches |
| Integer to float | Converts to the nearest representable float (round-to-nearest-even) |
| Float to integer | Drops the fraction (toward zero), then range-checked like an integer narrowing (R013) |
| Float to float (narrowing) | Rounds to nearest representable; overflow gives +inf or -inf (W020) |

`as` is a **checked** cast. The compiler attempts to prove at compile
time that the value fits the target type; if it can, the cast is a no-op
with zero runtime cost. If it cannot prove the value fits — for example,
the source is a runtime variable, or the value is a CTV constant that
exceeds the target range — the compiler emits a runtime range check
that traps via Zork (R013) if the value does not fit. This is the
"prove or pay" rule from Chapter 17 applied to casts: the compiler
either proves the cast is safe or pays for a check. It never silently
truncates. See Section 3.3.2 for the assignability rule and Section
7.6 for the wide-integer form.

`as` is compile-time foldable when both source and target are CTV
constants. If the source value overflows the target range during folding,
the compiler reports P031 (const-fold failure) instead of silently
truncating.

### 7.3.1 Intentional truncation: `as[truncate, T]`

Some conversions are *meant* to lose bits: hashing, modular arithmetic,
checksums, bit-masking. For these, a runtime range check that can never
fail is pure noise. The `truncate` qualifier tells the compiler to
suppress the check:

```sigma
expr h = hash_val as[truncate, u32];   // keep the low 32 bits, no check
expr c = counter as[truncate, u8];     // wrap mod 256, no check
```

`as[truncate, T]` keeps the low bits of the value (two's complement for
signed types), with the range check elided. The compiler
treats the `truncate` qualifier as a programmer claim that overflow is
intended, so it discharges the check the way it would discharge a
proven one — but it records that the programmer claimed it, not that
the compiler proved it. Under `-Z report-checks`, the cast appears as
an intentional truncation, not a proven-safe cast.

The qualifier appears at the cast site, not in a build flag or a pragma.
Without it, `as` always checks. This mirrors the
three-mode contract rule of Section 17.1: prove (compile time) → check
(runtime range check) → truncate (explicit qualifier, programmer-owned).

`as[truncate]` applies to integer-to-integer conversions, including sign
changes (`-1 as[truncate, u8]` is 255), and to float-to-float narrowing.
Applying it to a float-to-integer conversion or any other conversion that
is not a truncation is S095.

## 7.4 Float to integer safety

The `as` cast from float to integer truncates toward zero and emits a
runtime range check if the compiler cannot prove the value is in range
(R013 on failure). For conversions where you want a specific rounding
mode or clamping behavior instead of a trap, use the `std::core::math` library:

```sigma
use[std::core::math];

expr x = math::to_i64_saturating[math::floor[3.14]];  // 3 (floor, then clamp)
expr y = math::to_i64_saturating[1e9];                // 1000000000
expr z = math::to_i64_saturating[math::round[2.7]];   // 3 (round, not truncate)
```

`math::floor`, `math::ceil`, `math::round` and `math::trunc` return `f64`;
`math::to_i64_saturating` converts an `f64` to `i64` and clamps to the
`i64` range (NaN becomes `0`). Neither step traps. `as` traps on an
out-of-range value because a truncated out-of-range integer is a bug, not
a defined result. Choose `as` when overflow is an error; choose
`std::core::math` when you want defined clamping or rounding.

If a float expression appears in an integer context without `as`, the
compiler reports S006 (type mismatch). Implicit float-to-int conversion
is never allowed.

## 7.5 Complex number conversions

- `complex` is a pair of `f64`: real and imaginary.
- Implicit: there are no implicit conversions into or out of `complex`.
- Explicit (`as`):
  - `f64 → complex` produces `(val, 0.0)`.
  - `i64 → complex` produces `(val as f64, 0.0)`.
  - `complex → f64` extracts the real part and discards the imaginary part,
    with warning W019.
  - `complex → i64` converts the real part to an integer via the
    float-to-int rules, discarding the imaginary part, with the same
    warning.
- Future variants: `complex[32]` (an `f32` pair) can be cast to and from
  `complex` (the `f64` pair) via `as`.

## 7.6 Wide integer conversions

With the unified `int[signed, width]` model, there is no separate `bigint`
type. Wide integers (widths exceeding the target's native register) are
lowered to multi-limb representations automatically by the compiler.

| Source to target | Implicit? | Semantics |
|---|---|---|
| `u[N]` to `u[M]` (M > N) | yes | Zero-extend (wider target, same signedness) |
| `i[N]` to `i[M]` (M > N) | yes | Sign-extend (wider target, same signedness) |
| Wide to narrow | no (`as`) | Truncate to target width; runtime range check if not provable at compile time |
| Sign-change | no (`as`) | Explicit conversion; checked at compile time if CTV |

The compiler discharges range proofs at compile time. `@fits[T][x]`
proves at compile time that `x` fits in type `T`.

## 7.7 `char` to numeric conversions

- `char` is a `u32` Unicode scalar, a subtype of `word` but not of `num`.
- Implicit: `char → u32` is not implicit; `char` is nominal, not just a
  number.
- Explicit (`as`):
  - `char → u32` reinterprets the bit pattern (same value).
  - `char → i32` uses the same bit pattern.
  - `u32 → char` requires `as` and is checked like any `as`: a value that
    is not a Unicode scalar (above `0x10FFFF`, or a surrogate) is P031 at
    compile time or traps at runtime (R013). `sigc` 0.1 ships no
    `unicode::is_char` predicate; test the bounds and the surrogate range
    (`0xD800` to `0xDFFF`) with ordinary comparisons first.
  - `char → u8` / `i8` is a checked narrowing; use `as[truncate, u8]` to
    keep only the low byte.
- The raw byte literal `b't'` is `u8` and does not convert implicitly to
  `char`; use `b't' as char` to zero-extend.

## 7.8 Compile-time folding of conversions

All conversions are evaluated at compile time when the source is a CTV
constant:

- `42 as u8` is the CTV `u8(42)`.
- `-1 as u8` is error P031: `-1` does not fit `u8`.
- `-1 as[truncate, u8]` is the CTV `u8(255)`.
- `3.14 as i32` is the CTV `i32(3)` (fraction dropped toward zero).
- `1e20 as f32` is the CTV `f32(infinity)` (overflow) with warning W020.
- `'A' as u32` is `65`.

Folding applies exactly the runtime rules: an integer value that does not
fit its target is P031, never a silent wrap; only `as[truncate, T]` keeps
low bits. Float conversions that round or overflow fold to the IEEE
result, with W019/W020 where information is lost.

## 7.9 Reinterpretation with `bitcast`

For low-level bit-preserving casts between types of the same size, use the
`bitcast` operator:

```sigma
expr x = bitcast[p, i64];  // reinterpret pointer bits as i64
```

`bitcast[value, T]` requires the source and target to have the same size
and performs no check. One exception keeps address arithmetic portable:
`i64` is the language's address integer, so on a target whose pointers are
narrower than 64 bits (arm32) a `bitcast` between `i64` and a pointer type
(`ptr[T]`, `rawptr`, `cstr`, a function pointer) converts the address: the
pointer is zero-extended to `i64`, and an `i64` is truncated to the
pointer's width. On 64-bit targets the two have the same size and the rule
changes nothing. It is an unsafe capability: it is allowed only in
`@unsafe` functions (Section 17.9.1) and inside `@asm`, and is S006 anywhere
else. Use `as` for value-preserving conversions.

## 7.10 Built-in conversion functions

These live in `std::core::math`; the table assumes `use[std::core::math]`.
There is no `std::unicode` module in `sigc` 0.1.

| Function | Purpose |
|---|---|
| `math::to_i64_saturating[x]` | `f64` → `i64`, clamped to the `i64` range (NaN becomes `0`) |
| `math::floor[x]`, `math::ceil[x]` | Round a float down / up, staying `f64` |
| `math::round[x]` | Rounds a float to the nearest whole `f64` (half away from zero) |
| `math::trunc[x]` | Truncates toward zero, staying `f64` |
| `math::to_bits[x]`, `math::from_bits[b]` | The IEEE-754 bit pattern of an `f64`, and the value back |
| `math::abs[x]`, `math::fabs[x]` | Absolute value of an `f64` |
| `math::sign[x]`, `math::copysign[mag, sgn]` | Extracts a sign, or copies one onto a magnitude |

## 7.11 Conversion summary

| From to | Implicit? | Behavior | Warning/error |
|---|---|---|---|
| `i[N]` to `i[M]` (M > N, same signedness) | yes | sign-extend | |
| `i[N]` to `i[M]` (M < N) | no (`as`) | exact if it fits; otherwise P031 / R013 | |
| `u[N]` to `u[M]` (M > N, same signedness) | yes | zero-extend | |
| `u[N]` to `u[M]` (M < N) | no (`as`) | exact if it fits; otherwise P031 / R013 | |
| signed to unsigned (same width) | no (`as`) | exact if it fits; otherwise P031 / R013 | |
| unsigned to signed (same width) | no (`as`) | exact if it fits; otherwise P031 / R013 | |
| `i[N]`/`u[N]` to `f64` | yes (N <= 32) | exact | |
| `i64` to `f64` | no (`as`) | rounds to nearest | |
| `f64` to `i[N]`/`u[N]` | no (`as`) | drops the fraction, then range-checked (R013) | |
| `f32` to `f64` | yes | exact | |
| `f64` to `f32` | no (`as`) | rounds, overflow to infinity | W020 |
| `char` to `u32` / `i32` | no (`as`) | reinterpret bits | |
| `u8` (byte) to `char` | no (`as`) | zero-extend | |
| `complex` to `f64` | no (`as`) | real part only | W019 |
| `complex` to `i64` | no (`as`) | real part to int, discards imag | W019 |
| any integer truncation intended | no (`as[truncate, T]`) | keep low bits, no range check | S095 if misapplied |

Use `as[truncate, T]` (Section 7.3.1) when truncation is intentional and
the runtime range check would be noise. The `truncate` qualifier is
visible at the cast site and suppresses the check.

All rules are defined on the canonical `int[signed, width]` form. The
parameterized widening rule (same signedness, strictly wider target)
replaces the old finite tables.

## 7.12 Error and warning codes

| Code | Scenario |
|---|---|
| S006 | Type mismatch: an implicit conversion that requires `as` |
| S095 | `as[truncate]` applied to a conversion that is not a truncation (float-to-integer, etc.) |
| W019 | Complex to scalar discards the imaginary part |
| W020 | Float narrowing overflow to infinity |
| P031 | Compile-time evaluation failure (here: a CTV conversion overflows its target) |
| R013 | Runtime cast range check failed (`as` on a value that does not fit) |

# Chapter 8: Assignment Semantics

Chapter 3 defined assignability, whether a value can flow into a slot.
This chapter defines assignment, how the runtime actually writes the value
into that slot: evaluation order, copying behavior, and the distinction
between initialization and mutation.

## 8.1 Initialization versus runtime assignment

Sigma draws a hard line between declaration-time initialization and runtime
assignment.

| Context | Syntax | Semantics |
|---|---|---|
| Initialization | `expr x = 42;` (declaration), `const x: i64 = 42;`, field init `point[x = 10]` | The l-value is freshly allocated (stack, BSS, or store instance). No previous value is read. The r-value is evaluated and written exactly once |
| Runtime assignment | `set lhs = rhs;` | The l-value must already exist. The compiler resolves the address, evaluates the RHS, and performs a read-modify-write (for compound ops) or a plain store |

The rule: `set` is the only way to mutate an existing slot. The `=` in
declarative positions is initialization, not assignment.

### 8.1.1 Binding syntax

Every binding in Sigma (locals, constants, store fields, and parameters)
has one shape: the name, then an optional `: type`.

| Binding | Form | Mutable? |
|---|---|---|
| Local | `expr name = value;` / `expr name: T = value;` | no |
| Mutable local | `mut name: T = value;` | yes |
| Constant | `const name = value;` / `const name: T = value;` | never |
| Store field | `name: T;` / `mut name: T;` / `name: T = default;` | with `mut` |
| Parameter | `name: T` (inside a declaration's `[...]`) | no |

Each line starts with one keyword that says what the binding is: `expr`
(immutable), `mut` (mutable), `const` (compile time); `set` is the write.
`mut` alone declares a mutable binding, locally, globally, and in a `limit`
init slot (`limit[mut i = 0][...]`). The older `mut expr name` is a parse
error whose fix drops `expr`.

The type is omitted only where it can be inferred from the initializer
(`expr x = 42;` is `i64`, Section 4.4; `const W = 2 * 13;` is a CTV). Store fields and parameters always
name their type: there is no untyped field shorthand.

`set` is a reserved statement keyword, not an op: `set place = value;`
(Section 10.3). Because it is a keyword, no op or function may be named
`set`.

## 8.2 L-value evaluation (address resolution)

Assignment requires a memory address. The l-value resolver transforms a
syntactic path into a concrete byte offset: stack or frame-relative, static
BSS, or heap-relative.

| L-value syntax | Resolution steps |
|---|---|
| `x` (identifier) | If local, a stack offset from the frame pointer; if global, a static BSS label |
| `p.x` (dot) | Resolve `p` to a store instance; add the field offset for `x` |
| `arr[i]` | Resolve the array base; compute `base + i * stride(T)`. Bounds check emitted |
| `deref[p]` | Evaluate `p` to a raw address; use that address directly (no offset) |
| `deref[p, T]` | Same, but forces the access width to `sizeof(T)` |

Evaluation order for the l-value: the compiler evaluates the base and
indices left to right, but without side effects. Sigma rejects any
expression in an l-value position that contains a `set` or a call with side effects
or one that mutates state. This eliminates C-style
`arr[i++]` undefined behavior.

## 8.3 R-value evaluation and coercions

The RHS expression is evaluated to a temporary r-value (a register or stack
slot). The compiler then applies implicit coercions according to the
assignment compatibility rules of Chapter 3:

| Target type | Source type | Coercion |
|---|---|---|
| `i64` | `i32` | Sign-extend to 64 bits |
| `u64` | `u32` | Zero-extend |
| `f64` | `f32` | Extend to double precision |
| `str` | `cstr` | Compute the length via `strlen` at runtime and construct the fat pointer |
| `voidptr` | `ptr[T]` | Discard the pointee type (address only) |
| `num` (meta) | `i64` | None; `num` is abstract and cannot be assigned to. Use an explicit cast |

The r-value temporary lives only for the duration of the assignment
statement; it is not stored beyond the store.

## 8.4 Copy semantics (bitwise copy)

Sigma uses value semantics by default. Assignment copies the entire
representation of the r-value into the l-value.

| Type | Copy size | Notes |
|---|---|---|
| Primitive (`i64`, `f32`, `bool`, `char`) | `sizeof(T)` | Direct register or memory copy |
| Pointer (`ptr[T]`) | 8 bytes | Copies the address. Does not copy the pointee |
| `str` / `slice[T]` | 16 bytes | Copies the address and length. Does not copy the data |
| Owned (`own ptr[T]`, `own str`, stores with `own` fields) | as the non-owned form | *Moves*: the source binding becomes unavailable (Section 5.10) |
| Container (`array[T, N]`, `matrix`, `tensor`) | `sizeof(T) * product(dims)` | Copies the whole array; the compiler emits `rep movsb` or a loop for large copies (> 64 bytes) |
| Store (aggregate) | `sizeof(store)` | Copies every field verbatim |
| Union | `sizeof(union)` (tag + max payload) | Copies tag and payload |

Copying is the default transfer mechanism. The one exception is owned
values (Section 5.10), which are affine: assignment moves them, and the
source binding is unavailable afterward (S017). The bits moved are the
same as a copy. Only the compile-time availability of the source
differs. For large containers, use pointers (`ptr[array[T, N]]`) or slices
to avoid copying.

## 8.5 Compound assignment (read-modify-write)

Compound operators (`+=`, `-=`, `*=`, `/=`, `%=`, `&=`, `|=`, `^^=`, `<<=`,
`>>=`, and the wrapping and saturating forms such as `+%=`) lower to a
three-step sequence:

1. Load the current value from the LHS address (`sizeof(T)` bytes).
2. Apply the binary operation with the RHS, which has been evaluated before
   the load.
3. Store the result back to the same address.

These steps are not atomic with respect to hardware interrupts or other
threads. Use `@asm` with locked instructions, such as `lock add`, when
atomicity is required.

Compound operations on containers: `set arr[i] += 1` is valid; it loads
the element, increments it, and stores it back. `set arr += 1` is
invalid, since you cannot add to an array. Only scalar and primitive
l-values support compound operations.

## 8.6 Assignment to aggregates and unions

**Store (aggregate) assignment:**

- Whole-store assignment, `set p = q;`, copies the entire aggregate, all
  fields.
- Field assignment, `set p.x = 42;`, copies only that field.
- The compiler enforces field mutability: `set p.immutable = 42;`
  triggers S009 if the field lacks `mut`.

**Union assignment:**

- Assigning a concrete type `T` to a union slot sets the tag to the
  variant index and copies the payload.
- Assigning a union to a union with a different variant set is allowed only
  if the source union's tag matches a variant in the target, per the
  subtyping check of Chapter 3.
- Assigning `null` to a `T | null` slot writes `0`, with no tag, through
  the null-pointer optimization.

## 8.7 Pointer decay (array to pointer)

When an `array[T, N]` appears in an r-value context where a `ptr[T]` is
expected, it decays to a pointer to its first element:

- `expr p = arr_name;` gives `p` type `ptr[T]` with the base address.
- The length is not carried by the pointer. The catalog reserves W012
  ("array decay loses length") for this case; the current compiler does not
  emit it.
- This is the only implicit coercion for containers. For every other decay,
  use an explicit `addr[arr_name]`, which yields a pointer to the array.

Decay occurs only on assignment and argument passing, never in arithmetic
contexts.

## 8.8 Evaluation order (deterministic)

To avoid undefined behavior, Sigma fixes the order:

1. Evaluate the RHS fully to an r-value, executing all side effects.
2. Evaluate the LHS address (base and indices); this is pure and
   side-effect-free.
3. Perform the store, or the load-modify-write for compound ops.

If the RHS modifies a variable that appears in the LHS index, for example
`set arr[i] = bump[];` where `bump` increments the global `i`, the RHS
completes first, so the increment happens before the index is resolved and
the store uses the incremented value. This is
deterministic, but still confusing, so the compiler warns when the same
variable appears on both sides (W013, "self-reference in assignment").

## 8.9 `set` versus declarative `=`

| Syntax | Category | Checked at |
|---|---|---|
| `expr x = 42;` | Initialization | Compile time (semantic) |
| `const x: T = 42;` | Initialization | Compile time (constant folding) |
| `field_init (point[x = 10])` | Initialization | Compile time |
| `set x = 42;` | Runtime assignment | Runtime (generated code) |
| `set x += 1;` | Runtime read-modify-write | Runtime |

Mutability check: only `mut` locals, `mut` store fields, and elements
reached through them can appear on the left side of `set`.
Immutable `expr` bindings and `const` values trigger S009.

## 8.10 Code generation lowering

The compiler lowers assignments to SSA-like operations in sigIL:

| Sigma | sigIL (pseudocode) |
|---|---|
| `set x = 42;` | `store i64 42, ptr(i64) %x_addr` |
| `set x = y + 1;` | `%v = add i64 %y, 1; store i64 %v, ptr(i64) %x_addr` |
| `set arr[i] += 1;` | `%idx = ...; %ptr = elem ptr(array) %arr, %idx; %v = load i64 %ptr; %v2 = add i64 %v, 1; store i64 %v2, %ptr` |
| `set p.x = 42;` | `%base = load ptr(store) %p; %fptr = field ptr(store) %base, offset_x; store i64 42, %fptr` |
| `expr p = arr_name;` | `%p = addr arr_name` (thin pointer) |

## 8.11 Error codes

| Code | Scenario |
|---|---|
| S009 | Immutable binding used as a `set` target |
| S011 | RHS type not assignable to LHS type (per Chapter 3) |
| S012-S015 | Pointer escape in LHS (if the LHS carries a stack-provenance pointer) |
| W012 | Array decay loses length |
| W013 | Self-reference in assignment (LHS and RHS share a variable) |

# Chapter 9: Places (L-values)

A place, or l-value, is an expression that denotes a memory location.
Places are the targets of assignment, the operands of `addr`, and the
subjects of mutation. Every place has a type, the type of the value stored
at that location, and a storage class: stack, static, heap, or
register-promoted.

## 9.1 Place grammar

Places are a syntactic subset of expressions:

```
place ::= identifier
       | place '[' expr ']'          // array indexing
       | place '.' identifier        // field access (store instance)
       | deref '[' place ']'         // pointer dereference (place is the address)
       | deref '[' place ',' type ']' // typed dereference
       | '(' place ')'
```

Function calls, arithmetic expressions, literals, and `addr` expressions
are not places; they produce r-values.

Rules:

- The base of a field access (`.identifier`) must be a place of a store
  type, or a module. Module members are resolved at compile time and are
  not memory locations.
- The base of an indexing operation (`[expr]`) must be a place of a
  container type (`array`, `matrix`, `tensor`). The index expression is
  evaluated purely, without side effects, and must be an integer type.
- `deref[p]` requires `p` to be a place of pointer type (`ptr[T]`); the
  resulting place has type `T`. `deref[p, T]` forces the access width and
  warns (W015). In safe code, `T` must be pointer-free and no wider than
  the pointee. A pointer-bearing or wider `T` reinterprets memory and is
  allowed only inside the unsafe boundary (Section 5.15), and is S006
  elsewhere, as for `bitcast`.

## 9.2 Place resolution

The compiler resolves a place to an address (a byte offset) and a type
during semantic analysis. The address is not a runtime value; it is a
symbolic location: a stack slot, a BSS label, or a derived offset.

| Place | Resolution |
|---|---|
| Local variable `x` | Stack offset relative to the frame pointer (`rbp - offset`) |
| Global variable `g` | Static label `var_g` (BSS or `.data`) |
| Store instance field `p.x` | Instance base + field offset (constant) |
| Array element `arr[i]` | Base address + `i * stride(T)`; bounds check inserted if `arr` is statically sized |
| Deref `deref[p]` | Address computed from `p` (runtime) |
| Register-promoted variable | No memory location; the compiler treats it as an SSA value, and a `set` on a promoted `mut` produces a new SSA version |

Compile-time constant addresses: globals and store fields have fixed
offsets known at link time, so the compiler folds `addr[global]` to a
constant CTV.

Place evaluation order: the base and indices are evaluated left to right,
but must be pure, with no side effects. If a place expression contains an
impure operation, such as `arr[f[]]` where `f[]` modifies state, the
compiler rejects it with S045.

## 9.3 Storage classes

| Class | Lifetime | Allocation | Example |
|---|---|---|---|
| Stack | Function activation | Frame-relative | Local `expr`, `array` declared inside a function |
| Static | Program lifetime | BSS / `.data` | Top-level `const`, `expr`, global `array` |
| Heap | Dynamic (malloc) | mmap / sbrk | `malloc.alloc` result |
| Register | Function activation | CPU register (promoted) | Locals whose address is never taken |
| Literal | Program lifetime | `.rodata` | String literals and constants; not mutable; taking `addr` of a literal is disallowed except for strings |

Mutability by storage class:

- Stack and static places are mutable only if declared with `mut`
  (`mut`).
- Heap places are mutable: the pointer itself is an r-value, and the
  pointee can be mutated through `deref`. Moving an owned value out of a
  heap place requires `take` or `swap` (Section 5.10).
- Register promotion does not change mutability: it is an optimization,
  undone (the variable is demoted to the stack) as soon as an address is
  needed.
- Literal places are immutable; `set` on a literal is an error (S009).

## 9.4 L-value to r-value conversion

When a place appears in an r-value context, an expression requiring a
value, the compiler loads the value from that location. This is implicit:

```sigma
expr x = y + 1;   // 'y' is a place, loaded as an r-value
```

Rules:

- The load size is determined by the place's type.
- If the place is `ptr[T]`, loading it yields the pointer value, not the
  pointee.
- If the place is a container (`array`, `matrix`), loading it copies the
  entire container; this is expensive, as Chapter 8 noted.
- The conversion is not performed on the left-hand side of an assignment;
  that side remains a place.

The `addr` operator explicitly produces an r-value, the address, without
loading the value.

## 9.5 Mutability and `set`

The `set` statement assigns a new value to a place:

```
set place = expr;
set place += expr;   // compound
```

Requirements:

1. The place must be mutable:
   - a stack local declared `mut`, or an element of an array (array
     elements are mutable through indexing);
   - a store field declared `mut`;
   - a dereference of a pointer to a mutable type. Deref always yields a
     mutable place, though the compiler may warn if the pointee is const in
     the source.
2. The RHS type must be assignable to the place's type (Chapter 3).
3. The place must not be a literal or a `const` (S009).

Compound assignments load the place, apply the operator with the RHS, and
store back; the compiler emits a single read-modify-write sequence.

## 9.6 Taking address

`addr[place]` returns a pointer to the place:

```sigma
expr p = addr[x];   // p is ptr[i64] (if x is i64)
```

Rules:

- The result type is `ptr[T]`, where `T` is the type of the place.
- For stack places, `addr` yields a thin `ptr[T]`; any bounds are compile-time
  information in the type, not runtime metadata.
- For globals, `addr` yields a static address, a constant CTV.
- For deref places, `addr[deref[p]]` is equivalent to `p`, the original
  pointer.
- Escape restrictions: if the place is on the stack, `addr` is subject to
  escape analysis (S012-S015, Chapter 5). The pointer cannot be returned,
  stored globally, passed to unknown functions, or stored through `deref`.

## 9.7 Place depth and nested access

Places can be nested:

```
p.x.y          // field of field (p.x is a store instance, y is a field)
arr[i].x       // array of stores, then field
p.x            // p: ptr[S]: the field x of the store p points to
arr[i][j]      // multi-dimensional array (sugar for arr[i * cols + j])
```

Field access looks through exactly one pointer. When `p` is a `ptr[S]`,
`p.x` is the field `x` of the store `p` points to, as a value and as a place
(`set p.x = 1;` stores through `p`). It is the same place as `deref[p].x`;
the explicit form is not needed and the tree does not use it. Only one level
is traversed: through a `ptr[ptr[S]]`, `pp.x` is C028, and the code says
`deref[pp].x`, so every extra hop stays visible. `deref[p]` itself is still
how a whole value is read or written through a pointer:

```sigma
set p.value = 5;        // one field, through p
set deref[p] = node[value = 5, next = null];   // the whole store
expr copy = deref[p];   // a whole-value load
```

Each step resolves the base to a place, then applies the next accessor; the
type of the base determines whether `.` or `[]` is valid. You cannot take
the address of a nested place that involves a computed index unless the
index is pure, so that the address is well-defined.

## 9.8 Register promotion and demotion

The compiler may promote any local variable whose address is never taken
to a register, giving it no memory slot; writes to a promoted `mut`
become new SSA values. If the variable's address is taken (`addr[x]`),
promotion is disabled and it becomes a stack slot. Once demoted, the variable stays in
memory for the rest of its scope, which ensures consistent addresses.

## 9.9 Places in `match` and `if`

In `match`, the scrutinee is an r-value and is evaluated once. Each binding
a pattern introduces is an **immutable snapshot** of the corresponding
payload or field, taken when the arm is selected. A binding is never a
place inside the scrutinee:

- `addr[binding]` yields a `PROVENANCE_STACK` pointer to the snapshot,
  never a pointer into the union (Section 5.9.2).
- Writes made during the arm, directly or through an alias, never change
  a binding's value or type.
- To change the union, assign to it as a whole (Chapter 12).

*Implementation note (as-if rule):* the compiler may skip the copy and
read the payload in place when it can show locally that the scrutinee
cannot change during the arm. That holds when the scrutinee is an `expr`
or `const` binding, or a `mut` local whose address is never taken
and which the arm never assigns. Otherwise it copies. The copy is at most
`max_size(T_i)` bytes. A payload of affine type (an `own` pointer or an
owning store, Section 5.10) is never copied; matching on it moves it, so
the scrutinee must be a local binding, a temporary (such as a call
result), or a `take[...]`.

In `if` conditions, the condition is an r-value that must evaluate to
`bool`. A test such as `p != null` narrows `p` for the guarded block under
the same rule: narrowing is trusted only where no write to `p` can
intervene. Everywhere else, the compiler keeps the check (Section 12.6).

## 9.10 Place-related error codes

| Code | Scenario |
|---|---|
| S009 | Attempt to assign to an immutable place |
| S011 | RHS type not assignable to place type |
| S012-S015 | Scoped pointer escape (a stack or borrowed address used unsafely, Section 5.9) |
| S017-S019 | Use after move, use after invalidation, exclusivity violation (Sections 5.10-5.11) |
| S023 | Read of a binding that is neither definitely initialized nor zero-valid (Section 5.14) |
| S045 | Impure expression in a place index (side effects in a subscript) |
| W012 | Array-to-pointer decay (`array` used as an r-value where a pointer is expected) |
| W015 | Typed dereference (explicit width override) |

# Chapter 10: Statements and Control Flow

A statement is executed for its effect: it mutates state, transfers
control, or performs I/O. This chapter defines every statement in the
language and then describes how the compiler translates
structured control flow into a control flow graph (CFG) and on to sigIL.

## 10.1 Statement categories

| Category | Statements |
|---|---|
| Declarations | `expr`, `const`, `store`, `func`, `op`, `pred`, `type`, `use` |
| Mutations | `set` (assignment), compound assignment |
| Control flow | `if` / `elif` / `else`, `guard`, `limit` (loop), `match`, `break`, `continue`, `return` |
| Invocation | `f[args];` and `p.op[args];` (call statements) |
| Execution control | `halt`, `return` |
| Blocks | `{ ... }` (grouping) |

## 10.2 Expression statements

Any expression followed by a semicolon is a statement; its value is
discarded.

```sigma
x + 1;          // pure arithmetic, value discarded (warning W026)
io::out["hi"];   // impure, value discarded (intentional)
```

If the expression is pure and has no side effects, the compiler emits
warning W026: a literal, a name, an operator over those, or a call to a
`pure` function (with no `inout` parameter) on such operands. Bind the value
or drop the statement.

## 10.3 `set` — assignment and mutation

`set` is the only way to mutate an existing memory location
(Chapter 15).

```
set place = expr;
set place += expr;   // compound
set place -= expr;
set place &= expr;   // bitwise compound
...
```

Semantics:

1. Evaluate the RHS fully.
2. Resolve the place's address.
3. For plain assignment, store the RHS value.
4. For compound, load the current value, apply the operator, and store the
   result.

The place must be mutable (S009). `const`, immutable `expr`, and immutable
store fields are disallowed.

## 10.4 `return` — returning from a function

`return expr;` exits the current function and returns `expr` as the
function's result:

```sigma
func add[a: i64, b: i64] return[i64] {
    return a + b;
}
```

Void return: `return;` (or `return void;`) exits a function with no return
value.

Implicit return: if a function's last expression is not followed by a
semicolon, it becomes an implicit return:

```sigma
func double[x: i64] return[i64] {
    x * 2          // implicit return
}
```

`return` can appear anywhere inside a function body, including inside `if`,
`limit`, and `match`. Semantic checks: the return type must match the
function's declared return type (S006), and in a non-void function every
path must end with a `return` or `halt` (S057, missing return path).

A `return` needs a function to return from. Module-level code has none, so a
`return` in a top-level initializer's block or `match` arm is S124.

## 10.5 `break` — exiting a loop

`break;` exits the innermost loop immediately, transferring control
to the statement after the loop:

```sigma
limit[i = 0][i < 10][i += 1] {
    if[i == 5] { break; };   // exits loop at i = 5
}
```

Restrictions:

- `break` can appear only inside a loop (S010).
- `break` inside nested `if` or `match` still affects the innermost loop.

## 10.6 `continue` — start the next iteration

`continue;` skips the rest of the current iteration and transfers control to
the innermost loop's update point:

```sigma
limit[i = 0][i < 10][i += 1] {
    if[i % 2 == 0] {
        continue;   // run the step, then test the condition again
    };
    // process the odd value here
}
```

For `limit`, the step expression runs before the next condition check. For
`over`, the index advances before the next range check. Defers registered in
the current iteration's scopes run before control transfers. A `continue`
inside nested `if`, `match`, or `catch` affects only the innermost loop.
Using `continue` outside a loop is S010.

### 10.6.1 `guard` — validate and exit

`guard[condition] else { failure }` checks a condition and continues with the
next statement when it is true. The `else` block handles the failure path and
must terminate on every path:

```sigma
func positive[x: i64] return[i64] {
    guard[x > 0] else {
        return 0;
    };
    return x;
}
```

The condition is evaluated exactly once. The failure block may `return`,
`break`, `continue`, or `halt`, or diverge through an infinite loop. A failure
block that can fall through is rejected with S088. `guard` does not itself
terminate the successful path and does not introduce a new scope around the
statements that follow it.

## 10.7 `halt` — immediate termination

`halt;` terminates the program immediately with exit
code 1:

```sigma
if[error_condition] {
    halt;   // abort
};
```

`halt` does not unwind the stack or call destructors; it is a raw abort,
like `exit(1)`. It is used for fatal errors where recovery is impossible.
The compiler lowers it to the runtime's exit path; the sigIL instruction
also spelled `halt` is something else, an unreachable trap (Section
29.4.1).

## 10.8 `if` / `elif` / `else` — conditional branching

The conditional chain selects the first branch whose condition is true:

```sigma
if[x > 0] {
    io::out["positive"];
} elif[x == 0] {
    io::out["zero"];
} else {
    io::out["negative"];
};
```

Semantics:

1. Evaluate the condition expression. It must be `bool`; an integer
   condition is S004 (write the comparison, such as `x != 0`).
2. If true, execute the body and skip the rest of the chain.
3. If false, move to the next `elif` or `else`.
4. The entire chain is a single statement, terminated by `;`.

`if` statements can be nested arbitrarily.

## 10.9 `limit` — general-purpose loop

The `limit` loop is Sigma's primary looping construct. The number of
bracket groups after `limit` picks the form:

```sigma
limit { ... }                    // forever: leave with break or return
limit[x > 0] { ... }             // while
limit[x > 0][x -= 1] { ... }     // while, with a step after each pass
limit[i = 0][i < 10][i += 1] {   // [init][condition][step]
    body
}
```

| Slot | Syntax | Optional? |
|---|---|---|
| init | `i = 0`: declares a loop variable, shorthand for `mut i = 0` | only in the three-group form, where it is required |
| condition | `i < 10` (a `bool`) | yes: `limit { }`, or an empty `[]`, loops forever |
| step | `i += 1`: an assignment, with `set` implied | yes |

The init and step slots are the only places where an assignment is written
without `set`: the slot itself says what kind of statement it holds. With
one or two groups the first is always the condition, so a binding there is
an error; an init needs the full `[init][cond][step]` form. The three-group
form needs an init: an empty one (the old `limit[][c][s]`) is a parse error
that names the shorter form.

Semantics:

1. Evaluate the init block once, if present.
2. Evaluate the condition expression. If false, exit the loop.
3. Execute the body.
4. Evaluate the step block.
5. Return to step 2.

For-loop style:

```sigma
limit[i = 0][i < 10][i += 1] {
    io::out[int][i];
}
```

While-loop style:

```sigma
limit[x > 0][x -= 1] {
    io::out[int][x];
}
```

Infinite loop:

```sigma
limit {
    // loop forever; use break to exit
};
```

Variables declared in the init slot are scoped to the loop body and are not
visible after the loop.

### 10.8.1 Bounds-checked iteration (`over` / `to` / `until`)

For iterating over memory collections and ranges, the bounds-checked
iteration forms `over`, `to`, and `until` are provided as sugar:

```sigma
over[i = 0 to 10] { ... }       // i runs 0..10 inclusive, bounds-checked
over[i = 0 until n] { ... }     // i runs 0..n-1; zero times when n = 0
```

`to` includes its bound; `until` excludes it, so `over[i = a until b]`
runs `b - a` times and not at all when `a = b`. Prefer `until` for counts
and lengths: `to len - 1` underflows when an unsigned length is 0.

Modifiers refine the iteration:

```sigma
over[i = 0 to 100 step 2] { ... }    // 0, 2, 4, ..., 100
over[i = 10 to 1 reverse] { ... }    // 10, 9, 8, ..., 1
over[i = 10 until 0 reverse] { ... } // 10, 9, ..., 1
```

Slices (Section 2.2.4) iterate by index with their runtime length as the
bound:

```sigma
over[i = 0 until data.length] {
    process[data[i]];  // bounds proven: the check on data[i] is elided
}
```

The length of an array, slice, or `str` is written `x.length`, `x.len`, or
`len[x]`; the three spellings are equivalent (`u64` at run time, a
compile-time constant for a fixed-size array).

The elision relies on `data` staying valid for the whole loop. If the body
invalidates `data`'s root, for example by lending the owning vector to an
`inout` op, the next `data[i]` is S018 (Section 5.11). The check is never
silently wrong.

An `over` loop lowers to a `limit` loop whose bounds are checked against
the collection's known length, and it is the recommended form whenever the
iteration is over an `array`, `matrix`, `tensor`, `str`, or `slice` whose
bounds the compiler knows or that is a `str` / `slice` with a runtime
length. Range values
(`range[T]`, Section 6.10) are planned to drive comptime iteration the
same way; `sigc` 0.1 has no range value yet (Appendix D.5.5).

## 10.10 `match` — exhaustive pattern matching

`match` evaluates an expression and selects the first branch whose
pattern matches. It is an expression: it returns the value of the
selected branch.

```sigma
match result {
    Ok[value] => value,
    Err[error] => handle_error[error],
}
```

The core rule: **every possible value state must either be handled
explicitly or the compiler rejects the program.** There is no implicit
default case; a missing state is error S041, which names what is missing.
`match` is the only multi-way branch; there is no separate `switch` or
type switch.

### 10.9.1 Patterns

| Pattern form | Syntax | Applies to |
|---|---|---|
| Variant | `Ok[x]`, `Err[e]`, `Red`, `None` | store enums (Chapter 14), unions (Chapter 12) |
| Literal | `0`, `1`, `"start"` | numeric, bool, str constants |
| Range | `0..12` (inclusive) | ordered types |
| Boolean | `true`, `false` | both states must be covered |
| Tuple | `(0, 0)`, `(x, y)` | tuples (shape tracked statically) |
| Array | `[0, 0, 0]`, `[x, y, z]`, `[x, ..rest]`, `[]` | fixed arrays; slices support `[]` and `[x, ..rest]` |
| Alternatives | `1 \| 3`, `Red \| Green` | literal and variant patterns; the arm runs when any alternative matches |
| Wildcard | `_` | all remaining values not previously matched |
| Binding | bare identifier | binds an immutable snapshot of the matched value (Section 9.9) |
| Guard | `pattern where condition` | any pattern; condition must be pure `bool` |

Arms are separated by `,` (or `;`). The separator may be left out after
an arm that ends in `}` and after the last arm. In a pattern, `|` always
separates alternatives; to match a bitwise or of constants, name it with
a `const`.

A bare identifier is a constant pattern when it names a constant in
scope, compared by value, and a binding otherwise. A misspelled constant
therefore binds and matches everything, so the compiler warns (W039)
when an ALL-CAPS name binds and when any arm follows an unguarded
catch-all (`_` or a binding), since that arm can never run.

Bindings exist only inside their branch:

```sigma
match packet {
    Data[count, buffer] => process[buffer, count],
    Empty               => nothing[],
}
```

Guards refine but never replace exhaustiveness. The compiler cannot
assume a guarded branch covers values that fail the guard:

```sigma
match x {
    y where y > 0 => positive[y],
}
// S041: missing values: x <= 0
```

Range coverage is verified arithmetically. On a finite domain the check
is exact:

```sigma
match x {            // x: u8
    0..100 => a[],
}
// S041: missing values: 101..255

match b {            // b: bit has exactly two values
    0 => off[],
    1 => on[],       // fully covered; no wildcard needed
}

match age {
    0..12 => child[],
    13..19 => teen[],
    _      => adult[],   // explicit wildcard closes the domain
}
```

Booleans require both states unless a `_` is present:

```sigma
match enabled {
    true  => start[],
    false => stop[],
}
```

### 10.9.2 Typed branches

All branches must produce compatible types; the match's type is the
common type of its arms:

```sigma
const result =
match x {
    0 => 10,
    1 => 20,
};   // result : int
```

```sigma
match x {
    0 => 10,
    1 => "hello",
}
// S006: branch type mismatch: int != str
```

As a statement, a match may discard its results; each arm then behaves as
if it produced `void`. Branches have no fallthrough and need no `break`:
exactly one branch runs.

When a match is used as a value, each arm that does not leave (`return`,
`break`, `halt`) must be an expression with a value. A block arm, a
statement arm, and an `if` arm have none, because blocks and `if` are
statements (Sections 10.7, 10.12), so each is S006 there. A match
statement whose arms all leave is itself a terminator (Section 10.13).

### 10.9.3 Compile-time matching

Types are compile-time values (Section 1.2.1), so `match` can dispatch on
them inside comptime contexts:

```sigma
@comptime {
    match typeof[T] {
        num    => generate_numeric[],
        array  => generate_array[],
        _      => error[],
    }
}
```

This gives type-directed code generation through the same mechanism as
value dispatch — no macros, no separate reflection system. Matching on a
CTV union extracts payloads during folding:

```sigma
match u { i64 => u, _ => 0 }   // yields the payload when u folds to an i64
```

Semantics:

1. Evaluate the discriminant expression once.
2. Test arms in source order; execute and yield the first branch whose
   pattern matches (and whose guard passes).
3. If no arm matches, the program does not compile: exhaustiveness was
   checked statically (S041). A runtime miss is impossible by
   construction.

The discriminant must be a concrete type, not `sym` or `any` (S058). An
empty match is S016. For unions, `match` remains the safe payload-access
mechanism (Chapter 12). Dense integer matches lower to jump tables
(Section 10.18).

### 10.9.4 Recursion base cases (`base`)

For declarative recursion, a `base` clause expresses the exit condition of
a recursive function:

```sigma
func factorial[n: int] return[int] {
    base[n -> 0] { return 1; };
    return n * factorial[n - 1];
};
```

`base[n -> 0]` declares that when `n` reaches `0`, the body of the clause
executes instead of recursing; it is sugar over an ordinary `if` guard.
The clause is planned, not implemented: `sigc` 0.1 reports S006 ("This
statement is not supported yet") for it (Appendix D.5.5). Write the guard
out:

```sigma
func factorial[n: int] return[int] {
    if[n == 0] { return 1; };
    return n * factorial[n - 1];
};
```

## 10.11 Call statements

A function call followed by `;` is an expression statement (Section 10.2):
the function runs and its return value, if any, is discarded.

```sigma
add[10, 20];          // call function, discard result
math::abs[-5];         // qualified call
```

There is no call keyword. Sigma once had `eval f[args];`; the keyword is
gone, and `eval` is an ordinary name. The old form is a parse error that
says to drop the word. Calls get no special status as statements: the
effect system (Chapter 17), `pure`/`isolated`/`@unsafe` markers, `inout` at
the call site, and W026 do the auditing. A call to a `pure` function whose
value is thrown away is W026. A symbolic formula is evaluated with the
`@eval` intrinsic (Section 21.4).

## 10.12 Store operation calls

A store-bound operation (Chapter 14) is called like any function, as a
statement or in an expression:

```sigma
point.reset[];             // global instance
p.move[5, 3];              // local instance
expr x = p.get_x[];        // an op that returns a value (Section 15.5)
```

`op` appears only where an operation is declared (Section 13.1.1). Sigma
once required `op p.move[5, 3];` for a call statement; that form is now a
parse error that says to drop the word.

## 10.13 Blocks

A block groups multiple statements into a single compound statement and
introduces a new scope (Chapter 19):

```sigma
{
    expr x = 10;
    io::out[int][x];
}
```

Variables declared inside a block are scoped to that block and cannot be
accessed outside it.

## 10.14 Terminator requirements

Every function must end with a terminator (S057): `return`, `halt`, or an
infinite `limit` loop. An `if` / `elif` / `else` chain that is the last
statement of a function must have an `else` arm that terminates, or the
compiler checks that all paths terminate. Sigma does not allow control to
fall off the end of a function; there is no implicit fall-through.

## 10.15 Dead code elimination

The compiler may eliminate code that is unreachable, such as code after
`return` or `halt`. This is an optimization, not a semantic requirement.
Code after a `return` or `halt` that is statically unreachable emits
warning W027.

## 10.16 Control flow graphs

Every function body is represented internally as a CFG of basic blocks.
Each block ends with exactly one terminator instruction:

| Terminator | Target |
|---|---|
| `jmp` | Unconditional branch to one block |
| `jnz` | Conditional branch to two blocks (true / false) |
| `ret` | Returns from the function |
| `halt` | Aborts the program |

Block formation: each statement that is not a terminator is placed in the
current block; `if`, `limit`, `match`, and `break` create new blocks and
branch terminators. The compiler ensures all paths terminate (S057).

## 10.17 Lowering `if` / `elif` / `else`

An `if` / `elif` / `else` chain lowers to a diamond CFG:

```sigma
if[x > 0] { A } elif[x == 0] { B } else { C }
```

```
Block0:
    %cond1 = csgt x, 0
    jnz %cond1, BlockA, Block1
Block1:
    %cond2 = ceq x, 0
    jnz %cond2, BlockB, BlockC
BlockA: ... jmp BlockEnd
BlockB: ... jmp BlockEnd
BlockC: ... jmp BlockEnd
BlockEnd: (merge point)
```

The compiler inserts a merge block if subsequent code uses values from the
branches, via phi nodes in SSA. Short-circuiting `&&` and `||` are lowered
to conditional branches, not to the `and` / `or` instructions, which are
bitwise on booleans (Section 10.19).

## 10.18 Lowering `limit` loops

The `limit` loop lowers to pre-header, header, body, and exit blocks:

```
BlockInit:      // executes init once
    (init statements)
    jmp BlockHeader
BlockHeader:    // loop header
    %cond = eval condition
    jnz %cond, BlockBody, BlockExit
BlockBody:      // loop body
    (body statements)
    jmp BlockStep
BlockStep:      // step executes after body
    (step statements)
    jmp BlockHeader
BlockExit:      // after loop
```

Variables declared in init are live only in the loop's body and step; the
compiler tracks their SSA lifetimes. A `break` statement emits a `jmp` to
the loop's exit block and is valid only within a loop (S010). A `continue`
statement emits a `jmp` to the loop's update block, so `limit` still executes
its step and `over` still advances its index.
`limit { }`, the infinite loop, has no condition: the header jumps
directly to the body, and no exit block is generated unless a `break`
exists.

## 10.19 Lowering `match` (sequential checks and jump tables)

`match` lowers to either a chain of equality checks or a jump table,
depending on the pattern set. Exhaustiveness means every lowering is
total: the default edge of a jump table is unreachable by construction,
not a runtime panic path.

Sequential checks (default):

```sigma
match x {
    0      => A,
    1      => B,
    2      => B,
    10..20 => C,
    _      => D,
}
```

```
%disc = eval x
Block0:
    %c0 = ceq %disc, 0
    jnz %c0, BlockA, Block1
Block1:
    %c1 = ceq %disc, 1
    jnz %c1, BlockB, Block2
Block2:
    %c2 = ceq %disc, 2
    jnz %c2, BlockB, Block3
Block3:
    %c3 = csge %disc, 10
    %c4 = csle %disc, 20
    %c5 = and %c3, %c4
    jnz %c5, BlockC, BlockD
...
```

Jump-table optimization: applicable when the discriminant is an integer
or `char` of at most 64 bits, no arm has a guard or a range pattern, every
arm other than a final catch-all (`_` or a binding) is a constant (or a
`|` list of constants), there are at
least 4 constant values, and the values are dense (max minus min <= 256
and density at least 25%). When two arms name the same value the first
wins. The frontend widens the discriminant to `i64` (sign-extending a
signed integer, zero-extending an unsigned integer or a `char`), subtracts
the minimum, and ends the block with the sigIL `switch` terminator
(Section 29.4.1). The terminator carries the bounds check, so there is no
separate comparison; every value outside the table, and every hole in it,
goes to the default edge (the catch-all arm, or the unreachable halt when
there is none):

```
Block0:
    %w   = sext i32 %disc to i64
    %idx = sub i64 %w, 10                 // 10 is the lowest value
    switch %idx, BlockDefault, BlockA, BlockB, BlockB, BlockDefault, BlockC
```

Range patterns, guards and `str`, `bool` and union discriminants are always
lowered to sequential tests; they do not participate in jump tables.

## 10.20 Short-circuit lowering

`a && b` lowers to branches rather than a single `and` instruction, which
would evaluate both operands:

```
Block0:
    %ca = eval a
    jnz %ca, Block1, BlockEnd  // if a is false, skip to end (result false)
Block1:
    %cb = eval b
    jmp BlockEnd
BlockEnd:
    %result = phi @Block0 0, @Block1 %cb
```

`a || b`:

```
Block0:
    %ca = eval a
    jnz %ca, BlockEnd, Block1  // if a is true, skip to end (result true)
Block1:
    %cb = eval b
    jmp BlockEnd
BlockEnd:
    %result = phi @Block0 1, @Block1 %cb
```

The phi node merges the result of the short-circuit.

## 10.21 Return and termination analysis

The compiler performs exhaustive path analysis to ensure every execution
path terminates with `return`, `halt`, or an infinite loop:

1. Build the CFG.
2. Walk all paths from the entry block.
3. If a path reaches the end of the function without a terminator, report
   S057.
4. If `break` or `continue` appears outside a loop, report S010.

## 10.22 `halt` as a terminator

`halt` is a terminator. It emits a direct jump to a runtime abort routine,
or an inline `ud2` / `hlt` instruction. No code after a `halt` is
generated.

## 10.23 Interaction with scope and locals

Control-flow constructs introduce new scopes. Variables declared inside one
arm are not visible outside the construct (Chapter 19). SSA handles the
lifetimes of locals, and the compiler inserts phi nodes at merge points for
values that cross block boundaries:

```sigma
if[cond] {
    expr x = 10;
} else {
    expr x = 20;
};
// x is not visible here (error)
```

The correct pattern declares the variable before the construct and mutates
it inside:

```sigma
mut x = 0;
if[cond] { set x = 10; } else { set x = 20; };
// x is visible
```

## 10.24 Statement-related error and warning codes

| Code | Scenario |
|---|---|
| S009 | `set` on an immutable target |
| S010 | `break` or `continue` outside a loop |
| S124 | `return` outside a function |
| S057 | Missing `return` / `halt` in a non-void function |
| S058 | `match` discriminant is `any` or `sym` (must be concrete) |
| S006 | Return type mismatch |
| W026 | Expression statement with no side effects (value discarded) |
| W027 | Unreachable code after `return` / `halt` |

## 10.25 Control flow summary

| Construct | Purpose | Terminator? | Scope |
|---|---|---|---|
| `if` / `elif` / `else` | Conditional execution | no | each branch has its own scope |
| `limit` | Loop | no (must be broken or exited) | init variables scoped to the loop |
| `match` | Value dispatch | no (must have default or cover all cases) | each arm has its own scope |
| `return` | Exit function | yes | exits the current function |
| `break` | Exit loop | no (continues after the loop) | exits the innermost loop |
| `continue` | Skip iteration | no (starts the next iteration) | advances the innermost loop |
| `guard` | Validate a condition | no (success continues) | failure branch must leave the current flow |
| `halt` | Abort program | yes | terminates the entire program |
| `{ ... }` | Block (scope) | no | introduces a new scope |

# Chapter 11: Calls

A call is an invocation of a callable entity: a function, a predicate, or a
store operation. Calls can appear as statements (`f[args];`, store
operations included) or as expressions when they return a value. This
chapter defines how the compiler resolves, validates, and generates code
for every call site.

## 11.1 Call categories

| Category | Syntax | Evaluation context |
|---|---|---|
| Direct function call | `add[10, 20]` | Expression or statement |
| Indirect (function pointer) | `fp[10, 20]` | Expression or statement |
| Store operation (global instance) | `point.move[5, 3]` | Expression or statement |
| Store operation (instance) | `p.move[5, 3]` | Expression or statement |
| Qualified module call | `math::abs[-5]` | Expression or statement |
| Field call (function pointer in a field) | `p.handler[10, 20]` | Expression or statement |

## 11.2 Name resolution at the call site

The compiler resolves the target name according to Chapter 19 (scope and
name lookups).

**Unqualified call (`f[args]`):**

1. Check the current block and function locals. If `f` is a local `expr`
   or parameter whose type is callable (`func[...]`), it is an indirect
   call.
2. Check the current module scope. If `f` is a `func`, `pred`, or
   selectively imported name (`use[item from path]`), it is a direct call.
3. Otherwise, error C020.

**Qualified call (`a.b[args]` or `a.b.c[args]`):**

1. Resolve `a` (the base).
2. If `a` is a module, look for `b` as a public member (`func`, `pred`, or
   store op) and call it.
3. If `a` is a store instance, look for `b` as a public field containing a
   function pointer, or as an `op` name (a call with the implicit
   self instance).
4. If `a` is a store name (a type), look for `b` as a static op, calling
   with that store as the instance.
5. If `a` is a nested chain (`p.inner.f`), repeat step 3 for each level.

Neither module paths nor instance field paths have a depth limit:
`a.b.c.d` and `p.outer.mid.leaf` resolve the same way.

## 11.3 Visibility

Module-level functions and ops:

| Visibility | Callable internally? | Callable externally? |
|---|---|---|
| public (default) | yes (unqualified) | yes (qualified via module name) |
| private | yes (unqualified) | no (C040) |

Store fields holding function pointers are private by default and cannot be
accessed from outside the store's module. A public field can be read and
called externally (`p.handler[args]`). `op` declarations within a store are
always callable from outside when the store instance is accessible; to hide
an op, keep the store itself private to the module.

Store instances: a local instance `p` is accessible only within its scope;
a global instance is accessible anywhere.

## 11.4 Internal versus external references

| Context | Resolution |
|---|---|
| Internal (same module) | Plain name lookup (`f`, `store.op`) |
| External (imported module) | Qualified path (`math::f`, `io::out`); requires `use[module]` or `use[item from module]` |
| Store self (inside an op body) | The first parameter is the store instance; fields accessed via `self.field` |
| Global constants and variables | Referenced unqualified within the same module, qualified when imported |

Example:

```sigma
// math.sig
func square[x: i64] return[i64] { return x * x; }

// main.sig
use[math];                 // imports math
use[square from math];     // selective import

func main[] {
    expr a = math::square[5];   // qualified external call
    expr b = square[6];        // unqualified external (selective import)
}
```

## 11.5 Globals and locals in calls

When an argument is a global (a top-level `const`, `expr`, or `array`), the
compiler passes its value (for `const` and `expr`) or its address (if the
parameter expects a pointer).

Passing by value:

```sigma
const G: i64 = 42;
func print_val[x: i64] { ... }
print_val[G];   // G's value (42) is loaded and passed in a register
```

Passing by reference:

```sigma
mut global_arr: array[i32, 10];
func process[arr_ptr: ptr[i32][10]] { ... }
process[addr[global_arr]];   // address passed explicitly
```

Locals are passed by value by default. To pass a pointer, use
`addr[local]`, subject to the escape analysis of Chapter 5 (S012-S015). The
receiving parameter must be `noescape` or `inout`. View parameters (`str`,
slices, `any`) are `noescape` implicitly (Section 5.9.1). An owned value
passed by value moves into the callee.

## 11.6 Direct calls

A direct call has a statically known target label.

Codegen:

- Arguments are moved into the ABI registers, or the stack if there are
  more than six.
- `call target` (x86) or `bl target` (AArch64) is emitted.
- The return value, if any, is read from `rax` / `xmm0`.

At `-O2`, sigil compiles a direct call in tail position whose result is
returned unchanged as a jump (a tail call). The language does not
guarantee this transformation.

## 11.7 Indirect calls (function pointers)

A call through a function pointer:

```sigma
func add[a: i64, b: i64] return[i64] { return a + b; }
expr fp: func[i64, i64] return[i64] = addr[add];
expr r = fp[10, 20];
```

Codegen:

1. Load the function pointer `fp` into `rax` (x86) or `x16` (AArch64).
2. No null check: `func[...]` is never null, and a nullable
   `func[...] | null` is only callable after a proof of non-null.
3. `call rax` (x86) or `blr x16` (AArch64).

Type checking: the `fp` signature must match the call site exactly
(S007 / S008). A `func[...]` value is never null, so a call through it
needs no check; a nullable `func[...] | null` is a union, and the callee
pointer is extracted first with `as` or a `match` binding arm (a direct
`!= null` comparison is S004), exactly like a nullable data pointer.

## 11.8 Store operation calls

Syntax variants:

```sigma
point.reset[];              // global instance named 'point'
p.reset[];                  // local instance 'p'
```

Resolution:

1. The base (`point` or `p`) must be a store instance, or a store name
   referring to a global instance.
2. The member (`reset`) must be a `op` in that store.
3. The op's first parameter is the store instance; the compiler passes the
   base as the first argument explicitly.

Codegen: the op is a function that takes the instance as its first
parameter, and the call emits a direct call to the op's mangled label.
An op's return value comes back in the return register, exactly as for a
function (Section 15.5).

## 11.9 Argument evaluation order

Arguments are evaluated strictly left to right. Side effects in arguments
are allowed, such as `f[next_index[], arr[i]]` where `next_index` advances
`i`, but the compiler warns with W025 if an argument modifies a variable
used elsewhere in the argument list.
Evaluation steps:

1. Evaluate each argument expression in textual order, pushing results to
   temporaries.
2. Move temporaries to the correct ABI registers or stack slots.
3. Perform the call.

## 11.10 Type checking summary

| Check | Code | Description |
|---|---|---|
| Arity | S008 | Number of arguments equals number of parameters |
| Argument types | S007 | Each argument type is assignable to the corresponding parameter type (Chapter 3) |
| Return type (expression context) | S006 | The call's return type matches the context |
| Visibility | C040 | Private functions cannot be called externally |
| Nullable indirect call | runtime | Null check before `call rax` |

## 11.11 External variables in calls

When calling a function from an imported module, any global variables
referenced inside that function are resolved relative to that module's
scope, not the caller's. The compiler emits the correct mangled labels,
such as `var_math_PI`.

## 11.12 Call resolution flow

| Call syntax | Resolve base | Resolve member | Action |
|---|---|---|---|
| `f[args]` | local or module scope | `f` must be callable | direct / indirect call |
| `math::f[args]` | `math` is a module | `f` is a public function | direct call to `math_f` |
| `p.move[args]` | `p` is a store instance | `move` is an op or func field | pass `p` as the first arg |
| `point.move[args]` | `point` is a store type / global | `move` is an op | pass global `point` as the first arg |
| `fp[args]` | `fp` is a local variable | type must be `func[...]` | indirect call |
| `p.handler[args]` | `p` is a store instance | `handler` is a function-pointer field | load field, indirect call |

## 11.13 Error and warning codes

| Code | Scenario |
|---|---|
| S007 | Argument type mismatch |
| S008 | Argument count mismatch |
| S038 | Cannot call a non-function field (e.g. `p.x[args]` where `x` is an integer) |
| C020 | Undefined call target (name not found) |
| C040 | Private member called from outside |
| W025 | Argument side effects overlap with other arguments |

# Part III — Types in Depth

# Chapter 12: Unions and Nullability

Unions are Sigma's sum types: values that can be one of several distinct
variants. This chapter defines their construction, memory layout, safe
access, assignability, and compile-time behavior. As established in
Chapters 1 and 2, `union[T1, T2, ...]` is the type constructor, `T1 | T2`
is sugar that normalizes to it, and `optional` is not a meta-type but a
conceptual label for `T | null`.

## 12.1 General sum-type semantics

- `union` is a peer meta-type alongside `num`, `word`, `container`,
  `aggregate`, `callable`, and `ptr`.
- Variants such as `str | int` carry no absence semantics. They represent a
  value that is concretely one of several types, and a runtime discriminant
  tag identifies the active variant.
- `optional` is a convenience concept, an alias describing any union where
  one branch is `null` (`T | null`). Future syntax may provide `?T` as
  sugar for `T | null`.

## 12.2 Memory layout

A union is laid out as a discriminated union with an explicit tag byte:

```
+──────────────┬──────────────┬──────────────────────+
│  tag (u8)    │  padding     │  payload (max_size)   │
+──────────────┴──────────────┴──────────────────────+
```

| Field | Size | Alignment | Purpose |
|---|---|---|---|
| `tag` | 1 byte | 1 | Discriminant (0..N-1 for N variants) |
| `padding` | 0..7 bytes | | Aligns the payload to the max alignment of all variants |
| `payload` | max(sizeof(Ti)) | max(alignof(Ti)) | Storage for the active variant |

Total size = 1 (tag) + padding + max_payload, rounded up to max_alignment.
Alignment = max(alignof(Ti), 1).

Examples:

- `i64 | null`: max size 8, alignment 8. Layout `{ tag: u8, pad: 7,
  payload: 8 }` would be 16 bytes, but the nullable optimization of
  Section 12.3 applies.
- `str` (16 bytes) `| i64` (8): max size 16, alignment 8. Layout
  1 + 7 + 16 = 24 bytes, aligned to 8.
- `i32` (4) `| f64` (8): max size 8, alignment 8. Layout 1 + 7 + 8 =
  16 bytes.
- `u8` (1) `| bool` (1): max size 1, alignment 1. Layout 1 + 0 + 1 =
  2 bytes.

## 12.3 The nullable union optimization

`T | null` is a special case with a compact, tag-free representation where
the representation permits:

- If `T` is a pointer type (`ptr[U]`, `str`, `cstr`, `func[...]`), `null`
  is `0`, all bits zero, and valid pointer addresses are nonzero. There is
  no tag byte; the slot is just 8 or 16 bytes.
- If `T` is an unsigned integer type (`uN`), `null` is represented as `0`
  and valid values are offset by `+1`, stored as `val + 1`. The compiler
  inserts the adjustment at load and store boundaries. This lets a single
  `u64` slot encode both `null` and every 64-bit value except `UINT64_MAX`,
  whose encoding would wrap to `0`; storing a constant `uN` maximum in
  `uN | null` is S043.
- If `T` is a signed integer type (`iN`), the general tagged layout is
  used: a `+1` offset would make `-1` collide with `null`, and no other
  sentinel is free.
- If `T` is a float, char, complex, or container type, no optimization
  applies, because `0` is a valid value for these types; the general tagged
  union layout is used.

For pointers and unsigned integers, `T | null` fits in `sizeof(T)` bytes
with no tag overhead. This mirrors the old spec's null-pointer behavior while extending
it to integer nullables.

## 12.4 Construction

A union value is created by assigning a concrete variant to a union-typed
l-value:

```sigma
mut u: union[i64, str];

set u = 42;          // tag = 0 (i64), payload = 42
set u = "hello";     // tag = 1 (str), payload = fat pointer
```

Type inference:

- If `u` is explicitly typed as `union[T1, T2, ...]`, assigning `Ti` sets
  the appropriate tag automatically.
- A union value can only be stored into a slot whose type admits it (the
  same union, or a wider one). Every slot names its type, so there is no
  untyped slot in which the tag could be lost.

Constructing a union value:

```sigma
expr x: union[i64, str] = "hello";   // tag inferred from the value (str)
expr y: int | str = 42;              // `|` sugar for union[int, str]
```

## 12.5 Safe access: the `match` statement

The only way to extract the payload from a union is the `match`
statement. `match` performs a tag check and binds the payload in the
arm's scope:

```sigma
match u {
    i64 => process_int[u],   // u is an i64 inside this arm
    str => handle[u],        // u is a str here
}
```

Semantics:

1. Load the union's tag.
2. Evaluate arms in order; the first arm whose variant matches the tag
   runs, with the payload available as the bound identifier at the
   variant's type.
3. Exhaustiveness is required (S041): all variants must be covered unless
   a `_` wildcard arm is present.
4. Because exhaustiveness is static, no runtime miss path exists; there
   is no fall-through panic.
5. A catch-all binding (`v =>`) of a structural union narrows: when the
   arms before it leave exactly one variant, `v` is that variant's payload.
   With more than one left, `v` is the whole union. A union declared as an
   enum store, error set or result is nominal, so its binding stays that
   type:

```sigma
match find[key] {           // i64 | null
    null => return 0,
    v    => return v,       // v is an i64
}
```

Inside an arm, a bare variant pattern (`i64 =>`) **shadows** the
scrutinee's name with a snapshot binding of the narrowed type, as if written
`i64[u] =>`. The union variable itself is not visible in that arm, so
`set u = ...` inside it is S009 (assignment to an immutable binding). To
update the union based on its payload, bind a different name:

```sigma
match u {
    i64[n] => set u = n + 1,      // n is the snapshot; u is the union
    str    => handle[u],          // u is a str snapshot here
}
```

Restrictions:

- You cannot access the payload directly outside a `match` arm. `expr x =
  u + 1;` is S004 (arithmetic needs numbers).
- No place expression names a union payload. `u.payload` in the
  desugarings of this chapter is notation, not surface syntax. `addr[u]`
  is allowed and yields `ptr[union[...]]`, whose payload is again reachable
  only through `match`. Reinterpreting payload bytes needs `bitcast`,
  `rawptr`, or `@asm`, all of which are outside the safety checks
  (Section 5.15).
- Nested matches are allowed.

Lowering: `match` compiles to a chain of `if` / `jnz` on the tag, or a jump
table when the tag range is dense.

Beyond safe access, the compiler also rejects direct evaluation or
arithmetic on a union without matching or tag checking, as a static semantic
error. Direct access to the discriminant is available through
`expr t = u.tag`, which returns a `u8`. Assigning a concrete type sets both
the tag and the payload automatically.

### 12.5.1 Payload stability

In safe Sigma, a union's payload is never reachable through a pointer
while its tag can change. If it were, retagging would turn that pointer
into a type pun:

```sigma
mut u: union[i64, str] = 42;
match u {
    i64[n] => {
        expr p = addr[n];      // points at the snapshot, not into u
        set u = "hello";       // u now holds a str fat pointer
        set deref[p] = 0x4141; // writes the snapshot; u's str is untouched
    },
    str => {},
}
```

If `n` were a place inside `u`, the last line would overwrite the `str`
data pointer with an attacker-chosen value. Rust prevents this with
exclusive borrows. Sigma prevents it more simply: a payload has no
address, and `match` hands out snapshots (Section 9.9). The cost is one
copy of at most `max_size(T_i)` bytes. The compiler removes that copy
whenever it can show locally that the union cannot change during the arm.

The same rule covers `T | null`: the payload is taken with `match` or an
`as` conversion, since a `T | null` union is not compared with `null`
directly (S004). It also covers `store[enum]` variant fields, which are
matched with the same patterns.

## 12.6 Assignability

| Context | Rule | Runtime check? |
|---|---|---|
| Assign `T` to `union[...]` | Allowed if `T` is a variant | none, sets the tag |
| Assign `null` to `T \| null` | Allowed | none |
| Assign `union[A]` to `union[B]` | Allowed iff the normalized variant set of A is a subset of B | none, tag preserved |
| Assign `union[...]` to `T` (concrete) | Requires `as`, e.g. `u as i64` | at runtime, panic if tag != i64 (R003), unless `-C unsafe-union-cast` |
| Assign `union[...]` to `any` | Allowed | none: the `any` records the union's type id and points at the union, tag included |

Two cast forms exist for extracting a concrete value from a union:

```sigma
// Panicking cast: use when a tag mismatch is a bug (you already proved
// the tag via a match or invariant)
expr x = u as i64;            // panics (R003) if u is not currently an i64

// Checked cast: use when a tag mismatch is recoverable
expr r = u as? i64;           // Result[i64, TagMismatch]
```

The `as` form panics (R003) on a tag mismatch. It is the right choice
when the programmer has already proven the tag — for example, after a
`match` arm that bound the payload — and the cast is just extracting
that payload. The panic is the safety net: if the proof was wrong, the
program stops rather than reinterpreting the bytes.

The `as?` form never traps. It produces `Result[T, TagMismatch]`: `Ok[v]`
if the tag matches, `Err[TagMismatch]` if it does not. It integrates
with the error-handling machinery of Chapter 23 — `?` propagates the
mismatch, `catch` recovers from it, `match` handles it exhaustively:

```sigma
expr x = (u as? i64)?;               // propagate the TagMismatch
expr x = (u as? i64) catch[0];        // degrade to a default on mismatch
match u as? i64 {                      // handle exhaustively
    Ok[v]  => process[v],
    Err[e] => report[e],
}
```

`as?` is not a new operator; it is `as` returning a `Result` instead of
panicking, composed with the existing `?` postfix for propagation. The
desugaring is:

```sigma
// u as? i64 desugars to:
match u.tag {
    i64 => Ok[u.payload],
    _   => Err[TagMismatch[u]],
}
```

When the tag is already known, for example inside a `match` arm, use
the arm's binding: it is already the payload and needs no cast. The
compiler may also skip an `as` check on a union variable when no write to
it can occur between the proving `match` and the cast. It can show that
only when the union is an immutable binding, or a `mut` local whose
address is never taken and which has no `set` in between. In every other
case the check stays, because an alias may have changed the tag. Skipping
the check never changes behavior.

## 12.7 Exhaustiveness checking

The compiler ensures that every possible tag is handled:

- If a `match` has no `_` wildcard arm, it must cover all variants of the
  union.
- Duplicate variant arms are an error (S042).
- If the union type is `T | null`, covering `T` and `null` (or adding `_`)
  satisfies exhaustiveness.

Limitation: exhaustiveness is checked only for unions whose full variant
list is known statically. If the union involves `any` or an opaque type,
the compiler conservatively requires a `_` wildcard arm.

## 12.8 Compile-time folding

Unions of compile-time constants fold to tagged constant values:

```sigma
const u: union[i64, str] = 42;      // CTV: tag = 0, payload = 42_i64
const x: i64 = u as i64;            // folds to 42
```

- A `match` on a CTV union folds to the matching arm's body at compile
  time.
- If a `match` on a CTV union is non-exhaustive, it is a compile-time error
  (S041).
- CTV folding respects the offset optimization for `T | null`: `null`
  remains 0 and a value is offset.

## 12.9 Unit unions

A union with exactly one variant (`union[T]`) is degenerate: it carries no
useful tag, and the compiler treats it as an alias for `T`, eliding the
tag. This is allowed to support generic code where the variant count may be
1, and it costs no memory.

## 12.10 `void` in unions

`union[T, void]` is not allowed. `void` is uninhabited and cannot be
represented; the compiler reports S006. Use `null` for absence semantics
instead.

## 12.11 Interaction with `any`

- Assigning a union to `any` keeps everything: the `any` records the
  union type's id and points at the union, so the tag stays with the value
  (Section 5.3).
- Assigning `any` to a union is not allowed, since it would require a
  runtime cast with an unknown tag. Use `as` with a runtime check, or store
  the tag separately.

## 12.12 Error codes

| Code | Scenario |
|---|---|
| S009 | Assigning to a narrowed scrutinee inside its own arm (Section 12.5) |
| S040 | *(retired: payload access without `match` or `as` is S004; a mismatched `as` is S044)* |
| S041 | Non-exhaustive `match` (missing variants) |
| S042 | Duplicate variant arm in `match` |
| S043 | Integer nullable offset overflow |
| S044 | `as` cast on a union where the target variant is not in the union |

# Chapter 13: Function Types

Function types describe callable entities. They cover direct functions, store-bound operations, and function pointers under
a single structural type system, all members of the `callable` meta-type
(Chapter 1).

## 13.1 Core definition

A function type is a type constructor:

```
func[P1, P2, ..., Pn] return[R]
```

| Component | Description |
|---|---|
| `P1..Pn` | Parameter types (zero or more) |
| `R` | Return type. Must be concrete, `void`, or `any`; it cannot be a meta-type such as `num` |
| `n` | Arity, fixed at compile time |

Syntactic forms: `func[] return[void]` has no parameters and no return
value; `func[i32, i64] return[bool]` takes two parameters and returns
`bool`.

### 13.1.1 Declaration syntax

Functions and store operations are defined with one form:

```
[modifiers] func name[generics]?[params] return[R]? { body }
[modifiers] op   name[generics]?[params] return[R]? { body }
```

- The name follows the keyword directly; it is never wrapped in brackets.
- The parameter list is always present and always bracketed, matching the
  call syntax: a function declared `func add[a: i64, b: i64]` is
  called `add[1, 2]`. An empty list is `[]`: `func main[] { ... }`.
- Each parameter is a binding, `name: type`, the same shape used by every
  other binding in the language (Section 8.1.1).
- Generic parameters, when present, form a second bracket group *before*
  the parameter list: `func id[T][x: T] return[T]`. With two
  groups, the first is always the generic list.
- `return[R]` follows the parameter list. When it is omitted the return
  type is inferred (Section 16.1.3) or `void`.
- Modifiers come before the keyword: `pure func`, `isolated func`,
  `export func`, `effect[io] func`. Parameter modes come before the
  parameter's type: `buf: noescape ptr[u8]`, `v: inout ptr[vec]`,
  `p: own ptr[node]` (Section 5.9.1).
- `op name[params] { body }` inside a store defines an op; the call
  `store.name[args]` (Section 10.12) invokes one. The qualified name and
  the absence of a body tell the two apart.
- Every function and op has a body. There are no forward declarations:
  names resolve across the whole module regardless of order, so a
  function may be used above its definition, and the compiler never has
  to trust a promise that a body exists somewhere. The only body-less
  signatures are the ones that describe something outside the current
  code: `foreign` declarations (Section 26.4), whose bodies live in a C
  library, and the required operations of a `constraint` or `interface`
  (Sections 16.2.2 and 17.13), which a type must supply.

```sigma
func apply[f: func[i64, i64] return[i64], x: i64, y: i64] return[i64] {
    return f[x, y];
}
```

Function *types* keep the bracketed constructor form `func[P...] return[R]`
(above): a type lists parameter types only, a declaration names them.

## 13.2 Runtime representation

Function types are thin pointers: a single 8-byte code address.

- **No closure environment.** `func[...]` values are thin 8-byte code
  pointers. They do not capture variables from their lexical scope.
  Functions defined at the top level or within stores have access to
  globals, store fields, and their own parameters only.
- **No metadata.** The function's signature is known statically at the call
  site; no runtime type tag or arity information is stored on the pointer.
- **FFI-compatible.** `func[...]` is ABI-compatible with C function
  pointers on x86-64 and AArch64 (Chapter 26).

The callable type has no fat metadata: signatures are resolved statically
at the call site, no runtime type tags, bounds, or environment blocks are
attached, and thin 8-byte code pointers match standard C function pointers
across the SysV and AAPCS64 ABIs.

Closures are a distinct type with a fat `{ code, env }` representation
(Section 13.16).

## 13.3 Calling convention (ABI)

Sigma uses the System V AMD64 ABI on x86-64 and AAPCS64 on AArch64.

| Architecture | Parameter registers (integer/address) | Parameter registers (float) | Return register |
|---|---|---|---|
| x86-64 | rdi, rsi, rdx, rcx, r8, r9 | xmm0-xmm7 | rax (int/ptr), xmm0 (float) |
| AArch64 | x0-x7 | v0-v7 | x0 / v0 |

Passing aggregates (stores):

- Small aggregates (16 bytes or less) are passed by value in registers,
  using two 8-byte slots or one 16-byte slot.
- Larger aggregates are passed by reference: the caller allocates a
  temporary copy and passes a pointer. This is transparent to the
  programmer, and the hidden pointer is implicitly `noescape`
  (Section 5.9.1).

Passing containers (`array`, `matrix`, `tensor`): containers are always
passed by reference, a pointer to the first element. The callee receives a
`ptr[T]`, and the compiler inserts the decay (W012) when passing an `array` as
an argument.

Variadic functions: user-defined Sigma functions cannot be variadic; C
variadics are reachable only through FFI (Section 26.4). `io::print`
accepts any number of arguments (`io::print[x, " ", y]`) because the
compiler lowers it itself (Section 15.7). `io::out` prints one value per
call: `io::out[x]`, or `io::out[T][x]` with an explicit type (Section
25.5.2).

## 13.4 Explicit instance passing

There is no implicit `this` or hidden receiver. Store operations do not
receive an implicit
receiver pointer in registers. When you take `addr[store.op]`, the resulting
function pointer signature explicitly exposes the store instance as a
standard parameter:

```sigma
store point {
    mut x: int;
    mut y: int;
    op move[p: point, dx: int, dy: int] { ... }
}
```

Pointer acquisition and invocation:

```sigma
expr fp = addr[point.move];    // type: func[point, int, int] return[void]
fp[p1, 10, 20];            // instance 'p1' is explicitly passed as first argument
```

If a store field stores a function pointer, such as `p.cb`, invocation
requires passing the arguments explicitly with no hidden parameters
(`p.cb[p, 10]`). The compiler never synthesizes or injects arguments.

## 13.5 Indirect calls

A function pointer is a value of type `func[P1..Pn] return[R]`:

```sigma
expr fp: func[i64, i64] return[i64] = addr[add];
expr r = fp[3, 4];   // indirect call
```

Codegen:

1. Load the function pointer `fp` into a register (`rax` on x86, `x16` on
   AArch64).
2. If the pointer type is nullable (`func[...] | null`), the call is
   only reachable after a proof of non-null, so no runtime check is
   emitted either way.
3. `call rax` (x86) / `blr x16` (AArch64).

Indirect calls pass arguments in the exact same native registers as direct
calls (`rdi, rsi, rdx...` / `x0..x7`), with return values in `rax` / `x0`.
A call through a null function pointer traps at runtime with "Null pointer
dereference" (R002).

Type checking: `addr[func]` returns the exact signature of the function,
and assigning it to a different signature triggers S037. Calls through the
pointer are checked exactly like direct calls: argument count (S008) and
argument types (S007) against the pointer's signature.

## 13.6 Store-bound operations

An `op` is a function declared inside a store. It is not a standalone type;
it exists only as a member of a store.

```sigma
store point {
    op move[self: point, dx: i64, dy: i64] { ... }
}
```

The function type of a store op is `func[point, i64, i64] return[void]`:
the store instance is the first explicit parameter.

Calling an op:

- Direct: `point.move[5, 3];`, which passes `point` as the first
  argument explicitly.
- As a function pointer: `expr fp = addr[point.move];` gives `fp` the type
  `func[point, i64, i64] return[void]`, and `fp[p, 5, 3]` passes the
  instance explicitly.

Signature checking verifies that the store instance type matches the op's
first parameter.

## 13.7 Predicates as function types

A `pred` declaration is a pure boolean function:

```sigma
pred even[n: i64] = n % 2 == 0;
```

- The function type of `even` is `func[i64] return[bool]`.
- `addr[even]` produces a `func[i64] return[bool]` pointer.
- Predicates are pure by default; the compiler enforces no side effects.

## 13.8 Function pointer semantics in detail

Function pointers support binding, rebinding, indirect calls, and
higher-order passing. The rules below, carried over from the assembly
implementation, define the exact behavior.

- **Typed binds.** A typed bind such as
  `expr fp: func[int, int] return[int] = addr[add]` verifies the
  signature and reports S037 on a mismatch.
- **Untyped binds.** An untyped bind whose initializer is `addr[func]`, or
  a bare identifier that is itself a known function pointer
  (`expr g = fp;`), also registers as a func variable, so copies keep
  indirect-call semantics.
- **Func-typed store fields.** A store may declare a function-pointer
  field, write it with `set p.field = addr[f]`, read it
  (`expr fp = p.field`), and call it directly via `p.field[args]`. Direct field calls are type-checked exactly like
  func-variable calls (S007 / S008); a nullable field must be proven
  non-null before the call, like any `T | null`.
- **Consts of func type.** `const cb: func[..] return[..] = addr[add]`
  emits a `.data` qword initialized at load time and registers `cb` as a
  global func variable, so `cb[args]` calls indirectly from any function,
  and copies to locals keep indirect-call semantics. The const stays
  immutable (S009 on `set cb = ...`). A func-typed const initialized
  to `null` (`func[...] | null`) must be proven non-null before a call.
- **Store-scoped func consts.** A store body may declare
  `const cb: func[..] return[..] = addr[add]`. The constant becomes a
  store field: read it (`expr fp = reg.cb`), call it directly
  (`reg.cb[args]`, type-checked like any indirect call), or copy it to a
  local. A `func[...] | null` store const initialized to `null` is a
  nullable call target (proven non-null before a call). The pair is registered in the store-field type
  table, so writes and type checks behave like any other typed store field.
- **Store consts in store instances.** A func-typed store const can be used
  as a store-instance field initializer: `expr p = reg[cb = addr[add]]`
  stores the pointer in the instance's slot, and the dot access `p.cb`
  reads it back. A copy to a typed or untyped local
  (`expr fp = p.cb`) registers as an indirect-call target, so `fp[args]`
  dispatches through the instance's pointer; each instance can hold a
  different handler. Signature mismatches in the initializer are rejected
  (S011, the same check as store-field writes).
- **Rebindable func fields.** A constant never changes. For a handler that
  can be rebound at runtime, declare a mutable field with a default
  instead (`mut cb: func[..] return[..] = addr[add];`): `set reg.cb =
  addr[sub]` rebinds it, and `reg.cb[args]` dispatches through the current
  handler. Rebinds are signature-checked (S011 on a wrong-signature
  function).
- **Direct calls through instance fields.** A func-typed store field can be
  called directly on the instance without copying to a local first:
  `expr r = p.cb[10, 5]` resolves `p` to its store, loads the field slot,
  and dispatches. These calls are type-checked like every
  other indirect call, and they work nested inside larger expressions.
  Nested chains work too: `expr r = p.inner.cb[10, 5]` follows a
  store-typed instance field to the nested instance and dispatches through
  its func field, so arbitrary-depth chains such as `p.mid.leaf.cb[args]`
  compile to chained slot reads plus a `call rax`.
- **Non-function fields.** Invoking a non-function field, such as
  `p.inner.x[10, 5]` where `x` is an integer slot, is reported precisely as
  S038 ("cannot call a non-function field", naming the field's type).
- **Nullable func fields.** Nullable func fields (`func[...] | null`)
  resolve to union types, are exempt from S038, and stay callable; the call
  is routed through the same signature checks, so wrong-arity (S008) or
  wrong-typed (S007) arguments on a nullable func field are still caught.
- **Rebinding through chains.** `set p.cb = addr[sub]` and nested
  forms store the new function pointer into the instance slot,
  with the same S011 signature check as any field write.
- **Store-typed parameters.** Store-typed parameters register in the
  per-function instance table, so `p.cb[args]` on a parameter dispatches
  and is signature-checked just like a local instance. Store-op parameters
  follow the same pattern inside op bodies.

Func-variable registration is per-function scoped: entries are tagged with
their declaring function, so a func-typed name reused for a plain variable
in another function stays an ordinary array at its `name[args]` call
sites. Top-level func-typed globals are visible from every function.

`ptr[func[..]]` is illegal: a `func[...]` value is already a code pointer,
so a pointer to a function type is rejected (P001, with a hint). Use the
function type itself.

## 13.9 Function type equality and assignability

Function types follow strict structural equality (Chapter 3):

- `func[i64] return[void] ≡ func[i64] return[void]`: yes.
- `func[i64] return[void] ≡ func[i32] return[void]`: no.
- `func[i64] return[void]` is not assignable to `func[void] return[void]`.
- `func[noescape ptr[u8]] return[void] ≡ func[ptr[u8]] return[void]`: no.
  Parameter modes are part of the type.
- `pure func[] return[void]` is assignable to `isolated func[] return[void]`,
  but not the reverse (Section 3.3.6).

Parameter types are invariant (no contravariance) and return types are
invariant (no covariance). This keeps the type system simple and
predictable.

Nullable function pointers: `func[..] | null` is a valid type. `null` is
assignable to it, and the pointer itself is a thin 8-byte address: `0` for
null, nonzero for valid functions.

## 13.10 Higher-order functions

Function pointers enable higher-order functions:

```sigma
func apply[f: func[i64, i64] return[i64], x: i64, y: i64] return[i64] {
    return f[x, y];
};

func main[] {
    expr fp = addr[add];
    expr r = apply[fp, 10, 20];
};
```

The argument `fp` must match the parameter type exactly.

## 13.11 Function types in store fields

A store field can hold a function pointer:

```sigma
store registry {
    handler: func[i64, i64] return[i64];   // function pointer field
}

func main[] {
    expr reg = registry[handler = addr[add]];
    expr r = reg.handler[10, 20];   // direct field call
}
```

Direct field calls lower to: load the function pointer from the field, null
check if the field's type is nullable, then an indirect call with the
arguments. Assigning to the field, `set reg.handler = addr[sub];`, is
type-checked against the field's declared function type.

## 13.12 Function type inference

The compiler can infer function types in several contexts:

- `addr[func]` infers the function's exact signature.
- `expr x = addr[func];` infers `x` as the function pointer type.
- `const c: func[i64] return[i64] = addr[abs];` specifies the type
  explicitly.

If a function pointer is used in a context with ambiguous types, such as
`expr x = null;` followed by later assignment to `func[...]`, the compiler
requires an explicit type annotation: `expr x: func[i64] return[i64] = null;`.

## 13.13 The `callable` meta-type

`callable` is a compile-time-only meta-type used for generic constraints.
It unifies `func` (function declarations), `pred` (predicate declarations),
and `op` (store-bound operations referenced via `addr[store.op]`). It never
appears in runtime code, and `func[callable]` is invalid: you cannot pass a
meta-type as a parameter. Type-level constraints such as
`typeof x == callable` are used during semantic analysis to ensure a value
can be called; they do not affect codegen.

## 13.14 Limitations

- **No currying.** Function types have fixed arity.
  `func[i64] return[func[i64] return[i64]]` is allowed, since it returns a
  function pointer, but `func[i64, i64] return[i64]` cannot be called as
  `f[10][20]`.
- **No variadic types.** All parameters are explicit. `io::out` prints one
  value per call; it is an ordinary generic op, not a variadic one.

## 13.15 Error codes

| Code | Scenario |
|---|---|
| S007 | Call argument type mismatch (arg not assignable to param) |
| S008 | Call argument count mismatch (arity mismatch) |
| S037 | Typed expr bind type mismatch, function pointer signature mismatch |
| S038 | Cannot call a non-function field (e.g. `p.x[args]` where `x` is an integer) |
| S044 | `as` cast on a union to a function type not in the union |
| S063 | Implicit capture without explicit capture list |
| S064 | Illegal borrow escape (borrow-capturing closure escapes defining scope) |
| S065 | Capture of invalid binding (name not in enclosing lexical scope) |
| S066 | Forbidden func/closure conversion (non-zero-capture closure to func) |
| S067 | Closure used in FFI context without explicit adapter |
| C017 | Undeclared namespace (store not found) |
| C018 | Unresolved op (store has no matching op) |

## 13.16 Closures: environment-bearing callables

Closures are a distinct callable category from thin `func` pointers. A
closure captures variables from its lexical scope, storing them in a
compiler-managed environment alongside the code pointer.

### 13.16.1 Closure type

```
closure[P1, P2, ..., Pn] return[R]
```

The runtime representation is a fat `{ code, env }` pair: a code pointer
plus an environment pointer. This is structurally incompatible with thin
`func[...]` types.

### 13.16.2 Closure syntax

```sigma
closure[captures][params] return[R] {
    body
}
```

The capture list is mandatory, including an explicit empty list for a
closure that captures nothing:

```sigma
closure[][x: i64] return[i64] {
    return x * 2;
}
```

Capture entries identify both the source binding and the mode:

- `value[x]`: evaluate `x` once at closure creation and store a copy.
  Later mutation of the original does not affect the captured value.
- `borrow[x]`: capture a reference to `x`, but only if the compiler can
  prove the captured storage outlives every possible use of the closure.
  For stack locals, the closure must not escape the defining scope.
- `move[x]`: transfer the value into the closure environment and make the
  original binding unavailable afterward. This is the only way to capture
  an owned value (Section 5.10); `value[x]` of an owned value is S020.

### 13.16.3 Capture semantics

- Every captured identifier must exist in the immediately enclosing lexical
  environment. A closure cannot capture a name merely because it is
  referenced in the body; such a reference is a compile-time error (S063).
- Nested closures must capture from their immediate lexical scope, with
  explicit forwarding when an outer closure has already captured a binding.
  There is no hidden transitive environment construction.
- Closure capture expressions are evaluated left-to-right, once, before the
  closure value becomes visible. The closure body never re-evaluates capture
  expressions.
- The closure environment defaults to immutable bindings, independent of
  whether the original variable was `mut`.

### 13.16.4 Escape rules

- A closure with only copied/static captures is freely escapable.
- A closure containing a borrow of stack-owned state is non-escaping and
  may only be used within the owner's lifetime. Returning it, storing it in
  static/global storage, or passing it to an unknown callee is a
  compile-time error (S064). A `borrow[x]` capture is a scoped pointer
  rooted at `x`: it may be passed to a `noescape` parameter, and an
  invalidation event on `x` kills the closure (S018, Section 5.11).
- A closure passed to `thread::spawn` must be `isolated` and capture only
  sendable values (S021, Section 5.13).
- A closure with captures cannot be passed to a `foreign` function unless an
  explicit adapter function is created (S067).

### 13.16.5 Closure invocation

A closure invocation must distinguish `func` and `closure` at the type
level. A `closure[...]` invocation lowers through its environment pointer;
a `func[...]` invocation remains a normal direct/indirect call.

The source syntax remains `f[args]`, but diagnostics and types expose
which callable kind is being invoked.

A nullable closure follows the same pattern as nullable function pointers:
`closure[...] | null`, with the same rule: prove it non-null before the call.

### 13.16.6 Closure purity

A closure is pure only if its body is pure and all captured bindings are
immutable values. A closure that captures mutable/shared state is impure
even when its own syntax contains no `set`. CTE may evaluate a
zero-capture pure closure or a value-capturing pure closure only when all
captured values are CTVs and the body satisfies existing CTE limits.

### 13.16.7 Zero-capture closure to func conversion

A zero-capture closure may be explicitly converted to a thin `func` pointer:

```sigma
closure[][x: i64] return[i64] {
    return x * 2;
} as func[i64] return[i64]
```

This conversion is forbidden for closures with any captures.

# Chapter 14: Stores and Store Instances

Stores are Sigma's user-defined aggregate types. They combine data (fields) and behavior (operations) into a single, named unit.
This chapter defines the syntax, semantics, memory layout, and
instantiation of stores.

## 14.1 Store declaration

A store is declared with the `store` keyword, followed by an optional
constraint slot, a name, and a body containing field definitions and
optional operation declarations:

```sigma
store point {
    // Fields
    mut x: i64;
    mut y: i64;
    mut z: f64;

    // Operations (behavior)
    op reset[self: point] {
        set self.x = 0;
        set self.y = 0;
        set self.z = 0.0;
    }

    op move[self: point, dx: i64, dy: i64] {
        set self.x = self.x + dx;
        set self.y = self.y + dy;
    }
}
```

The constraint slot is optional. When present, it restricts what the store
may contain:

```sigma
store[int] Counter {       // can only contain ints and int-ops
    mut value: int;
    op increment[self: Counter] { set self.value += 1; }
}

store[enum] Color {
    Red;
    Green;
    Blue;
}

store[bitfield] Flags {
    Read;
    Write;
    Execute;
}

store[enum] Result {       // variants with payloads: tagged union layout
    Ok[int];
    Err[Error];
}

store[vector] Vec3 {       // numeric fields + vector math semantics
    x: f32;
    y: f32;
    z: f32;
}
```

An enum whose variants carry no payload is represented as its backing
integer, while remaining a distinct nominal type for checking and matching.
`store[enum]` infers the smallest signed or unsigned tag width and signedness
from its discriminants;
`store[enum, i16]` (or another supported integer type) fixes both width and
signedness. An enum with any payload remains a tagged aggregate.

For the bare/inferred form (no constraint), the compiler classifies from
contents: fields only produces `structype`; fields plus ops produces
`optype`; variants produce an enum-like store. An ambiguous/inferred store
is a compile-time error suggesting an explicit constraint.

The constraint slot layers on top of the structype/optype classification:
the constraint restricts contents at declaration; fields-vs-ops remains the
representation category underneath. `packed` is an orthogonal modifier that
composes with any constraint.

Rules:

- Store names must be unique within a module, and across modules when
  imported.
- Fields are private by default; prefix with `public` to expose them.
- Operations (`op`) are always public; they are the store's
  interface.

## 14.2 Field declarations

### 14.2.1 Typed fields

Syntax: `name: type;` or `mut name: type;` (the binding shape of Section
8.1.1), optionally followed by `= default` (Section 14.2.3).

- The type can be any concrete type: primitive, container, pointer, union,
  or another store.
- `mut` makes the field mutable, eligible for the left side of `set`.
- Without `mut`, the field is immutable; writing to it causes S009.

```sigma
store person {
    name: str;              // immutable string field
    mut age: i64;           // mutable integer field
    mut active: bool;       // mutable boolean field
    scores: array[i64, 10];   // fixed array
}
```

Container fields are immutable at the container level, but their elements
are mutable through indexing.

### 14.2.2 Every field names its type

There is no untyped field shorthand. A field that holds an 8-byte integer
says so: `mut count: i64;`. Naming the type keeps the field's contents
checkable: storing a pointer into an `i64` field is a type mismatch (S011)
that needs an explicit cast, not a silent conversion.

### 14.2.3 Field initializers

Fields can have compile-time initial values:

```sigma
store config {
    mut max_retries: i64 = 3;
    default_name: str = "anonymous";
    mut enabled: bool = true;
}
```

Initialization semantics:

- For static stores (global instances), initializers are evaluated at load
  time (BSS / `.data`).
- For stack-allocated instances, initializers are evaluated at
  instantiation time.
- The compiler folds initializer expressions at compile time when they are
  pure and constant.

```sigma
store limits {
    min: i64 = 0;
    max: i64 = 1024;
    stride: i64 = (max - min) / 10;   // CTV: 1024/10 = 102
}
```

## 14.3 Store instances

An instance is a concrete memory location that holds a store's fields.

### 14.3.1 Instantiation syntax

```sigma
expr p = point[x = 10, y = 20, z = 3.14];   // explicit field init
expr q = point[];                           // default initialization (all fields zero)
```

Field init rules:

- You may initialize any subset of fields; uninitialized fields get their
  default value: the field's initializer, or `0` when the field's type is
  zero-valid. A field of a non-zero-valid type (`ptr[T]`, `own ptr[T]`,
  `func`, `closure`) without an initializer must be given a value (S023,
  Section 5.14).
- Field order is arbitrary.
- Initializers can reference earlier fields (`x = 5, y = x + 1`), but not
  later ones; a field that refers to itself is S056.
- Types are checked against the field's declared type (S011).

### 14.3.2 Stack, heap, and static instances

| Context | Storage |
|---|---|
| Local `expr p = point[...]` | Stack-allocated (function frame) |
| Global `expr g = point[...]` | Static BSS (program lifetime) |
| `mut` local | Stack-allocated (mutable) |
| `array[point, 10]` | Contiguous array in stack or static storage |
| `malloc.alloc[sizeof(point)]` | Heap-allocated (via an owned pointer, Section 5.10) |

Static instances: a top-level `expr p = point[...]` produces a global BSS
slot, initialized before `main` in mixed mode or at load time in classic
mode (Chapter 18).

## 14.4 Field access

Fields are accessed with dot notation:

```sigma
expr p = point[x = 10, y = 20];
io::out[int][p.x];        // read
set p.y = 30;           // write (only if the field is mutable)
```

- Reads: `p.x` loads the field's value (an r-value).
- Writes: `set p.x = value` stores the value, requiring a mutable
  field.
- Nested access: `p.inner.field` works when `p.inner` is a store instance.
- Bracket access for store fields (`p[x]`) is not supported; that syntax is
  reserved for containers. Use dot notation.

## 14.5 Store operations

Operations are functions bound to a store. They take the store instance as
their first explicit parameter (Chapter 13).

### 14.5.1 Declaration syntax

```sigma
op reset[self: point] {
    set self.x = 0;
    set self.y = 0;
}
```

The `self` parameter is a store instance of type `point`. Operations access
fields through `self.field`.

### 14.5.2 Calling operations

Direct call with the global instance:

```sigma
point.reset[];   // self is 'point' (the global instance)
```

Instance-specific call:

```sigma
expr p = point[x = 10, y = 20];
p.reset[];       // self is the local instance 'p'
```

Function pointer:

```sigma
expr fp = addr[point.reset];   // fp type: func[point] return[void]
fp[p];                     // pass 'p' explicitly
```

### 14.5.3 Operation return values

Ops return values the same way functions do: they declare `return[R]` and
use `return` (Section 15.5).

```sigma
store point {
    x: i64; y: i64;

    op get_x[self: point] return[i64] {
        return self.x;
    }
}

// Caller:
expr x = p.get_x[];
```

An op is compiled as a function whose first argument is the instance, so
its return value uses the ordinary return register (Section 13.3). Each
call gets its own result: there is no shared slot to overwrite, so ops are
reentrant and their return types are checked.

## 14.6 `structype` versus `optype`

Stores are classified by the compiler into two meta-categories (Chapter 1):

| Classification | Has ops? | Usage |
|---|---|---|
| `structype` | no `op` | passive data (like C structs) |
| `optype` | yes | active behavior (like classes or modules) |

Why it matters:

- `structype` instances copy trivially (bitwise copy).
- `optype` instances may hold internal state invariants that require
  controlled mutation through ops.
- `structype` is assignable to the `aggregate` meta-type; `optype` is
  assignable to both `aggregate` and `callable` (through its ops).

Currently the distinction is purely semantic; the compiler does not enforce
different behaviors. It exists for future optimization and error checking.

## 14.7 Store layout

The compiler lays out store fields in declaration order, with padding for
alignment.

- Alignment: each field is aligned to its natural alignment
  (`alignof(type)`); the store's alignment is the maximum alignment of its
  fields.
- Padding: the compiler inserts padding bytes between fields to satisfy
  alignment requirements. The total size is padded to the store's
  alignment.

Example:

```sigma
store example {
    a: i8;    // offset 0, size 1
    // padding 7 bytes to align i64
    b: i64;   // offset 8, size 8
    c: f64;   // offset 16 (already aligned to 8), size 8
}
```

Total size 24, aligned to 8. The compiler computes each field's offset
using `alignof` and `sizeof`, then rounds the total size up to
`alignof(store)`.

## 14.8 Assignment and copying

- Whole-store assignment, `set p = q;`, copies the entire store bitwise. This
  works for both `structype` and `optype`.
- Field-wise assignment, `set p.x = 42;`, writes only that field.
- Copy-on-write is not supported; stores are plain memory.

Copying large stores (say 1KB) emits a `memcpy` or `rep movsb`; the
compiler may optimize small copies to register moves.

## 14.9 Generics and stores

Stores can be generic (Chapter 16):

```sigma
store box[T] {
    value: T;
    op put[self: box[T], v: T] {
        set self.value = v;
    }
    op get[self: box[T]] return[T] {
        return self.value;
    }
}
```

Instantiation:

```sigma
expr b1 = box[i64][value = 42];
expr b2 = box[str][value = "hello"];
```

Each instantiation produces a separate type (`box[i64]` and `box[str]` are
distinct) with its own layout.

## 14.10 Recursive data types

A store may reference itself, but only through indirection. This allows
recursive data types such as lists and trees:

```sigma
store[enum] Tree {
    Leaf[i64];
    Node[
        ptr[Tree],
        ptr[Tree],
        i64,
    ];
}
```

Consumption is the ordinary exhaustive `match` (Chapter 10); recursion in
the consuming function is the programmer's tool, and `limit`/`over` loops
or explicit stacks replace it where recursion depth matters:

```sigma
match t {
    Leaf[v]       => v,
    Node[l, r, v] => tree_value[l] + tree_value[r] + v,
}
```

Size rule: a store's computed size may not depend on itself except
through a pointer (`ptr[T]`), rawslice, or slice member. A variant payload
containing the store directly has no finite size:

```sigma
store[enum] Bad {
    Leaf[i64];
    Node[Bad, Bad];   // S094: recursive store without indirection — use ptr[Bad]
}
```

The check runs at type construction time, before any layout is emitted,
so an infinite type can never reach code generation.

## 14.11 Store names and module visibility

- Store names live in the type namespace (Chapter 19).
- To use a store from another module, import it:
  ```sigma
  use[point from math];   // imports the store type
  expr p = point[x = 0, y = 0];
  ```
- Store fields and ops are accessed through the instance, not through the
  module name.
- Private fields cannot be accessed from outside the store's module
  (error C036).

## 14.12 Store-bound constants

Stores may declare `const` fields, compile-time constants shared across all
instances:

```sigma
store math {
    const PI: f64 = 3.14159;
}
```

Access: `math.PI` (global) or `p.PI` (instance). A store constant occupies
no instance storage.

## 14.13 Error codes

| Code | Scenario |
|---|---|
| S009 | Assigning to an immutable field |
| S011 | Field initializer type mismatch |
| C036 | Access to a private field from outside the store's module |
| C028 | Base of `.` access is not a store instance |
| S056 | Self-reference in a field initializer |
| S094 | Recursive store without indirection (use `ptr[T]`) |

# Chapter 15: Mutability and Operations

This chapter defines the `op` keyword in all its roles, the mutability
rules of the language, and the relationship between user-defined operations
and the standard library. All ops are user-defined. The only standard
library functions the compiler handles specially are the four I/O
builtins described in Section 15.7.

## 15.1 The `op` keyword

`op` marks a definition only: `op name[params] return[R] { body }` inside a
store (Section 13.1.1). An op is invoked as `store.name[args]`, as a
statement or, when it returns a value, in an expression.

Mutation is not an op: it is the `set` statement (Section 15.4).

Every op is a store-bound function. Its first parameter is always the store
instance, explicit in the signature. Example:

```sigma
store counter {
    mut count: i64;
    op inc[self: counter] {   // 'self' is the instance
        set self.count = self.count + 1;
    };
}
```

## 15.2 Stdlib naming conventions

The standard library names its ops consistently, so that a reader can guess
an op's role from its name:

| Name | Conventional role | Example |
|---|---|---|
| `get` / `read` | Return a value derived from the instance | `op get[self: box[T]] return[T]` |
| `push` | Add an element to a collection | `op push[self: stack[T], v: T]` |
| `pull` | Remove and return an element | `op pull[self: stack[T]] return[Option[T]]` |
| `put` | Replace a stored value | `op put[self: box[T], v: T]` |

These are ordinary identifiers, not keywords: the compiler gives `push` no
more meaning than `increment`, and a store is free to name its ops however
it likes. The one exception is `set`, which is a reserved statement keyword
(Section 8.1.1) and therefore cannot name an op.

## 15.3 Mutability rules

- **Fields**: immutable by default. `mut` makes them mutable
  (`mut count: i64;`). Every field names its type (Chapter 14).
- **Locals**: `expr` is immutable; `mut` allows mutation.
- **Constants** (`const`): always immutable. `set` on a `const` is S009.

`set` is the only way to mutate. There is no direct assignment outside
`set`, except initialization (Chapter 8).

## 15.4 `set` semantics

`set place = expr` performs a runtime assignment (Chapter 8). It is a
statement, not an expression, and `set` is a reserved keyword.

- Compound: `set place += expr` loads, applies the operation, and
  stores back, for numeric and bitwise types.
- The place must be mutable (S009) and addressable.

## 15.5 Returning values from ops

Ops return values exactly like functions: they declare `return[R]` and use
`return`. The value comes back in the target's return register under the
same calling convention as any function (Section 13.3).

```sigma
store point {
    mut x: i64; mut y: i64;
    op get_x[self: point] return[i64] {
        return self.x;
    };
}

expr v = inst.get_x[];   // the call is an ordinary expression
```

There is no shared result slot: each call returns its own value, so ops are
reentrant, safe to call recursively or from several threads, and their
return types are checked like any function's. An op that produces several
values returns a store or tuple, as a function would. A store may still
have a field named `result`; it is an ordinary field with no special role.

## 15.6 `push` / `pull` (collections)

For stack and queue semantics, these are naming conventions (Section
15.2). The compiler does not enforce stack behavior; the ops are ordinary
code.

## 15.7 User-defined ops and compiler builtins

The standard library is ordinary Sigma code. Its functions call syscall
wrappers, which are also ordinary functions with `@sigil` or `@asm`
bodies, and the compiler does not treat `fs::open` or other library
functions specially.

The exception is I/O: `sigc` 0.1 lowers `io::out`, `io::print`, `io::in`
and `io::scan` itself, dispatching on the argument types at compile time.
This is a temporary measure. Once the language can express variadic,
type-dispatched functions directly, these four become ordinary library
functions.

- `io::out` uses `sys::write`, a thin wrapper around the `write` syscall.
- `sys::write` is a module function whose body is a `@sigil` block (Section
  25.5.1); a raw `@asm` body (`mov rax, 1; syscall`) works too, at the
  cost of portability.

The consequence: you can replace the stdlib entirely with your own
implementation. The compiler provides only the `@sigil` and `@asm` escape
hatches and the type system.

## 15.8 `@asm` blocks

`@asm` blocks are the raw escape hatch: absolute control on one target.
They are ordinary function or op bodies, and the parameters arrive exactly
where the signature puts them under the C calling convention. A module
function such as `sys::write` has no instance parameter, so its arguments
are already in the syscall registers:

```sigma
func write[fd: i64, buf: noescape ptr[u8], len: i64] return[i64] = @asm {
    mov rax, 1      // SYS_write
                    // fd in rdi, buf in rsi, len in rdx: already in place
    syscall         // result in rax
};
```

Inside `@asm`, you write target-specific assembly. The compiler does not
analyze or optimize the raw text. For low-level needs that are portable —
syscalls, atomics, memory barriers — prefer an `@sigil` block with named
operations (Section 29.10); the backend emits the right sequence per
target. Keep `@asm` for what is genuinely machine-specific.

### 15.8.1 One body per target

`@asm <arch>` names the target a body is for (`x86_64`, `aarch64`,
`riscv64`, `arm32`, or the driver's target names). A function may be
declared several times with the same signature, once per architecture; the
compiler keeps the declaration for the target being compiled and drops the
others. A declaration with an ordinary body (Sigma, or `@sigil`) beside them
is their *fallback*: it is kept only on a target none of the `@asm`
declarations is for.

```sigma
isolated func cas32[p: i64, e: i64, d: i64] return[i64] = @asm x86_64 { ... };
isolated func cas32[p: i64, e: i64, d: i64] return[i64] = @asm aarch64 { ... };
// every other target: a portable body
isolated func cas32[p: i64, e: i64, d: i64] return[i64] { ... }
```

This is how the standard library covers a target with no hand-written
assembly (arm32, the Game Boy Advance) without conditional compilation.

## 15.9 Op types and function pointers

`addr[store.op]` yields a `func[store, params...] return[R]`, where `R` is
the op's declared return type (`void` when it has none). This is a thin
pointer and can be stored, passed, and called indirectly (Chapter 13).

## 15.10 Error codes

| Code | Scenario |
|---|---|
| S009 | `set` on an immutable target |
| S011 | Value type mismatch with a field |
| C017 | Undeclared store (namespace not found) |
| C018 | Op not found on store |

# Chapter 16: Type Inference and Generics

This chapter defines type inference and generics. Inference is bidirectional: types flow both
upward, inferring the type of an expression from its parts, and downward,
using the expected context to guide inference. Generics are compile-time
templates that produce concrete, monomorphized code for each set of type
arguments.

## 16.1 Type inference

### 16.1.1 Where inference applies

| Context | Inference allowed? | Rules |
|---|---|---|
| Local `expr` binding | yes | Type inferred from the RHS when no explicit annotation is given |
| Generic function arguments | yes | Types inferred from the argument expressions |
| Function return type | partial | Inferred only when the function body is a single `return expr` (or a single expression body); otherwise an explicit annotation is required |
| `const` binding | yes | Inferred from the compile-time initializer when no annotation is given (`const W = 2 * 13;`) |
| Function parameters | no | Explicit types required, except generic type parameters, which are bound |
| Store fields | no | Explicit types required (`name: T`) |

### 16.1.2 Bidirectional checking

- **Upward (synthesized)**: the compiler assigns a type to an expression
  without context. `42` is `i64`, `"hello"` is `str`.
- **Downward (checked)**: the compiler uses the expected type to refine the
  expression. `expr b: u8 = 42;` checks `42` against `u8`: if the literal
  fits, it is a CTV `u8`; if not, error S005.

Default literal types when there is no context:

- Integer literal: `i64`.
- Float literal: `f64`.
- String literal: `str`.
- Bool literal: `bool`.
- Null literal: ambiguous, requires context; with no context, error S046.

```sigma
expr x = 42;          // x is i64 (default)
expr y = 3.14;        // y is f64 (default)
expr z = null;        // error S046: cannot infer type of null
expr w: i64 | null = null;   // ok (the type says where null lives)
```

### 16.1.3 Function return type inference

If a function lacks an explicit `return[type]`, the compiler attempts to
infer it:

- The body must contain exactly one `return expr` statement (or an implicit
  return expression).
- All other paths must halt or loop forever.
- The type of that expression becomes the return type.

```sigma
func add[a: i64, b: i64] {   // return type inferred
    a + b                             // implicit return → return i64
}
```

A body with no `return` (and no trailing expression) has return type
`void`. If the body returns values of different types, the compiler
rejects it with S047 (ambiguous return type).

### 16.1.4 Contextual coercion

Inference respects the assignability rules of Chapter 3. When a literal is
used in a context expecting `u8`, it folds to `u8` only if the value fits.

## 16.2 Generics (parametric polymorphism)

Generics are compile-time templates that produce concrete, monomorphized
code for each set of type arguments.

### 16.2.1 Syntax

Type parameters are introduced in square brackets after the function or
store name:

```sigma
// Function generic
func id[T][x: T] return[T] { return x; }

// Store generic
store box[T] {
    value: T;     // typed generic field
    op put[self: box[T], v: T] {
        set self.value = v;
    };
}
```

Instantiation:

```sigma
expr b1 = box[i64][value = 42];   // box of i64
expr b2 = box[str][value = "hi"]; // box of str
```

### 16.2.2 Type parameter bounds (constraints)

By default a type parameter `T` is unconstrained; it can be any concrete
type except `void`. To enable operations, you must constrain `T` with a
meta-type:

```sigma
// T must be numeric (so +, -, * work)
func add[T: num][a: T, b: T] return[T] {
    return a + b;
}

// T must be a container (array/vector/matrix/tensor)
func sum[T: container, E: num][arr: T] return[E] {
    // ... iterate over elements ...
}
```

Constraints:

- `: num` supports arithmetic and comparisons.
- `: word` supports string and char operations.
- `: container` supports indexing (`arr[i]`).
- `: callable` supports calling.
- `: aggregate` supports field access (store fields).

If `T` has no bound, only assignment, copy, and identity operations are
allowed.

#### User-defined constraints

Meta-type bounds cover the built-in operation families. To require
behavior beyond them, declare a constraint — a named set of operations a
type must provide:

```sigma
constraint Addable[T] {
    op add[lhs: T, rhs: T] return[T];
}
```

A type satisfies a constraint when it provides the required operations.
Primitives satisfy constraints through their operators: `+` on numeric
types satisfies `add`, per the operator table of Chapter 6. Stores satisfy
constraints by declaring matching `op`s. Satisfaction is checked
at each instantiation, and violations are the ordinary S050.

Bounds compose with `+` when a generic needs several capabilities:

```sigma
func sort[T: Comparable + Movable][items: mut slice[T]] { ... }
```

Constraints have no runtime representation. Each instantiation is checked
against its bounds and monomorphized separately (Section 16.2.3), so
`sum[int]` and `sum[f64]` are distinct, individually optimized functions.
There are no vtables and no dynamic dispatch.

### 16.2.3 Monomorphization

Generics are erased before sigIL:

1. During semantic analysis, the compiler records every generic
   instantiation, such as `box[i64]`, `box[str]`, and `add[i64]`.
2. For each unique set of concrete type arguments, the compiler clones the
   generic AST and substitutes the type parameters.
3. The cloned AST is type-checked again, with constraints satisfied.
   The ownership checks of Section 5.10 run on the clone too. A generic
   body that copies a `T` value is S020 when `T` is instantiated with an
   owned or affine type, and fine for every other `T`.
4. Codegen emits a separate function or store layout for each concrete
   instantiation.

Generic code therefore has no runtime overhead: `add[i64]` compiles to a plain `add i64` instruction.

Monomorphization limit: the compiler handles generic recursion, but
infinite recursion, such as `store Nest[T] { next: ptr[Nest[Nest[T]]]; }`,
is rejected with S048.

### 16.2.4 Generic inference

When calling a generic function without explicit type arguments, the
compiler infers them from the argument types:

```sigma
expr x = add[10, 20];    // T inferred as i64 (10 and 20 are i64)
expr y = add[3.14, 2.0]; // T inferred as f64
```

If inference fails, such as `id[null]` where `null` has no type, the
programmer must supply explicit arguments:

```sigma
expr z = id[i64 | null][null];
```

Generic arguments go in the first bracket slot of the call:

```sigma
expr result = add[i64][10, 20];   // explicit
```

### 16.2.5 Generic stores

Generic stores are monomorphized per instance: `box[i64]` and `box[str]`
are distinct types with distinct BSS layouts, and field access (`b.value`)
works with the correct type.

### 16.2.6 Generic type aliases

```sigma
type Pair[T] = tuple[T, T];
type Option[T] = T | null;   // Option sugar and Result: Chapter 23
```

These are expanded at the use site: `Option[i64]` is `i64 | null`, and
aliases may use other aliases (`type Grid[T] = Box[Box[T]];`). Type-argument
inference sees through them, so `first[b]` infers `T` for a parameter
`b: Box[T]`. An alias used without its arguments is S049, with the wrong
number of them S008, and one that expands into itself S101.

### 16.2.7 Higher-kinded generics

Not supported. `T` must be a concrete type, not a type constructor.
`type Box[T] = array[T, 1]` is allowed (an alias), but using `Box[T]` where
`Box` is a generic parameter is not.

## 16.3 Interaction with existing features

**Function types.** A generic function cannot be used as a function pointer
unless it is instantiated:

```sigma
expr fp = addr[id[i64]];   // ok, fp is func[i64] return[i64]
expr fp2 = addr[id];       // error S049: generic function without type arguments
```

**Unions.** Generics can appear inside unions: `union[T, T | null]` is
allowed (and deduplicated).

**`any`.** `T` cannot be `any` unless explicitly instantiated with `any`.
`any` is a concrete type for generics, just like `i64` or `str`, but
assigning `any` to a constrained `T: num` is an error.

## 16.4 Error codes

| Code | Scenario |
|---|---|
| S046 | Ambiguous `null` literal (no context, no explicit type) |
| S047 | Ambiguous function return type (multiple returns or missing return) |
| S048 | Recursive generic instantiation (infinite expansion) |
| S049 | Generic function used as a value without instantiation |
| S050 | Type parameter bound violation (e.g. calling `+` on `T: word`) |

# Chapter 17: Contracts and Static Verification

A contract is a constraint that the compiler proves at compile time where
it can and checks at run time otherwise. Contracts are part of the
semantic system:
the same system that owns refinement types (Section 2.3.3), `pred`
declarations, comptime evaluation (Chapter 21), and purity tracking. A
contract tells the compiler a fact the programmer knows; the compiler then
either proves it, checks it, or — only when told explicitly — trusts it.

The checking rule is:

```
prove → remove check
cannot prove → generate check
@unsafe contract_off → trust the programmer
```

## 17.1 Contract categories

There are three contract classes:

| Class | Keyword | Meaning |
|---|---|---|
| Precondition | `pre[condition]` | requirement before execution |
| Postcondition | `post[condition]` | guarantee after execution |
| Invariant | `inv[condition]` | property that must always hold |

The bracket is the same constraint slot used by stores (`store[int]`,
Section 2.3.1) and refinements (`prime[i32]`): a condition evaluated at
compile time that restricts what semantic analysis accepts.

## 17.2 Function preconditions

A precondition describes requirements on inputs:

```sigma
pre[x > 0]
func sqrt[x: float] return[float] {
    ...
}
```

Meaning: before calling `sqrt`, the caller must prove `x > 0`. The proof
is the ordinary expression checker; nothing new runs.

Multiple preconditions are allowed and combine with logical AND:

```sigma
pre[x >= 0]
pre[x <= max_value]
func clamp[x: int] return[int] { ... }
```

The compiler combines them as `x >= 0 && x <= max_value`.

## 17.3 Function postconditions

A postcondition describes guarantees about results. The special name
`result` refers to the return value:

```sigma
post[result >= 0]
func abs[x: int] return[int] { ... }
```

For tuple returns, index into `result`:

```sigma
post[result[1] != 0]
func div[a: int, b: int] return[tuple[int, int]] { ... }
```

Named returns are sugar for readability; both spellings produce the same
contract:

```sigma
post[out >= 0]
func sqrt[x: float] return[out: float] { ... }

// equivalent to post[result >= 0]
```

On a function that returns `T!E` (Section 23.4.2), `result` is the `Ok`
payload, of type `T`, and the postcondition is checked only on `Ok`
returns. An `Err` return, including one made by `?`, is not checked:

```sigma
post[result >= 0]
func parse_count[text: str] return[int!ParseError] { ... }
```

## 17.4 Checking modes

Every call-site contract check lands in one of three modes:

**Compile-time verified.** If the compiler can prove the condition from
CTV values, no runtime code exists:

```sigma
expr x = 5;
expr r = sqrt[x];   // x > 0 proven at compile time; zero cost
```

**Runtime checked.** If proof is impossible because values are runtime
values, the compiler generates an explicit check that traps on failure:

```sigma
expr r = sqrt[user_input];
// lowers to: if[!(user_input > 0)] { trap }
```

The generated check names the failed contract in its panic message via
Zork (Chapter 23), so a trap is never mysterious.

**Disabled.** For trusted low-level code, contracts can be turned off for
a declaration or a whole build:

```sigma
@unsafe contract_off
pre[x > 0]
func fast_path[x: float] return[float] { ... }
```

or with the build flag `-Z contract-off`. No checks are generated. As
with every other unsafe feature in Sigma, disabling a check is visible at
the exact place it happens.

## 17.5 Contracts and refinement types

Contracts and refinements are two views of one mechanism: refinements
constrain types, contracts constrain executions. A postcondition can
produce a refinement on the return value:

```sigma
post[result >= 0]
func abs[x: int] return[int] { ... }
```

The compiler may infer that the result carries the refinement
`nonnegative[int]`, so assigning the result to a refined slot needs no
second check:

```sigma
expr m: nonnegative[i64] = abs[-5];   // post proves it; no guard needed
```

Likewise passing a refined value satisfies a matching precondition
statically:

```sigma
pre[x > 0]
func half[x: int] return[int] { ... }

expr p: positive[i64] = ...;
expr h = half[p];   // precondition proven by the refinement
```

## 17.6 Store invariants

Stores can declare invariants — properties every valid instance satisfies:

```sigma
store BankAccount {
    mut balance: int;

    inv[balance >= 0];
}
```

Every mutation of an instance is checked against its invariants. The
compiler verifies each store operation statically where possible:

```sigma
op withdraw[self: BankAccount, x: int] {
    set self.balance = self.balance - x;
}
```

If the compiler can prove `self.balance - x >= 0` for all admitted inputs, the
operation passes with no runtime cost. If it cannot prove it, it inserts
an invariant check after the mutation. Construction is checked too: an
instance literal violating an invariant is rejected at compile time when
the values are known, or guarded at runtime otherwise.

## 17.7 Operation contracts

Operations inside stores take preconditions and postconditions. The
special name `old[value]` refers to the value before the operation body
ran:

```sigma
store Counter {
    mut value: int;

    pre[x > 0]
    post[self.value == old[self.value] + x]
    op increment[self: Counter, x: int] {
        set self.value += x;
    }
}
```

`old[]` is pure: it captures the prior value, nothing more. Postconditions
on operations are checked exactly like function postconditions — proved,
checked, or trusted per Section 17.4.

## 17.8 Loop invariants

Loops accept invariants used by verification:

```sigma
limit[i < n][i += 1]
inv[0 <= i]
inv[i <= n]
{
    ...
}
```

The compiler uses loop invariants for the same purpose as everything else
in this chapter: proving facts (here, bounds facts such as `i < n` inside
the body) so bounds checks and similar guards can be removed rather than
emitted. An invariant the compiler cannot discharge is itself checked at
loop entry and after each iteration, following the standard three-mode
rule.

## 17.9 Purity restrictions

Contract expressions must be pure. This follows from Chapter 21: a
contract is evaluated by the CTE interpreter, and the CTE interpreter does
not execute impure code (S054).

- Allowed: comparisons, boolean operators (`and`, `or`, `^^`),
  arithmetic, calls to functions annotated `pure`, `old[]` in
  postconditions. A function the compiler could prove pure but that is not
  annotated is rejected (S080): a contract is part of a signature, and only
  annotations are promises (Section 17.9.1).
- Forbidden: mutation, I/O, allocation, any impure call. `pre[io::read[]]`
  is a compile-time error.

A contract that could observe state changes would break the proof model:
proofs are made once, at check time, and must stay true.

### 17.9.1 Purity levels

Every function has an effect class. Five levels exist. `pure` is the most
restrictive and `@unsafe` the least; `readonly` and `isolated` sit between
them and are incomparable with each other:

| Level | Marker | May read | May write | I/O | Raw capabilities |
|---|---|---|---|---|---|
| `pure` | `pure func f[...]` | arguments, constants | its own locals only | no | no |
| `readonly` | `readonly func f[...]` | memory, globals | its own locals only | no | no |
| `isolated` | `isolated func f[...]` | memory reachable from parameters and captures, immutable globals | the same memory | yes | no |
| stateful (default) | `func f[...]` | memory, globals | explicit mutable state | yes | no |
| `@unsafe` | `@unsafe func f[...]` | anything | anything | yes | yes |

```sigma
pure func add[a: i64, b: i64] return[i64] {
    return a + b;
}

readonly func length[data: slice[int]] return[i64] {
    return data.length;
}

@unsafe func raw_copy[dst: rawptr, src: rawptr, n: u64] { ... }
```

An annotated level is part of the function's signature and is **checked**
in its body: a `pure` function that mutates or performs I/O is a semantic
error, the same violation CTE enforcement reports as S054. "Mutates" means
an observable write: a `pure` or `readonly` function may assign its own
local bindings and run loops over them, because nothing outside the call
can see those locals; writes to parameters, globals, or memory reached
through pointers are what the level forbids. Unannotated
functions are stateful by default; the compiler may still *infer* internal
purity facts about them (for folding, parallel scheduling, and caching),
but an inferred fact is never a promise: no level, contract or
compile-time evaluation in another module may rely on one. The inferred
effect set of Section 17.9.4 does travel in the interface, for the checks
that ask what a module does and not what it promises.

### 17.9.2 What purity enables

The levels are not ceremony; each restriction unlocks something concrete:

- `pure`: callable in comptime (Chapter 21), usable in contract
  expressions (this chapter), legal in type calculation, foldable at
  compile time.
- `pure` and `readonly`: safely executable in parallel with anything that
  does not write what they read — the basis of the parallel frontend
  (Section 28.3) and of per-node build caching (Section 24.5).
- `isolated`: may run on another thread. It never touches mutable
  globals, and calls only `pure` and `isolated` functions, so
  `thread::spawn` accepts it (Section 5.13).
- `@unsafe`: the marker that switches on raw-pointer capabilities and puts
  the boundary obligations of Section 17.13 on the author. The full list
  of those capabilities is the unsafe boundary of Section 5.15.

### 17.9.3 Resource profiles

Effect levels say what a function may *touch*. A resource profile says
what it may *cost*: whether it can allocate, trap, recurse, grow the stack
without bound, or take a time that depends on a secret. Five profiles
exist, and they compose freely with each other and with any effect level:

| Profile | Promise | Forbidden in the body |
|---|---|---|
| `no_alloc` | no heap allocation | a closure whose environment goes on the heap (one passed straight to a noescape parameter lives in the frame and is allowed) |
| `no_panic` | no trap, check or panic path | `panic[...]`; a `pre`/`post` contract or a refinement checked at run time; checked `+ - * ^` and negation on integers (write `+% -% *%` or `+\| -\| *\|`); `/` and `%` by anything but a constant other than `0` and `-1`; an index the compiler has not proven in bounds; a slice; `as` on a union or `any` |
| `no_recursion` | the function is in no call cycle | calling itself, or a call that closes a cycle among the unit's `no_recursion` functions (S122) |
| `bounded_stack` | a static stack bound exists | everything `no_recursion` forbids, and a call through a function value or closure |
| `constant_time` | no timing depends on a secret | a branch, loop condition, loop range, `match`, `and`/`or`, index, slice bound, `/`, `%` or checked arithmetic whose value depends on a secret |

A function states its profile with `@profile[...]` before the declaration;
named profiles are declared once and used like the built-in words, and a
named profile may include others:

```sigma
profile isr = [no_alloc, no_panic, bounded_stack];
profile crypto_core = [isr, constant_time];

@profile[isr]
func on_vblank[frame: u32] return[u32] {
    return frame +% 1;
}

@profile[crypto_core]
func mask32[c: bool] return[u32] {
    return 0 -% (c as u32);
}
```

`@profile[...]` goes on functions and on a store's `op`s. A named profile
is a module member: `export profile`, `use[isr from gba::irq]`, and a
module interface (Section 18.12) carries both the declaration and every
function's `@profile[...]`.

**The call rule.** A profile is a promise in the signature, checked in the
body, exactly as an effect level is (Section 17.9.1): a call must reach a
function that promises at least the caller's profile. The rule needs no
whole-program analysis — a callee in another module was checked against its
promise when that module was compiled — and inferred facts never satisfy it.
A call through a function value has no known profile and is rejected under
every profile. Two exceptions keep the rule usable at the edges:

- An `@asm` or `@sigil` body is not checked; its `@profile[...]` is the
  author's promise, like an `@unsafe` boundary (Section 17.13).
- Inside an `@unsafe { }` block a callee is not held to the profile: the
  block is where the author vouches for a foreign or unprofiled call. The
  body's own constructs are still checked there.

Under `constant_time` a callee need promise `constant_time` only when the
call passes it a secret; a call on public values cannot make the caller's
timing depend on a secret.

**Recursion.** A call to a function promising `no_recursion` adds an edge
to the unit's call graph; once every body is checked, each edge that closes
a cycle is S122. A function in another unit cannot call back into this one
except through an import cycle, and an import cycle is one unit (Section
18.12.7).

**Secrets.** In a `constant_time` function every parameter is secret except
those named in `public[...]`, an entry of the function's own `@profile`:

```sigma
@profile[constant_time, no_alloc, public[n]]
func ct_eq[a: slice[u8], b: slice[u8], n: u64] return[bool] {
    mut d: u8  = 0;
    mut i: u64 = 0;
    limit[i < n && i < a.len && i < b.len] {
        set d = d | (a[i] ^^ b[i]);
        set i +%= 1;
    };
    return d == 0;
}
```

For a scalar parameter the value is secret. For a slice, pointer, array or
store the *contents* are secret and the address and `.len` are public, so a
loop over a secret buffer's length is fine and indexing it with a public
counter is fine; the bytes it loads are secret. Secrecy then flows to a
fixed point: a binding or assignment from a secret value is secret, a
secret stored through a place makes the memory behind its root secret, a
load from secret memory is secret, and a call's result is secret when an
argument is. Comparisons and bitwise operators on secrets are values, not
branches, and are allowed: `d == 0` is a flag, `if[d == 0]` is S123.

The profiles are checked on Sigma's semantics, not on the optimizer's
output: a check the optimizer would later remove still counts, so a
`no_panic` function is one whose source has no trap path at all. They
promise what the source does; they do not constrain the instructions a
target picks for a constant-time operation (multiplication on cores whose
multiplier exits early, for example).

### 17.9.4 Effect sets

A level says how much a function may do. An **effect set** says what: every
function has one, the set of effects it or anything it calls has. The
compiler infers it; nothing needs to be written.

```sigma
use[std::io];

func log[s: str] { io::print[s]; }              // io
func total[a: i64, b: i64] return[i64] { return a + b; }   // nothing
func report[a: i64, b: i64] { log["sum "]; io::print[total[a, b]]; }  // io, through log
```

These effects are words the compiler knows:

| Effect | A function has it when it |
|---|---|
| `state` | reads or writes a mutable global |
| `io` | reads or writes a stream or device |
| `fs`, `net`, `proc` | reaches files, the network, other processes; each includes `io` |
| `env`, `time`, `random`, `thread` | reads the environment or a clock, takes entropy, starts or stops threads |
| `alloc` | takes memory from the heap or the system |
| `ffi` | calls a foreign function that declares nothing |
| `raw` | runs an `@asm` or `@sigil` body that leaves the function (a call, a system call) and declares nothing |

The words are attached to code, not to module names: the standard library
declares them on its system calls, and inference carries them up. A module
may declare effects of its own, as members that import and export like any
other:

```sigma
export effect audit = [io, fs];     // a marker: granting audit grants io and fs
```

**Declared sets.** `effect[...]` before a function is an upper bound, and it
is checked in the body: doing more is S125, which names the call that does
it. `effect[none]` promises nothing at all. Callers then see the declared
set, whatever the body does today.

```sigma
effect[state] func tick[] { ... }           // S125 if it also prints
effect[io, state] func tick_and_log[] { ... }
```

A marker is an effect of its own: a function that uses `audit` is not
covered by `effect[io]`.

**Values.** An effect belongs to whoever makes a function value, not to
whoever calls it: naming a function as a value, writing a closure, or
passing a store as an interface has that code's effects there. A call
through a value therefore adds nothing, and a function that takes a
callback is not charged for what its caller handed it. A function type
carries no effect set.

**Vouching.** A function whose body the compiler cannot see through states
its effects itself: `effect[...]` on an `@asm`, `@sigil` or foreign
function is believed. Inside an `@unsafe { }` block a function's own
`effect[...]` is believed too, as its `@profile` is (Section 17.9.3), so a
call that is known to be harmless need not show:

```sigma
effect[none] func page_size[] return[i64] {
    @unsafe { return cached_or_ask_kernel[]; }
}
```

Effect sets are facts about source code. A function pointer forged with
`bitcast`, or memory a raw body jumps into, is outside them, as it is
outside every check the unsafe boundary turns off (Section 5.15).

### 17.9.5 Effects with operations, and handlers

An effect may declare **operations**. A function performs one by calling
it; what it does is decided by a **handler** further up, which need not be
in the same function or module.

```sigma
use[std::io];

effect config {
    op get[key: i64] return[i64];
    abort op missing[key: i64] return[i64];
}

effect[config] func port[key: i64] return[i64] {
    if[key > 9] { return config.missing[key]; };
    return config.get[key] + 8000;
}

func main[] {
    expr p = handle { port[4] } with {
        config.get[key]     => { resume key * 10; },
        config.missing[key] => { 0 },
    };
    io::print[p, "\n"];     // 8040
}
```

`handle { body } with { arms }` runs the body. An operation performed in
it, at any depth of calls, runs the arm of the innermost handler that
covers its effect. An arm is outside its own handler: the same operation
performed in the arm goes to the next one out. The arms cover every
operation of each effect they name (S127), take the operation's parameters
by name, and read and write the locals around the `handle` directly.

**`resume v;` ends the arm** and gives `v` to the code that performed the
operation, which continues. It runs once: nothing follows it, and it cannot
be stored, repeated, or used in a closure or a `defer` (S128). An arm of a
plain `op` resumes on every path.

**An arm of an `abort op` may end without it.** Its last expression is then
the value of the whole `handle`, and the body stops where it was. Each
function on the way out ends as on an error exit: its `defer` and
`errdefer` statements run, innermost first (Section 23.7). `onerror` does
not run, since there is no error value, and neither do postconditions,
since the function does not return.

An abort is never a surprise to a reader. A function that uses an effect
with an `abort op` lists the effect in its `effect[...]` (S129), so its
signature says that a call may not come back. Effects without one are
inferred like any other. An abort cannot leave through a closure, whose
caller has no such signature, nor through a `defer`; handle the effect
inside them.

**Where a handler reaches.** An effect with operations must be handled
before `main` (S126). The functions between are given the handler by their
callers, so such a function is called by name: it cannot be a function
value, a thread's entry, or an interface operation. A closure passed
directly to a `noescape` parameter may use the handlers around it; one that
could outlive them may not. An effect is not a type, and has no values.

**Ownership.** An arm may run at every operation of the body and any number
of times. It cannot move a value it captured (S127), a value the body moved
is gone for it (S017), and a pointer to the arm's own locals cannot leave
it (S012). After a `handle` that can abort, what the body moved is moved.

**Cost.** Handlers use no heap, no stack switching and no global lookup. A
handler is a record in the frame of its `handle`: a code and an environment
address for each operation. Its address is passed to the functions that use
the effect, as one more argument each, and an operation is one indirect
call. After a call that may abort, one test. Code that uses no operations
is compiled as if the feature did not exist.

`handle`, `with`, `resume` and `abort` are not reserved: they are ordinary
names everywhere else. A handler cannot be evaluated at compile time
(P031).

## 17.10 Contract expressions

The grammar of a contract condition is the grammar of a pure boolean
expression:

| Category | Examples |
|---|---|
| Comparisons | `x > 0`, `i <= n` |
| Boolean operators | `a > 0 and b > 0`, `done ^^ retry` |
| Arithmetic | `x + y < max` |
| Pure function calls | `pre[length[buffer] > 0]` |
| `old[]` (postconditions only) | `value == old[value] + x` |
| `result` / named results | `result >= 0` |

Everything else — mutation, I/O, allocation, impure operations — is
rejected during semantic analysis.

## 17.11 Optimization guarantees

Contracts feed the optimizer as facts. Inside a function whose
precondition says `index < len`, indexing `array[index]` needs no second
bounds check: the fact was stated, proven at entry, and holds. The same
applies to null checks, range refinements, and nonnegativity. Contracts
are how the programmer hands the optimizer knowledge it could not infer,
and the payoff is always the same shape: fewer emitted checks, no loss of
safety anywhere the fact was not explicitly trusted away.

## 17.12 Diagnostics

Contract failures are ordinary Zork diagnostics (Chapter 23). When a
violation is provable at the call site, it is a semantic error:

```text
S081 Contract violation:
  precondition x != 0 cannot be satisfied
  argument x evaluates to 0
```

During comptime evaluation, failures surface at compile time:

```text
S081 Contract violation:
  precondition x >= 0 failed during comptime evaluation
  const x = sqrt[-1];
```

Runtime failures trap through the standard panic path with the contract
text attached (R011).

## 17.13 Contracts at boundaries

Contracts matter most where verification ends. The rule:

> The closer code is to hardware, the more contracts matter.

**API boundaries.** A public function's preconditions are its contract
with every caller; violations are caught at the call site, not deep inside:

```sigma
pre[path.length > 0]
func open_file[path: slice[u8]] return[Result[File, Error]] { ... }
```

**Kernel and driver interfaces.** An `interface` block declares an
operation set whose contracts define the boundary itself. Implementations
provide the operations; every call made through the interface checks the
contracts:

```sigma
interface syscall {
    pre[fd >= 0]
    op write[self: syscall, fd: i32, buf: slice[u8]] return[Result[i32, Error]];
}
```

An `interface` declaration is an `optype` store (Section 14.6) with
contracts attached to its operations — the same machinery, one step more
explicit about being a boundary.

**Interface values.** Unlike a constraint, an interface is also a type: a
module member that imports, exports and is written `mod::Name` like a
store. A value of interface type is two words, `{ self, table }`: the
address of an implementing store and the address of that store's
operation table. The program chooses the implementation at run time, but
nothing is hidden. The conversion is written as an address, the table is
static data, and a call is one load and one indirect call:

```sigma
interface sink {
    pre[n >= 0]
    op put[self: sink, n: i64] return[i64];
}

store[sink] counter {
    mut seen: i64;
    op put[self: counter, n: i64] return[i64] { return self.seen + n; }
}

func feed[s: noescape sink] return[i64] {
    return s.put[5];             // dispatched through s's table
}

func main[] {
    mut c = counter[seen = 4];
    feed[addr[c]];          // ptr[counter] -> sink
}
```

Rules:

- Implementation is nominal. `ptr[S]` converts to `I` only when `S` is
  declared `store[I]` (Section 3.3.4). Having ops with the same names is
  not enough. `store[mod::I]` implements an interface of another module,
  and every op of `I` must be provided (S050).
- Each implementing store has one table, emitted with its ops in the
  store's module. Slots follow the interface's op order, whatever order
  the store declares them in. The table holds the store's own ops, so no
  thunk sits between the call and the implementation.
- An interface value carries a pointer, so it obeys the escape rules of
  Section 5.9. A parameter that receives a scoped one must be `noescape`
  (S015), and an all-zero interface value is not a valid value (Section
  5.14). The instance of a call `v.op[...]` is borrowed for the call, as a
  store instance is.
- Only the interface's ops can be called through it (C018). The
  contracts of those ops hold on every dynamic call: the implementation
  inherits them.
- An interface value is the runtime counterpart of a constraint bound.
  `func f[T: I][x: T]` is monomorphized and never dispatches; `func f[x: I]`
  is one function for every implementation. The second form keeps a
  signature from being generic over its callers. It is the basis of the
  standard library's I/O and concurrency interfaces.

**Unsafe boundaries.** Annotating an unsafe function does not make it
safe. It states the function's assumptions so that they are checked at
every safe call site:

```sigma
pre[n > 0]
@unsafe func memcpy[dst: rawptr, src: rawptr, n: u64] { ... }
```

Callers inside Sigma are validated against `pre`; whether the check stays
in at run time follows the checking modes of Section 17.4: under
`-Z deny-unchecked` the assumption is verified (S084 if unverifiable),
otherwise it is trusted but recorded (W031 family). The C side of an FFI
boundary cannot be trusted or checked, which is exactly why the Sigma side
carries the contract:

```sigma
#[foreign("C")]
pre[input != null]
func c_parse[input: cstr] return[i32];
```

Verification levels per build profile: `debug` keeps all inserted checks;
`release` removes proven ones (they were never code) and reports what was
inserted under `-Z report-checks` (W031); kernel builds configure checking
per boundary via `-Z deny-unchecked`; freestanding/unsafe builds may trust
annotated assumptions entirely — visibly, in source.

## 17.14 Error codes

| Code | Scenario |
|---|---|
| S080 | Contract condition is not a pure expression |
| S081 | Provable contract violation at call site or in comptime evaluation |
| S082 | `old[]` used outside a postcondition |
| S083 | Invariant violated by construction (provable) |
| S084 | Unverifiable invariant without runtime check under `-Z deny-unchecked` |
| S085 | Loop invariant fails on entry (comptime-executed loop) |
| S118 | `@profile[...]` names something that is not a profile, `public[...]` names no parameter of the function or appears in a named profile, or a named profile includes itself (Section 17.9.3) |
| S119 | A profiled function calls a function that does not promise its profile, or calls through a function value (Section 17.9.3) |
| S120 | A `no_alloc` function makes a closure whose environment goes on the heap (Section 17.9.3) |
| S121 | A `no_panic` function holds a trap path: `panic`, a runtime-checked contract, checked arithmetic, a possibly-zero divisor, an unproven index, a slice, or `as` on a union (Section 17.9.3) |
| S122 | A `no_recursion` or `bounded_stack` function calls itself or closes a call cycle (Section 17.9.3) |
| S123 | A `constant_time` function branches, loops, matches, indexes, divides or does checked arithmetic on a secret (Section 17.9.3) |
| S125 | A function does more than its `effect[...]` clause declares (Section 17.9.4) |
| S126 | An effect with operations is used where no handler can be: it reaches `main`, or the use is a function value, a closure that may outlive the handler, or an operation that is not called (Section 17.9.5) |
| S127 | A handler's arms do not fit its effect: an operation without an arm or with two, wrong parameters, a path without `resume`, a `return` out of the arm, or a captured value moved (Section 17.9.5) |
| S128 | `resume` outside a handler's arm, in a closure inside one, or in a `defer` (Section 17.9.5) |
| S129 | An effect whose handler may abort is used where an abort cannot pass: in a function that does not declare it, in a closure, or in a `defer` (Section 17.9.5) |
| W031 | Runtime contract check inserted (informational, `-Z report-checks`) |
| W032 | Contract disabled by `@unsafe contract_off` |

# Part IV — Program Structure

# Chapter 18: Modules and Namespaces

Sigma organizes code into modules: files with the `.sig` extension. Every
module is a self-contained unit that can define functions, stores,
constants, type aliases, and predicates. Modules interact through explicit
`use` declarations, and the compiler resolves dependencies through a
project-root-aware path system.

## 18.1 A file is a module

Every `.sig` file is a module. The module's name is its filename without
the extension: `io.sig` is module `io`. Modules are not declared
explicitly; the file itself is the unit of compilation.

A module may contain:

- top-level `func` definitions, including `main`;
- `store` declarations;
- `const` bindings;
- `type` aliases;
- `pred` declarations;
- `use` statements.

There is no implicit `main`: a module without a `main` function is a
library module and does not generate a program entry point.

## 18.2 Execution modes

Each module operates in one of three execution modes, which control how
top-level declarations and statements are interpreted.

### 18.2.1 Mode declaration

The mode is specified at the top of the file, before any other code:

```sigma
mode[classic];   // or mode[mixed]; or mode[functional];
```

If absent, the default mode is `classic`. The mode applies to the entire
file. A module that wants top-level executable code opts in with
`mode[mixed]`; nothing runs before `main` unless some module asked for it.

### 18.2.2 Mode descriptions

| Mode | Behavior |
|---|---|
| `classic` (default) | Strictly C-like. No top-level executable code (C047); only declarations, including `main`. All top-level declarations (`const`, `store`, `func`, `type`) are just declarations; they do not execute. The entry point is `main`, which must exist somewhere in the program, not necessarily in this file. A classic file without `main` is a library, but it may still be linked with other files that provide `main` |
| `mixed` (opt-in) | Top-level declarations (`func`, `store`, `const`, `type`) are passive; they define symbols. Top-level executable statements, such as `io::out["hello"];` or `expr x = 42` outside any function, execute during module initialization, before `main` (if `main` exists). This is similar to C++ global constructors, which is why it is never the default: a program pays for initialization order only in the modules that ask for it |
| `functional` | All top-level definitions are treated as declarations only. No executable statements are allowed at the top level (C047), and the module does not execute anything unless explicitly invoked through a timeline (Section 18.3). No `main` is allowed in a functional module (error S051) |

Initialization order in `mixed`: within a module, top-level executable
statements run in textual order. Across modules, a module initializes
after every module it imports: the order is the topological order of the
import graph, dependencies first, with ties broken by the order of the
`use` declarations in the importer. Modules that import each other in a
cycle (Section 18.6) have no such order among themselves, so at most one
of them may initialize at run time (D049); the order is therefore always
defined, never left to the linker.
Section 18.3 shows how this order fits into the program's single execution
graph.

### 18.2.3 Mode compatibility

The **root module** (the one passed to the compiler as the program) decides
how the program starts:

- a `classic` or `mixed` root starts at `main`;
- a `functional` root starts at its `timeline` (Section 18.3).
  It must declare exactly one timeline (C045).

A module may import (`use`) another module only where the modes allow it:

| Importer \ Imported | `classic` | `mixed` | `functional` |
|---|---|---|---|
| `classic` | yes | no | yes |
| `mixed` | yes | yes | yes |
| `functional` | no | no | yes |

A forbidden import is error C042. The reasons:

- `classic` promises that no top-level code runs; importing a `mixed`
  module would bring initialization code in through the back door.
- `functional` modules are pure declarations, so any module may import
  them.
- A `functional` module may import only `functional` modules, so that no
  `main` and no initialization code can leak into a timeline-driven
  program.
- `mixed` is the bridge mode: it may import all three.

The standard library is written as `functional` modules (Chapter 25):
declarations only, so a module of any mode may import it.

### 18.2.4 Global mode (project-wide)

A `SIGMA.toml` file may set a global mode that applies to all modules
unless overridden:

```toml
[sigma]
mode = "classic"   # or "mixed" or "functional"
```

A file's own `mode[...]` directive overrides the global setting.

## 18.3 Execution hooks and timelines

Every program has exactly one **execution graph**: a set of steps (calls
and module initializations) and "runs before" edges between them. The
timeline is that graph written out. The other mechanisms are shorthand
that add steps and edges to it:

| Mechanism | What it contributes to the graph |
|---|---|
| `timeline { ... }` | Its entries, in the order written |
| `func f[] -> before[main]` | A step `f` and an edge `f` → `main` |
| `func f[] -> after[main]` | A step `f` and an edge `main` → `f` |
| `mixed` top-level code | One init step per module, ordered by `use` dependency (Section 18.2.2), all before `main` |

**Execution hooks.** Functions can attach to the program entry point:

```sigma
func setup[] -> before[main] { ... }
func main[] { ... }
func cleanup[] -> after[main] { ... }
```

`setup` executes before `main`, and `cleanup` executes after `main`.
Equivalent syntax uses `@`: `@before[main]`.

**Timeline blocks.** Execution order can be written out explicitly as a
visible execution graph:

```sigma
timeline {
    setup[];
    main[];
    cleanup[];
}
```

A timeline runs exactly the entries it lists, in order; listing a step
twice runs it twice. A program has at most one timeline (C048), declared in the
root module. A `functional` root must declare one; in a `classic` or
`mixed` program it is optional, and without one the graph is `main` plus
its hooks and the init steps.

**Combining mechanisms.** Hooks, the timeline, and `mixed` initialization
all feed the same graph, and the compiler checks it as a whole:

- **Cycles are errors.** If the edges cannot be satisfied in any order (for
  example `a -> before[b]` together with a timeline that runs `b` before
  `a`), the compiler reports C043 and names the cycle.
- **No silent merging.** A hook that restates an edge the timeline already
  contains (a `setup -> before[main]` hook plus a timeline listing `setup`
  before `main`) is error C044: state each ordering once, in one place.
- Every program therefore has one defined execution order, visible either
  in the timeline or derivable from the hooks and the import graph.

## 18.4 The `main` function

The entry point of a program is a function named `main`:

```sigma
func main[argc: i64, argv: rawptr[cstr]] return[i64] { ... }   // exit code
// or
func main[] { ... }   // no arguments, exits with 0
```

- `main` is defined like any other function, `func main[]`.
- Its return type is either `i64`, which becomes the process exit code, or
  absent, in which case the program exits with `0` when `main` returns.
  No other return type is accepted. The compiler knows which form it is
  compiling, so the entry stub (Section 31.2) reads the return register
  only for the `i64` form.
- The parameters are either absent or exactly `argc: i64, argv:
  rawptr[cstr]`, the C model the operating system hands over.
- If a program contains more than one `main` definition across all linked
  modules, the compiler emits a hard error (C023, duplicate main).
- If no `main` is found and the root module is not `functional`, the
  program is still valid: it does nothing and exits with status 0. An empty
  file, a file of only whitespace or comments, and a module of declarations
  without `main` are all valid programs. A library target (`--library`,
  book 24.5) is checked and kept as sigIL instead.
- `main` may appear in `classic` and `mixed` modules; a `functional` module
  rejects it (S051), since functional programs start at their timeline.

## 18.5 `use` — importing names

Modules are made accessible through the `use` statement, which supports
selective imports, aliasing, and qualified access.

### 18.5.1 Two separators, two meanings

Sigma spells compile-time namespace paths and runtime member access
differently, so that a reader can always tell where the file structure
stops and the program begins:

| Separator | Meaning | Left-hand side |
|---|---|---|
| `::` | "compiler, resolve this name in that module" | always a module (or a re-exported module) |
| `.` | member of a value or a type: a field, an op, a static, a variant | a value, a store, an enum, or an error set |

```sigma
use[std::io];
use[point from geo];

io::out[str]["hi"];                 // module member
expr p = point.default;             // store static
p.move[5, 3];                    // instance op
return Err[IOError.NotFound];       // error-set variant
expr f: io::File = io::open["a"]?;  // module type in a type position
```

`::` is single-purpose: the left side of `A::B` is a module, nothing else.
Store statics, variants, and fields never use `::` (C064), and a module
member is never reached with `.` (C063, whose fix-it rewrites `io::out` to
`io::out`).

### 18.5.2 Basic syntax

```
use[path];
use[path as alias];
use[item from path];
use[item, item, ... from path];
use[item from path as alias];
```

- `path` is a series of identifiers separated by `::`, of any depth.
  Example: `std::io`, `a::b::c`. `use[a::b]` is a syntax error with a
  fix-it to `a::b`.
- `item` is a single name (function, store, const, predicate, type alias,
  error set) defined in, or re-exported by, the module at the end of the
  path. Several items may share one `use`, separated by commas.
- `as alias` renames the imported module, or the single imported item.
  It is not allowed with more than one item; write separate `use`
  statements to alias several.

Path depth is not limited: `use[a::b::c::d]` resolves `a/b/c/d.sig` like
any other path.

### 18.5.3 Selective imports

```sigma
use[println from std::io];          // imports only the name 'println'
use[eprint from std::io as say];    // imports 'eprint' and renames it to 'say'
use[readln, write from std::io];    // imports both
```

A trailing comma may follow the last name, which is how `sigc fmt` writes a
list it splits over several lines (Section 27.12):

```sigma
use[
    println,
    eprint,
    from std::io
];
```

After a selective import, the imported name is available unqualified:

```sigma
use[println from std::io];

func main[] {
    println[["Hello"]];   // calls io::println
}
```

`io::out`, `io::print`, `io::in` and `io::scan` are not library members:
the compiler lowers them per argument type (Section 15.7), so a selective
import cannot name them (C020). After `use[std::io]` they are written
`io::out[x]`, `io::print[x]`; the importable names are the module's own
exports, such as `println`, `eprint`, `readln`, `write` and `read`.

The rest of `io`'s members are not imported. To access other members, you
must import them separately or import the module fully.

### 18.5.4 Full module imports

```sigma
use[std::io];            // imports the whole module under the name 'io'
use[std::io as ion];     // same, but aliased to 'ion'
```

Full imports bind the last path component (or the alias) as a namespace;
all public members of the module are then available through `::`:

```sigma
use[std::io];
io::out[str]["Hello"];   // qualified access
use[std::io as ion];
ion::out[str]["Hello"];
```

The namespace name is the only thing a full import binds. The module's
members are not injected, and a member path always starts at a name bound
in the current module: `std::io::out` is valid only if the current module
has a namespace named `std`, which `use[std::io]` does not create.

### 18.5.5 Qualified versus unqualified access

- Qualified: `module::member`, requiring a full `use[module]` import.
- Unqualified: `member`, working only if the member was imported
  selectively with `use[member from module]`.

If two selective imports bring the same name from different modules, it is
an error (D024). Use aliases to disambiguate.

Members re-exported by a module (Section 20.5) are reached the same way:
`lib::console::print` when `lib` re-exports a module as `console`.

### 18.5.6 C headers are modules

`use "math.h" as m { sin, cos };` (Section 26.4.3) binds the
namespace `m` exactly as a full import does, and the header's entities are
reached as `m::sin`. Both forms of `use` go through the same mechanism: a
frontend (the Sigma compiler, or sigcc for a header) produces a module
interface (Section 18.12), and the importer reads that interface.

### 18.5.7 Block-scoped `use`

A `use` may also stand as a statement inside a function body or any block.
It takes every form of Section 18.5.2, and its names are bound from the
statement to the end of the enclosing block, exactly like an `expr`
binding: they shadow file-level names and outer locals, a later local of
the same name shadows them in turn, and they are gone after the block's
closing brace. Two `use` statements of the same block that bind the same
name are ambiguous (D024), as at file level; a name bound by a glob (below)
is the exception, and an explicit import after it simply shadows it.

```sigma
func area[s: Shape] return[f64] {
    use[sqrt, pi from std::math];      // only this function sees them
    ...
}
```

A block `use` may name a module that the file does not import at the
top; the module joins the import graph like any other import (Section
18.6). A C header (Section 18.5.6) is imported at file level only, and
`export use` is a declaration, so neither may appear in a block.

**Variants.** Inside a block, the source of `from` may also be an enum
store or an error set in scope. Each imported variant name then stands for
`Source.Variant`:

```sigma
store[enum] Color { Red; Green; Blue; }

func warm[c: Color] return[bool] {
    use[Red, Green from Color];
    return c == Red || c == Green;      // Color.Red, Color.Green
}

func name[c: Color] return[str] {
    use[* from Color];                  // every variant of Color
    match c {
        Red => { return "red"; },
        Green => { return "green"; },
        Blue => { return "blue"; },
    };
}
```

`as` renames a single variant (`use[Denied as no from Fail]`). The glob
`*` imports every variant, but never hides a name the block can already
see as a local; a glob cannot be renamed. A glob always names an enum or an
error set: a module's names are listed one by one (C065). A variant the
source does not have is C020. A source that is neither a module nor an
enum or error set is D039. When a module and an enum share the source's
name, the module is meant.

### 18.5.8 Capability imports: `with`

An import may say what the module is allowed to do on the importer's
behalf, as a list of effects (Section 17.9.4) after `with`, which comes
last:

```sigma
use[std::encoding::json with alloc];
use[fetch from client with net, alloc];
use[checksum from mathx as sum with none];
```

A use of a function, operation or constant of that module must stay within
the grant, or it is C066. The check looks through every call, in any
module, and a note says how the effect is reached:

```text
error[C066]: 'parse' has fs, which the import of std::encoding::json does not grant
```

- `with none` grants nothing: the module may only compute.
- `fs`, `net` and `proc` include `io`, and an effect declared as a marker
  includes what it lists.
- `state` needs no grant. A module's globals are its own.
- Code the importer passes in, a callback or a store behind an interface,
  has the importer's effects, not the module's.
- The grant belongs to the module that declares the code. It covers an
  operation called on a value whose type comes from the module, however the
  value was obtained. A module that was not imported here is covered by the
  grants of the imports that lead to it.
- In a `use[a::{b, c} with io]` group the grant applies to each entry. A C
  header has the effect `ffi`. An import of an enum's variants runs no code
  and takes no `with`.

An import without `with` is not restricted, and grants are a choice each
module makes for itself. `defaults[capabilities];` makes them mandatory in a
module: an import without one is C067.

A grant is a statement about source code, checked when it is compiled. It
costs nothing at run time, and it is not a sandbox: it does not contain a
module that lies about an `@asm` body or forges a function pointer in an
`@unsafe` block. Search for those two when auditing one.

## 18.6 Namespace depth and canonicalization

The compiler resolves a path by splitting on `::`. Each component refers
to a module name; the final component is the module, and preceding
components are nested directories.

Examples:

- `std::io` resolves `std/io.sig`.
- `a::b::c` resolves `a/b/c.sig`.

Search order: when a module is referenced via `use`, the compiler searches:

1. relative to the current module's directory, if the path is relative;
2. relative to the project root, as defined by `SIGMA.toml`;
3. in the standard library (`std/`).

Project root determination: the compiler looks for a `SIGMA.toml` in the
current working directory, then in parent directories recursively. The
first found `SIGMA.toml` defines the project root, the directory containing
it. All module paths resolve relative to that root; absolute paths are not
allowed.

Nested roots: if a subdirectory contains its own `SIGMA.toml`, that root is
used for modules inside that subtree, and any `use` from those modules
resolves relative to that sub-root. Libraries can thus have their own
roots, independent of the parent project.

**Imports may form cycles.** The `use` declarations of a program form a
directed graph between modules, and modules may import each other,
directly (`a` uses `b`, `b` uses `a`) or through others. Names do not
depend on order: every module's declarations are known before any is
resolved, so `a` may call `b::f` while `b` calls `a::g`, and a constant
may use one from the other side (`const START: i64 = b::STEP + 2;`).
Each strongly connected component of the graph is compiled as one unit
(Section 18.12.7).

Two things stay errors. A value that depends on itself through the cycle
(`const A = b::B + 1;` with `const B = a::A + 1;`) is S047. And since the
imports cannot order the initialization of modules that import each
other, at most one module of a cycle may initialize at run time (a global
with a computed initializer, or a `mixed` module's top-level statements):
two is D049, which names both. A cycle may not pass through a prebuilt
library (Section 24.5), whose modules were compiled before the program.

The canonical name of a module is its full path from its root, written
with `::` (`std::io`, `mods::mathx`). Two modules with the same file name
in different directories are different modules, and their symbols never
collide (Section 28.2.5).

### 18.6.1 Directory packages

A path that names a directory rather than a file names a **directory
package**: `use[shapes]` with `shapes/a.sig` and `shapes/b.sig` but no
`shapes.sig`. At each search root a file wins over a directory, so the
hub-file layout (`io.sig` beside `io/`) keeps its meaning; the directory
is tried after `.sig` and `.sigs` at the same root, before the next root.
A directory whose files import each other by module path (`std/crypto/`,
whose `hmac.sig` has `use[std::crypto::sha2]`) is a directory of modules,
not a package: naming it is "module not found" (D039), and each file is
imported on its own.

A directory package's members are the `.sig` files directly inside it,
in name order. Child directories are not members: each is a package of
its own (`use[inner]` from `shapes/a.sig`). Each member is still a module
of its own — its own source, diagnostics, imports, mode and symbol prefix
(`shapes::a`) — but the package gives them one namespace:

- **One export table.** `shapes::total` and `use[area from shapes]` find
  an exported declaration of any member. Visibility is unchanged: a
  `private` member is C040 from outside, an `internal` member is C040
  from outside the directory.
- **One top-level namespace.** A member sees every non-private top-level
  declaration of its siblings by its plain name, with no `use`. Siblings
  may therefore call each other in a cycle (`even` in `a.sig` calls `odd`
  in `b.sig`, which calls `even`): there is no import edge between them.
  Two siblings may not declare the same non-private name (C023/D024); a
  `private` declaration is file-local, so two siblings may each have
  their own.
- **File-local imports.** A member's `use` bindings are its own. A
  sibling does not see them, as in Go.

A member may import its own package (`use[shapes]` in `shapes/a.sig`):
that is an import cycle, legal like any other (Section 18.6). A member may
also be imported as a file (`use[shapes::a]`); it is then the same
module.

## 18.7 Member visibility (public/internal/private)

By default, top-level definitions are public, visible from other modules.
To hide a member, prefix it with `private` or `internal`:

```sigma
// in math.sig
const PI: i64 = 3;                 // public
private const E: i64 = 2;          // this module only
internal func table[] return[i64] { return 7; }   // this package only
```

Access rules:

- A private member is accessible only from within the same module, via its
  unqualified name.
- An internal member is accessible from the modules of the same package:
  the modules in the declaring file's directory. The whole standard library
  is one package, so its raw layers are `internal` to `std`. Access from
  another package is C040; `-C internals` lifts the check (for the tests of
  such a layer).
- Public members are accessible from other modules via qualified names or
  selective imports.
- `use` can import only public members.

Re-exports: a module re-exports an imported module or item with
`export use[...]` (Section 20.5). The full visibility model, including
`export`, is Chapter 20.

## 18.8 `from` and `as` in `use`

`use[item from path as alias]` is fully supported; both `from` and `as` are
optional.

| Syntax | Meaning |
|---|---|
| `use[std::io]` | Import module `std::io` as `io` |
| `use[std::io as ion]` | Import module `std::io` as `ion` |
| `use[println from std::io]` | Import `println` from `std::io` as `println` |
| `use[println from std::io as say]` | Import `println` from `std::io` as `say` |
| `use[readln, write from std::io]` | Import `readln` and `write` from `std::io` |

An alias applies to one name; a `use` with several items takes no
`as`.

## 18.9 `main` and library modules

- A module with `main` is an executable, when linked with all its
  dependencies.
- A module without `main` is a library.
- If two modules each define `main`, the linker or compiler reports
  duplicate main.
- A `main` defined in a `mixed` module runs after the top-level
  initialization of every `mixed` module, in the dependency order of
  Section 18.2.2. `classic` modules have no initialization, so their `main`
  is the sole entry point.
- A program whose root module is `functional` has no `main`; it starts at
  the root's timeline (Section 18.3).

## 18.10 Module-local declarations and exports

All top-level declarations in a module are public unless marked
`private`; `export` additionally marks a public declaration as stable API
(Chapter 20). Store fields have their own visibility (private by default,
`public` to expose), independent of module-level visibility.

## 18.11 Module defaults (`defaults[...]`)

Module modes (`classic`, `mixed`, `functional`) control how top-level
statements execute. A separate declaration controls the module's
correctness defaults. It is opt-in and per-module:

```sigma
defaults[immutable];
```

- `immutable`: bindings are immutable unless declared otherwise.
  `expr x = 10;` is fixed for its scope; `mut x = 10;` requests a mutable
  binding. Function parameters are always immutable.

```sigma
defaults[effects];
```

- `effects`: functions must declare their effect level (Section 17.9.1).
  Undeclared functions default to `pure` rather than stateful, and any
  state change or I/O requires an explicit effect annotation:

```sigma
effect[state] func counter_tick[] { ... }
effect[io] func log_line[msg: slice[u8]] { ... }
```

An `effect[...]` clause makes the function stateful and bounds what it does
(Section 17.9.4). The levels are written as themselves: `pure`, `readonly`,
`isolated` (Section 5.13), and `@unsafe`.

```sigma
defaults[capabilities];
```

- `capabilities`: every `use` states what it grants (Section 18.5.8).

They compose: `defaults[immutable, effects];`. Violations are ordinary
semantic errors — mutation of an immutable binding is S009, and an effect
violation is the purity enforcement of Section 17.9. Defaults apply only
to the module that declares them; neighboring modules keep systems-mode
behavior, so a functional core can sit next to imperative drivers in one
project without either side changing its rules.

## 18.12 Module interfaces and separate compilation

Every module is compiled exactly once per build configuration, after the
modules it imports, and against their **interfaces**, never their source.
Compiling a module produces its code (sigIL, then an object file) and its
interface, `<module>.sigi`. An importer reads the interfaces of the modules
it imports, and the interfaces those interfaces import in turn (a body an
interface carries is checked in its own module's scope), and never a
source file other than its own. The work of compiling a module is
therefore its own source plus interfaces, which hold declarations only,
and the total work of a build is linear in the size of the program.

### 18.12.1 Contents

A module interface is Sigma declaration text that the compiler writes from
the module's tokens and reads back with the ordinary parser. Comments and
layout are dropped, so only a change of meaning changes an interface. It
holds:

| Entry | Why the importer needs it |
|---|---|
| The module's mode, explicitly | Mode compatibility (Section 18.2.3), whatever `SIGMA.toml` said |
| Its `use` declarations, with canonical paths and explicit bindings | Resolving the names in its declarations and in the bodies below |
| Every top-level declaration, private ones still marked `private` | Type checking calls and constructions; privacy is still enforced (C040) |
| Store declarations: fields with their types and visibility, constants, invariants, op signatures | The importer computes the same layout from them, for `sizeof`, field access and by-value passing |
| Signatures with their effect levels, effect sets, contracts and hook clauses | Purity checking (Section 17.9), contract modes, and the execution graph the root assembles (Section 18.3) |
| `const` declarations, a computed value written as its literal | Importers do not re-run the evaluation that produced it (Section 21.3) |
| `export use` entries pointing at the final declaration | Re-exports resolve in one step (Section 20.5) |
| The bodies of generic declarations, of `pure` and `@comptime` functions, and of functions whose signature their body decides (`T!_`, `return[num]`) | Monomorphization (Section 16.2), compile-time evaluation across modules, and completing those signatures |

Everything else is left out: other function and op bodies (the object
file has their code), top-level statements and the timeline (they run
only as part of their own module), and declarations generated at compile
time (the importer generates them again from the generator it can see).

An inferred effect set that is not empty is written as `effect[_: ...]`,
each effect by its canonical path (`effect[_: io, client::config 5]`); the
number after an effect with operations is twice their count, plus 1 when
one of them is an `abort op`, which is all that a module passing the effect
on needs to know. The `_` marks the set as inferred: importers use it for
grants and for passing handlers, never as a promise.

A selective import is written into the interface as the declaration it
resolved to, `use[clamp from mods::util as clamp]` even when the source
imported `clamp` from a module that re-exports it, so a chain of
re-exports is followed once, when the re-exporting module is compiled.

Canonical module paths come from where the file is: its path below its
library directory or the program's root directory, `/` written as `::`
(`std::io`, `mods::util`). Two files that would get the same canonical
path are told apart by a suffix.

A computed `float` constant whose value has no exact decimal spelling
keeps its initializer, and the importer folds it again. A `use header`
module is never written as an interface: each importer translates the
header itself (Section 26.4.3).

### 18.12.2 What is rebuilt

Each module has a cache key, a SHA-256 over:

- its source bytes;
- the interface hash (the SHA-256 of the `.sigi`) of each module it imports;
- the identity of the compiler, the backend and the runtime;
- the target, the optimization level, and the options in force;
- the contents of every other file its last compilation read (an embedded
  file), and of a `SIGMA.toml` only the settings a module compile reads. The
  rest of that file, such as `[project]` or `jobs`, can change without
  recompiling a module.

File modification times are never consulted. A module whose key is
unchanged is not recompiled: its cached interface and object are used,
and the diagnostics its compilation reported (warnings) are shown again.
A module that uses `use header` or `internc` is always recompiled, because
the C files those include are not tracked.

Because importers key on interface hashes, rebuilding stops as soon as an
interface comes out unchanged. A comment or a function-body change in `b`
recompiles `b` alone, unless the new body changes the function's inferred
effect set, which is part of the interface. A change to `b`'s declarations recompiles `b` and
the modules that import it, and goes further only if their own interfaces
change in turn.

The cache is `.sigma-cache/mod/<arch>/` in the program's root directory
(the nearest `SIGMA.toml`'s directory, else the root module's), or the
directory `SIGMA_CACHE` names. `sigc -v` reports each module as a hit or a
miss, in build order; the modules themselves compile concurrently, up to
`-j N` (Section 28.3.1). `-S`, `--library`, and `--whole` compile the
whole program in one process instead, without the module cache.

### 18.12.3 Generic instances across modules

A module that instantiates a generic emits that instance itself, under a
name derived from the generic's module, its name, and its type arguments
(Section 28.10.5), with weak linkage. Two modules that both use `box[i64]`
from `c` therefore emit the same symbol, and the linker keeps one copy. No
module depends on another's instances, so the import graph stays the only
dependency between compilations.

### 18.12.4 Initialization and the entry

Each module's own initialization (its non-constant global initializers
and, in a `mixed` module, its top-level statements) is compiled into a
function of that module. The root module's entry calls those functions in
the import order of Section 18.6, then its own initialization, then the
hooks and `main` (Section 18.3).

### 18.12.5 Directory packages are one unit

A directory package (Section 18.6.1) is compiled as one unit, because its
members may refer to each other in a cycle. Its key is taken over every
member's path and source, and the interfaces of every module any member
imports; its object holds all members' code, each under its own symbol
prefix and with its own initialization function.

Its interface is one file, `<package>.sigi`, in which each member's
interface follows a header line:

```
//@sigma-package shapes /path/to/shapes/
//@member shapes.a /path/to/shapes/a.sig
...shapes::a's interface (Section 18.12.1)...
//@member shapes.b /path/to/shapes/b.sig
...
```

An importer that reaches the package, or any one member, loads the whole
file once. A library manifest (Section 24.5) lists the package, not its
members.

### 18.12.6 The symbol index: declarations loaded on demand

An interface ends with an index of the declarations an importer may leave
unread: functions, constants, stores, type aliases and globals whose text,
outside string literals, carries no hook clause (`->`) and no attribute
(`@`) other than an intrinsic or a hint on the declaration itself
(`@unsafe`, `@hasOp`, `@tagName`, `@typeName`, `@fieldNames`, `@minVal`,
`@maxVal`, `@callee`, `@actual`, `@zork misuse`, `@zork deprecated`), each
with the `#[...]` items before it. Every entry gives the declaration's byte
range, its name, and the indexed names its text refers to; a `//@keep`
line lists the indexed names the rest of the interface refers to.

A `private` declaration that nothing else in the interface refers to is
left out altogether. Only its name stays, on a `//@private` line, so that
an importer that names it is told it is not public (C040) rather than
that it does not exist. Changing such a declaration leaves the interface
unchanged.

```
//@lazy 83 125 helper
//@lazy 125 155 odd inner_util
//@private scratch
//@keep point
//@index 1547
```

An importer loads the always-read text (the mode, the imports, and every
declaration not in the index), the indexed declarations whose names its
own text spells, the `//@keep` names, and everything those refer to in
turn. A directory package's members form one index, since siblings name
each other. A module reached a second time, by an importer that spells
more names, has only the missing declarations parsed and added. A
re-export (`export use`) passes on what the re-exporting module's
importers need. Text that builds names at compile time (a name hole,
`ident_(...)`) needs every declaration.

The index is part of the interface's text, so it enters the interface's
hash; what an importer leaves unread never changes what the program
means. `SIGMA_LAZY_IFACE=0` reads every declaration.

### 18.12.7 Import cycles are one unit

Modules that import each other cannot be compiled one after the other
against each other's interfaces. The build therefore condenses the graph:
every strongly connected component of more than one unit (a module, or a
directory package) becomes one unit, compiled by one compile that reads
all of its sources and the interfaces of everything outside it. The units
then form a DAG, and are scheduled and cached as in Section 18.12.2: the
key covers every source of the component and the interfaces it imports.
The component's object holds every module's code, each under its own
symbol prefix, and its interface is one file in the form of Section
18.12.5, in which every module of the component has its section and an
importer of any of them loads the file once. A library manifest lists
every module of a component, with the component's one interface and
object.

## 18.13 Error codes

| Code | Scenario |
|---|---|
| C023 | Duplicate `main` function across modules |
| D024 | Duplicate namespace (two imports bring the same name) |
| D039 | Module not found (with search paths listed) |
| C040 | Module member is not public |
| C042 | Import not allowed between these module modes (Section 18.2.3) |
| C043 | Cycle in the execution graph (contradictory ordering) |
| C044 | Execution hook restates an edge already in the timeline |
| C045 | `functional` root module without exactly one `timeline` |
| C047 | Top-level executable statement in a `classic` or `functional` module |
| C048 | More than one `timeline` in a program |
| C063 | Module member accessed with `.` (write `module::member`) |
| C064 | `::` after something that is not a module (use `.`) |
| C066 | Code of an imported module has an effect that its `with` does not grant (Section 18.5.8) |
| C067 | An import without `with` in a module that declares `defaults[capabilities]`, or a `with` on an import of variants (Section 18.5.8) |
| D049 | Initialization cycle: two modules that import each other both initialize at run time |
| S051 | `main` defined in a functional module |

# Chapter 19: Scope and Name Lookups

This chapter defines how the compiler resolves names, identifiers, to their
declarations. Sigma has a hierarchical scope system with separate
namespaces for values and types.

## 19.1 Scope hierarchy

Scopes are nested. An inner scope can shadow an outer scope, with a
warning.

| Scope level | Contains | Lifetime |
|---|---|---|
| Global (project) | Module names (from `use`), top-level `main` across files | whole compilation |
| Module (file) | Top-level `func`, `store`, `const`, `type` aliases, `pred`, `use` bindings | the entire file |
| Store body | Field names, nested op/func names | within the store declaration |
| Function/op body | Parameters, local `expr` / `mut` / `array` bindings | the function's execution |
| Block | Locals declared inside `if`, `limit`, `match`, or `{ ... }` | the block's execution |

Order of lookup: inner to outer. The compiler stops at the first match.

## 19.2 Name spaces

Sigma separates names into two independent spaces:

| Space | Contains |
|---|---|
| Value namespace | Functions, variables (`expr`, `mut`), constants (`const`), predicates, store instances, and imported selective names (`use[item from path]`) |
| Type namespace | Store names, type aliases, and built-in type constructors (`int`, `ptr`, `array`, etc.) |

You can have a type `Point` and a variable `Point` in the same scope
without conflict. But you cannot have two `func` with the same name (value
namespace) or two `store` with the same name (type namespace). Conflict
across spaces is allowed; conflict within a space is a hard error.

## 19.3 Unqualified name lookup (value namespace)

When the compiler sees an identifier `x` in an expression context (r-value
or l-value), it searches:

1. Current block locals, including loop variables and `expr` / `mut`
   bindings.
2. Function/op parameters, including the implicit `self` instance
   parameter.
3. Store fields are not injected into the scope; they are accessible only
   through an instance variable (`self.field` or `p.field`). This keeps
   field access explicit and avoids ambiguity.
4. Explicitly captured names in the current closure's capture list.
5. Top-level module definitions (functions, constants, predicates) in the
   current file.
6. Selectively imported names (`use[item from path]`), which are injected
   into the module's value namespace.
7. Full module imports (`use[path]`) are not injected unqualified; they
   must be accessed qualified (`module::member`).
8. If not found, error C020 (undefined identifier).

## 19.3.1 Closure capture resolution

A closure body has a normal lexical scope, but captured names resolve
through an explicit capture environment rather than reaching arbitrarily
into the enclosing activation.

Required rules:

- Every captured identifier must exist in the immediately enclosing lexical
  environment or be explicitly qualified.
- A closure cannot capture a name merely because it is referenced in the
  body; such a reference is a compile-time error (S063) with a diagnostic
  that names the missing capture.
- Nested closures must capture from their immediate lexical scope, with
  explicit forwarding when an outer closure has already captured a binding.
  This avoids hidden transitive environment construction.
- Shadowing must be diagnosed exactly like other lexical shadowing (W023)
  and must never change which binding a capture refers to after capture
  checking.

Example:

```sigma
mode[mixed];
const GLOBAL: i64 = 42;
use[println from std::io];   // println is now in the value namespace

func main[] {
    expr x = 10;              // local
    println[["hello"]];       // selective import → ok
    io::println[["hello"]];   // error C018: 'io' is not bound (std::io was not imported fully)
}
```

## 19.4 Unqualified name lookup (type namespace)

When the compiler sees a type identifier, such as in `array[T, N]`,
`func[...] return[R]`, or a store name, it searches:

1. Built-in type constructors (`int`, `float`, `array`, `ptr`, `func`,
   `store`, and so on).
2. Type aliases defined in the current module, or imported via
   `use[type from path]`.
3. Store names defined in the current module, or imported via
   `use[store_name from path]`.
4. Imported full modules: type names are not injected unqualified; use
   `module::TypeName`.

If not found, error C051 (unknown type).

## 19.5 Qualified lookup (`::` and `.`)

Sigma has two qualified forms, and the separator alone says which lookup
runs (Section 18.5.1).

**Module paths, `a::b::c`.** The head `a` must be a namespace bound in the
current module: a full import (`use[std::io]` binds `io`), its alias, a
`use header` namespace, or the built-in `io`. Each following component is
looked up in the export table of the module named so far (Section 20.5):

| `a::b` where `b` is... | Result |
|---|---|
| A public declaration of `a` | That declaration (function, store, const, type alias, predicate, error set) |
| A module `a` re-exports | Another namespace; the path continues (`lib::console::print`) |
| A private declaration of `a` | Error C040 |
| Absent | Error C029 (unknown member name) |

If `a` is not a namespace, for example a store, an enum, or a local,
`a::b` is error C064 with a fix-it to `a.b`. A module path names a
declaration, never a value: it can be the left side of a `.` (as in
`geo::point.default`), but `.` never leads back into `::`.

**Member access, `a.b`.** The base `a` is resolved first, by unqualified
lookup (or as a module path), and then:

| Base `a` resolves to... | Then `b` is looked up as... |
|---|---|
| Store instance (e.g. `p` of type `point`) | A public field (`p.x`) or public op (`p.move`) |
| Store name (e.g. `point`, or `geo::point`) | A static field or static op (`point.default`) |
| Enum or error set (e.g. `IOError`) | A variant (`IOError.NotFound`) |
| Any other value | A built-in member such as `.len`, `.tag`, `.re` |
| A namespace | Error C063: a module member is written `module::member`; the fix-it rewrites `.` to `::` |

A base that is a store, enum, or error set but has no such member is error
C029. A base that has no members at all is error C028.

Because the two forms never overlap, a lookup never has to guess whether
`a` is a module or a value, and a local named like a module does not
change how `io::out` resolves: module paths start only at namespace
bindings.

## 19.6 `use` and selective import resolution

`use[item from path]` injects `item` into the current module's value
namespace, or type namespace if `item` is a type alias or store name.

```sigma
use[println from std::io];   // injects 'println' (value)
use[Point from math];    // injects 'Point' (type)
use[sin, cos from math]; // injects both
```

Conflict within a namespace:

- Two selective imports bringing the same name: error D024.
- A selective import bringing a name that already exists in the module:
  error D024.

Aliases: `use[println from std::io as say]` injects `say` instead of
`println`, avoiding conflicts.

A selective import resolves through the source module's export table, so
an item that module re-exports (Section 20.5) can be imported like one it
declares.

## 19.7 Shadowing rules

An inner scope may shadow an outer scope's name:

```sigma
const x: i64 = 10;
func main[] {
    expr x = 20;   // shadows global x
    io::out[int][x];   // prints 20
}
```

Warnings:

- Shadowing a module-level name emits W023 (shadowing outer declaration).
- Shadowing a parameter emits W023.
- Shadowing is allowed, but the compiler flags it to avoid confusion.

Disallowed shadowing: you cannot shadow a selectively imported name with a
local of the same name in the same module scope; that is a conflict, not
shadowing. Locals live in function scopes nested inside the module scope,
so shadowing there is allowed (with W023).

## 19.8 Declarations and module initialization

Every function is defined with `func` and its body (Section 13.1.1); there
are no forward declarations. `func foo` registers `foo` in the module's
value namespace for the whole module, so it can be called above its
definition, and its body runs only when called: a definition never
executes during module initialization, even in `mixed` mode. Only
top-level executable statements do (Section 18.2.2).

## 19.9 Module path resolution (dependencies)

`use[path]` resolution happens before name lookup. Paths are resolved to
files using the project root (`SIGMA.toml`) and the importing file's
directory (Chapter 18).

- `use[a::b::c]` resolves file `<root>/a/b/c.sig`.
- If the file is not found, error D039 lists the search paths.
- If the imports form a cycle, the modules on it are compiled together
  (Section 18.12.7); two of them initializing at run time is D049.

Once the module's interface is loaded (Section 18.12), its public members
are available for qualified lookup.

## 19.10 Name lookup in generics

Within a generic function, type parameters (`T`) are in the type namespace
and shadow any outer type name of the same name:

```sigma
type T = i64;      // global T
func id[T][x: T] return[T] {  // T shadows the global type alias
    return x;
}
```

The generic parameter `T` is valid only inside the generic function body.
Outside, the global `T` is visible again.

## 19.11 Error and warning codes

| Code | Scenario |
|---|---|
| C020 | Undefined identifier (value lookup failed) |
| C028 | Base of qualified access is not a module, store, or instance |
| C029 | Member access: unknown field name |
| C051 | Unknown type (type lookup failed) |
| D024 | Duplicate name in value or type namespace (import or definition) |
| C063 | Module member accessed with `.` |
| C064 | `::` after something that is not a module |
| D039 | Module not found (path resolution failed) |
| D049 | Initialization cycle between modules that import each other |
| W023 | Shadowing outer declaration |

# Chapter 20: Visibility and Export Controls

This chapter defines how symbols (functions, stores, constants, types,
predicates) are exposed across module boundaries. Default visibility is public for top-level
declarations and private for store fields, with fine-grained control via
`private`, `export`, and re-export mechanisms.

## 20.1 Visibility levels

| Level | Keyword | Scope | Access |
|---|---|---|---|
| Public (default) | | any importing module | accessible from any module (or dependent package) that imports this module |
| Internal | `internal` | current package only | accessible from the modules in the declaring file's directory (all of `std` for the standard library, Section 18.7) |
| Private | `private` | current module only | accessible only within the same `.sig` file |
| Exported | `export` | any importing module | same reach as public, but explicitly marks the symbol as part of the stable public API |

Default rules:

- Top-level `func`, `store`, `const`, `type`, `pred`: public, visible to
  all.
- Store fields: private, visible only inside the store's module and only
  through instance access.
- Store `op`: public, as part of the store's interface.
- `use` declarations: module-local, not exported unless explicitly
  re-exported.

## 20.2 `private` — hiding internals

Use `private` to restrict access to a symbol within its module:

```sigma
// math.sig
private const INTERNAL_EPSILON: f64 = 1e-9;   // not visible outside

private func helper[x: f64] return[f64] {
    return x * x;
}

func public_sqrt[x: f64] return[f64] {
    // Can access private symbols inside the same module
    if[abs[x] < INTERNAL_EPSILON] { return 0.0; };
    return helper[x];   // OK
}
```

Error:

```sigma
// main.sig
use[math];
expr e = math::INTERNAL_EPSILON;   // error C040: module member is not public
```

## 20.3 `export` — explicit public API

`export` is semantically identical to `public`, but it serves as
documentation and API boundary marking: it states that the symbol is part
of the module's stable API. The documentation generator, `sigc doc`,
includes only exported symbols by default (Section 27.15).

```sigma
// lib.sig
export func add[a: i64, b: i64] return[i64] { return a + b; }

// internal helper (not exported)
func helper[x: i64] return[i64] { return x * 2; }
```

## 20.4 Store field visibility

Store fields are private by default. To expose a field for external read
and write, mark it `public` (or `export`):

```sigma
store point {
    x: i64;          // private → accessible only via ops
    public y: i64;   // public → accessible via instance dot
}
```

Access rules:

- private field: accessible only from within the store's module, via
  `self.field` in ops, or via `p.field` when the access occurs inside the
  same module.
- public field: accessible from any module that has a store instance.

```sigma
// main.sig (different module)
use[point from geometry];
expr p = point[x = 10, y = 20];
io::print[p.y];   // OK (public)
io::print[p.x];   // error C036: store field is not public
```

## 20.5 Re-exports

A module can re-export symbols from another module, making them available
under its own namespace:

```sigma
export use[std::io];              // re-export the entire io module (as `io`)
export use[println from std::io];  // re-export only `println`
```

Semantics:

- The re-exported symbols become part of the current module's public API.
- They are accessible via the current module's name: `my_mod::println`, if
  `my_mod` re-exports `println`; `my_mod::io::println`, if it re-exports
  `io`.
- The original module's name is still accessible when imported directly.

```sigma
// stdlib.sig
export use[std::io];           // re-export std::io
export use[std::core::math as m];    // re-export std::core::math as `m`

// main.sig
use[stdlib];
stdlib::io::println[["hello"]];    // works (re-exported)
stdlib::m::sin[3.14];          // works (re-exported with alias)
```

Only public symbols can be re-exported. `export use[helper from util]`
where `helper` is private to `util` is error C061; a selective import of a
private symbol is already C040, and C061 is reported instead when the
import is an `export use`.

Two re-exports, or a re-export and a declaration, that give the module the
same public name are error C062. Rename one with `as`.

**Re-exports are flattened.** When a module is compiled, the compiler
builds its export table: one entry per public name, each pointing directly
at the declaration it denotes. A re-exported item is entered as the
original declaration, not as a reference to the module it came from, and a
re-exported module is entered as that module's own namespace. The table is
written into the module interface (Section 18.12). An importer that looks
up `stdlib::println` reads one entry and is done; it never follows a chain of
re-exports, however long the chain was when the export table was built.

## 20.6 Re-export aliases

Use `as` to rename a re-exported symbol:

```sigma
// lib.sig
export use[std::io as console];   // re-export io as console
export use[std::core::math as m];       // re-export math as m
export use[println from std::io as say];
```

Usage:

```sigma
use[lib];
lib::console::print["hello"];
lib::m::sin[3.14];
lib::say[["hi"]];
```

## 20.7 Hiding a public symbol

To make a top-level symbol module-only, mark it `private`. There is no way
to un-export a default-public symbol except by explicitly marking it
private:

```sigma
// module.sig
func visible[] { ... }        // public by default
private func hidden[] { ... } // private
```

For API stability, `export` is preferred: only symbols marked `export` are
considered stable. Unmarked public symbols remain visible.

## 20.8 `use` and module-local imports

`use` declarations are module-local. A plain `use` never propagates to
importing modules, whether it imports a whole module or selected items;
only `export use` does:

```sigma
// a.sig
use[std::io];             // local to a.sig only
use[println from std::io];    // also local

func f[] {
    io::println[["hello"]];   // OK (inside a.sig)
}

// b.sig
use[a];
a::io::println[["hello"]];    // error C029: a exports no member 'io'
a::println[["hi"]];        // error C029: a exports no member 'println'
```

Re-export to make them available:

```sigma
// a.sig
export use[std::io];        // re-export io
export use[println from std::io];
```

## 20.9 Summary of visibility levels

| Visibility | Accessible within module | Accessible from other modules | Part of API documentation? |
|---|---|---|---|
| Default (public) | yes | yes | no (unless `export`) |
| `internal` | yes | only within its package | no |
| `private` | yes | no | no |
| `export` | yes | yes | yes |

Recommendation: use `export` for the stable public API, default public for
experimental or internal APIs that may change, and `private` for
implementation details.

## 20.10 Tooling integration

A comment directly above a declaration documents it; `sigc nit`'s
`missing-docs` lint (N013, in the pedantic group) reports a public function
without one. `sigc doc` turns these comments, with Zork's account of each
declaration, into pages, and `sigc explain FILE::NAME` shows one in the
terminal (Section 27.15).

## 20.11 Error codes

| Code | Scenario |
|---|---|
| C036 | Store field is private (accessed from outside) |
| C040 | Module member is private (accessed from outside) |
| C061 | Attempting to re-export a private symbol |
| C062 | Duplicate export name (two re-exports, or a re-export and a declaration, with the same name) |
| W030 | Public symbol without `export` or doc comment (suggests adding `export` for stable APIs) |

# Chapter 21: Compile-Time Execution

Compile-time execution (CTE) is the mechanism by which Sigma evaluates pure
expressions and functions during semantic analysis, producing concrete
compile-time values (CTVs) that drive type construction, constant
propagation, and symbolic mathematics. The compiler contains an interpreter for a pure
subset of Sigma. It executes code when the result
is needed at compile time, such as for `const` initializers, dimension
expressions, and generic arguments, or when a pure function is called with
CTV arguments. CTE has no side effects, no I/O, and no unbounded
loops.

## 21.1 What is a compile-time value?

A CTV is a compiler-internal node representing a value known at compile
time. CTVs are immutable and locationless: they have no address.

| Kind | Representation | Example |
|---|---|---|
| `CTV_Int` | Arbitrary-precision integer | `42`, `-1`, `2^200` |
| `CTV_Float` | IEEE 754 double (`f64`) | `3.14`, `1e20` |
| `CTV_Bool` | Boolean | `true`, `false` |
| `CTV_String` | Fat pointer `{ data, len }` to `.rodata` | `"hello"` |
| `CTV_Null` | Null value | `null` |
| `CTV_Aggregate` | Structured constant (store instance) | `point[x=10, y=20]` |
| `CTV_Union` | Tagged union constant | `const u: union[i64, str] = 42;` |
| `CTV_Sym` | Symbolic expression graph | `grad[f wrt x]` |
| `CTV_Type` | A type node (used in generics) | `i64` when `T` is instantiated |
| `CTV_Code` | A function pointer (rare) | `addr[add]` |

`CTV_Int` is always an arbitrary-precision value (Section 2.2.5.3).
Integer literals are first `CTV_Int` values; they materialize to
`int[signed, width]` when a target type is required. There is no separate
`bigint` path; the compiler handles exact arithmetic for any width at
compile time.

A constant's value cannot depend on itself, directly or through other
constants: `const A: i64 = B; const B: i64 = A;` is S102.

Inference: integer literals default to `CTV_Int` (arbitrary precision);
float literals default to `f64` CTV; string literals are `str` CTV (fat
pointers).

## 21.2 CTE contexts

The compiler executes code when any of these constructs require a CTV:

| Context | What is evaluated | Example |
|---|---|---|
| `const` initializer | RHS expression | `const x: i64 = 40 + 2;` folds to `42` |
| Dimension expression | Integer expression in `array[T, N]` | `array[i32, 1 << 8]` folds to `256` |
| Generic type argument | Type parameter (must be a type CTV) | `box[i64]` |
| Generic function inference | Unifying argument types | `add[10, 20]` gives `T = i64` |
| Pure call with CTV args | The called function body | `abs[-5]` folds to `5` |
| `sym` reduction | Symbolic operations | `grad[f wrt x]` produces a derivative graph |
| `if` condition in CTE | Conditional constant folding | `if[true] { 42 } else { 0 }` folds to `42` |
| `match` on a CTV union | Pattern extraction | `match u { i64 => u, _ => 0 }` yields the payload |

If a value in one of these contexts cannot be reduced to a CTV, for example
because it depends on a runtime variable, the compiler reports an error:
P031 for dimensions, S052 for const initializers.

## 21.3 The CTE interpreter

The compiler contains a built-in interpreter that evaluates a subset of
Sigma.

Supported:

- literals (int, float, bool, string, null);
- arithmetic (`+`, `-`, `*`, `/`, `%`) on integers and floats;
- bitwise (`&`, `|`, `^^`, `<<`, `>>`, `~`) on integers, and `^`
  (exponentiation);
- comparisons (`==`, `!=`, `<`, `>`, `<=`, `>=`);
- logical (`&&`, `||`, `!`) on booleans;
- `if` / `elif` / `else` chains (pure);
- `match` on union constants;
- pure function calls (no side effects, no I/O);
- recursive pure function calls (with a depth limit);
- `sym` operations (Section 21.4);
- `as` casts (numeric conversions).

Not supported:

- `set` (mutation);
- impure `op` calls (I/O, syscalls);
- `limit` loops, unless they can be proven to terminate with a known bound;
  the compiler rejects unbounded loops in CTE;
- `@asm` blocks;
- any function or op marked impure, or containing impure operations.

(`break` and `return` are handled as control flow within the interpreter,
not as separate unsupported constructs.)

Termination guarantee: the interpreter caps recursion depth (default 1024,
configurable with `-Z cte-depth=N`) and total operations to prevent
infinite compilation. The operation budget is charged per module, not per
evaluation: every comptime block, comptime call, and constant initializer
of one module draws on the same budget (default 10,000,000, configurable
with `-Z cte-ops=N`). A module's compile time is therefore bounded by a
number its author can see and set, however many comptime blocks it
contains. Exceeding either cap yields error S053, which names the module
and the evaluation that crossed the cap.

Evaluated results are not recomputed by importers. A `const` whose
initializer ran at compile time is written into the module interface
with its value as a literal (Section 18.12.1), so an importer reads the
value and never re-runs the evaluation, and the work is redone only when
the defining module itself is recompiled. The recursion cap is per
evaluation; the operation budget is per module.

## 21.4 Symbolic values (`sym`)

`sym` values are CTV nodes that represent formulas, not concrete numbers.
They are immutable DAGs of symbolic operators (`+`, `*`, `grad`, `wrt`,
integrals, symbolic function calls), built and transformed by the compiler
during semantic analysis, never at runtime. Like other CTVs, they live
entirely in compiler IR and are never emitted to `.data` or `.bss`. Unlike
scalar constants, a `sym` is a formula: it can be folded (`x + x` becomes
`2*x`) or differentiated (`grad f wrt x`), but it cannot be materialized
into memory until it is evaluated at a concrete point.

The CTE interpreter manipulates `sym` values algebraically:

| Operation | Symbolic effect |
|---|---|
| `+`, `-`, `*`, `/` | Builds an expression DAG (e.g. `x + 1`) |
| `grad[f wrt x]` | Computes the derivative symbolically using the chain rule |
| `@eval[f, x = v, ...]` | Materializes the formula into a runtime expression, or folds to a numeric CTV if the variables are bound |

The interpreter applies algebraic simplifications: `x + 0` to `x`, `x * 1`
to `x`, `x - x` to `0`, and constant folding over sub-expressions.

Example:

```sigma
expr f: sym = x^2 + 3*x + 1;   // f is a sym graph
expr g: sym = grad[f wrt x];   // g = 2*x + 3
const result: i64 = @eval[g, x = 2];   // CTE: 2*2 + 3 = 7
```

Usage patterns:

1. **Symbolic declarations.** Declare symbolic variables in symbolic
   contexts, such as inside `const v: sym` or `expr y: sym`.
2. **Transparent composition.** Compose formulas freely;
   `expr f: sym = x^2 + 3*y;` and `expr g: sym = grad[f wrt x];` produce
   new `sym` DAGs.
3. **Runtime evaluation.** `@eval[g, x = 2, y = 4]` lowers to SSA
   instructions computing the formula and returns an RTV `num` value.
4. **Compile-time evaluation.** If all free variables are bound to `const`,
   the formula folds directly to a CTV `int` or `float` constant.

Codegen strategy: evaluation lowers directly to optimized arithmetic in SSA
(straight-line scalar ops, inlined chain rule for gradients), rather than
emitting an AST interpreter. In the symbolic space, `sym` is an l-value
only during compile-time manipulation (e.g. `set sym[x] = 3`); in the
runtime space it decays strictly to an r-value produced by `@eval`.
The symbolic and calculus engine operates entirely at compile time,
generating fast, deterministic numeric code with zero runtime overhead.

## 21.5 Materialization: CTV to runtime

When a CTV is assigned to a runtime variable, such as a `mut` or a
global `expr`, it is materialized:

| CTV kind | Runtime representation |
|---|---|
| `CTV_Int` (<= target native width) | Immediate in `.data` or a generated `mov rax, imm` |
| `CTV_Int` (> native width) | Lowered to `int<N, signed>` with multi-limb representation in `.data` |
| `CTV_Float` | Emitted as a `.data` qword (IEEE 754) |
| `CTV_String` | Emitted as `.data` with a length prefix (dword len) followed by bytes |
| `CTV_Aggregate` | Emitted as consecutive field constants in `.data` |
| `CTV_Union` | Emitted as a tag byte plus payload |
| `CTV_Sym` | Cannot be materialized directly; must be evaluated (`@eval`) first, producing a numeric CTV |
| `CTV_Type` | Not materializable; an error if used in a runtime context |

Example:

```sigma
const C: i64 = 40 + 2;   // CTV, stays in .data
expr x = C;              // x gets a runtime copy from .data
expr y = 100;            // y is emitted as an immediate in the function prologue
```

## 21.6 Pure functions and CTE

Any pure function can be called at compile time if all its arguments are
CTVs. There is no special `@comptime` keyword for this: the compiler
automatically evaluates whenever possible.

```sigma
func square[x: i64] return[i64] { return x * x; }

const S: i64 = square[4];   // CTE: 16
```

A function is considered pure if:

- it contains no `set`, no `op` calls that mutate state, and no I/O;
- it calls only pure functions;
- it terminates (proven by the interpreter's caps).

If an impure function is called in a CTE context, the compiler fails with
S054 (impure function used at compile time).

### 21.6.1 Closures and CTE

Closures must not get a free purity pass merely because their bodies look
pure. Book rules:

- A closure is pure only if its body is pure and all captured bindings are
  immutable values or otherwise proven immutable.
- A closure that captures mutable/shared state is impure even when its own
  syntax contains no `set`.
- CTE may evaluate a zero-capture pure closure or a value-capturing pure
  closure only when all captured values are CTVs and the body satisfies
  existing CTE limits.
- Borrow captures and heap/shared environments are excluded from CTE because
  they introduce runtime lifetime/state into a compile-time computation.

## 21.7 Comptime blocks

Comptime blocks are an imperative construct for user-driven compile-time
execution. A `@comptime` block runs its body in the CTE interpreter, may
use mutable state, and produces CTVs for use in the surrounding context.

```sigma
@comptime {
    const W = (1 << 10) + 1;   // 1025
    // W is a CTV available to subsequent declarations
}
```

Comptime blocks extend the existing CTE model (pure function calls +
`const` folding) with imperative control flow at compile time. The body
runs in the CTE interpreter with mutable state permitted, and produces
CTVs that the surrounding code can use for type construction, dimension
expressions, and constant initializers.

The compiler's arbitrary-precision arithmetic handles exact arithmetic within comptime blocks and throughout CTE.

Compiler intrinsics for numeric proofs:

- `@fits[T][x]`: proves x fits type T at compile time
- `@widthOf[T]`: returns the bit width of type T
- `@minVal[T]`: returns the minimum value of type T
- `@maxVal[T]`: returns the maximum value of type T

Explicit, user-driven compile-time evaluation, via `@comptime` blocks and
functions, is a meta-programming facility covered in Chapter 22.

## 21.8 CTE and generics

Generic instantiation is a form of CTE: the type parameter `T` is a CTV of
kind `CTV_Type`. The compiler evaluates the generic body with `T`
substituted, then monomorphizes the result:

```sigma
func id[T][x: T] return[T] { return x; }
const z: i64 = id[i64][42];   // CTE: instantiates id[i64], folds to 42
```

Type-level CTE: dimension expressions are evaluated at compile time,
allowing `array[i32, 2 + 3]` to become `array[i32, 5]`.

## 21.9 CTE and modules

CTE runs after module resolution but before code generation. All imported
modules are available, and their symbols can be referenced in CTE contexts.
CTE cannot execute code from modules that have not been resolved.

## 21.10 Debugging CTE

| Tool | Purpose |
|---|---|
| `@compileLog` | Print messages during CTE (Chapter 22) |
| `sigc -S` | The sigIL after folding: a folded value appears as a constant (Section 27.1) |

Dumps of every compile-time value and a step-by-step CTE trace are planned
(Appendix D.2.1).

## 21.11 Errors and diagnostics

| Code | Scenario |
|---|---|
| P031 | Dimension or const expression failed to evaluate (undefined identifier, division by zero) |
| S052 | Non-constant value in a CTE context (e.g. a `const` init depends on a runtime variable) |
| S053 | CTE recursion or operation limit exceeded |
| S054 | Impure function called in a CTE context |
| W020 | Float narrowing overflow during CTE |

## 21.12 Summary of CTE flow

```
Source code (const, array size, @eval)
        │
        ▼
Semantic analysis: is this context CTE-required?
        │
        ▼
Interpreter attempts evaluation (pure subset only)
        │
        ▼
Success? → CTV stored in AST
        │
        │   Failure? → Error (P031/S052) or fallback to runtime (if evaluable later)
        ▼
Codegen: CTV materialized or folded into instructions
```

# Chapter 22: Meta-Programming

Meta-programming lets a program generate code, run Sigma code at compile
time, and inspect the program's structure. This
is distinct from the automatic constant folding of Chapter 21:
meta-programming is explicit, user-driven, and Turing-complete within the
compiler. It happens during semantic analysis: the compiler runs the
meta-program, collects its output (AST nodes, types, or values), and
integrates them into the surrounding program, with no runtime overhead.

## 22.1 `@comptime` blocks

Compile-time Sigma is spelled with `@`: the keyword is `@comptime`, as in
`@comptime { ... }`, `@comptime func` and `@comptime on[...]`. Its
built-ins follow suit (`@ast`, `@insert`, `@fields`, `@make_store`, ...),
so code that runs or is built at compile time is visible at a glance.
The bare word `comptime` is an ordinary name: written where the keyword
would stand, it is P038, with the fix.

A `@comptime` block is a compile-time execution context. Any Sigma code
inside it is executed by the compiler, and its result becomes part of the
program:

```sigma
const N: i64 = @comptime {
    expr x = 1 + 2 * 3;   // 7
    return x;              // result is CTV 7
};
```

Rules:

- `@comptime` blocks may contain pure, terminating statements, bindings
  and expressions. A `func` declared inside a block is not implemented in
  `sigc` 0.1: the declaration is S006 ("This statement is not supported
  yet", Appendix D.5.5).
- They cannot perform I/O (except `@embedFile`, Section 22.3) or mutate
  runtime state.
- The block's last expression (or explicit `return`) becomes the CTV that
  replaces the block in the AST.
- If the block returns a type, it can be used as a type expression
  (`@comptime { ... }`).
- If the block returns an AST node via `@ast` (Section 22.4), it is spliced
  into the program.

Example, compile-time factorial:

```sigma
const FACT_10: i64 = @comptime {
    mut acc: i64 = 1;
    over[i = 2 until 11] { set acc = acc * i; };
    return acc;   // 3628800
};
```

## 22.2 `@comptime` functions

Functions can be marked `@comptime` to force their evaluation at compile
time whenever they are called, regardless of whether the arguments are
CTV:

```sigma
@comptime func square[x: i64] return[i64] {
    return x * x;
}

const F: i64 = square[10];   // evaluated at compile time

func main[] {
    expr x = square[5];      // also compile-time; x is a runtime binding
}
```

Recursion inside a `@comptime` function is not implemented in `sigc` 0.1:
a recursive call reports S060, because the recursive argument is not a
compile-time value. Write the loop in a `@comptime` block instead
(Section 22.1), where `over` is folded by the compiler (Appendix D.5.5).

The difference from ordinary functions: ordinary functions are folded only
when all arguments are CTVs, while `@comptime` functions are always
evaluated at compile time and folded away. If a `@comptime` function cannot
be evaluated at compile time, such as when it depends on a runtime
variable, the compiler reports S060.

## 22.3 `@embedFile` — resource embedding

`@embedFile[path]` reads a file at compile time and returns its contents as
a `str` CTV:

```sigma
const DATA: str = @embedFile["config.json"];

func main[] {
    io::print[DATA];   // prints the file contents
}
```

Rules:

- The file path is relative to the project root, the `SIGMA.toml`
  directory. That is the project of the file using `@embedFile`: a module
  of another project embeds its own project's files. When the file is not
  there, the root module's project is tried.
- The path stays inside the project: an absolute path or a `..` segment
  is error S006. Building a package never copies files from elsewhere on
  the machine into the program.
- If the file is not found, error D039.
- The file content is embedded in the binary as `.rodata`.

## 22.4 Code splicing with `@ast`

The `@ast` built-in constructs an AST node at compile time. It takes a
block of Sigma code, `@ast { ... }` (the same block form as `@asm { ... }`),
and returns it as an AST node that can be spliced into the program:

```sigma
@comptime func make_add[x: i64, y: i64] return[expr] {
    return @ast { x + y };   // returns an AST node for the expression
}

func main[] {
    expr result = make_add[10, 20];   // splices `10 + 20` into the program
}
```

Splicing rules:

- The `@ast` block is parsed as ordinary Sigma code and type-checked
  during CTE. Inside it, `(expr)` splices a compile-time value into the
  tree (Section 22.8).
- The resulting AST node replaces the `@comptime` block or function call in
  the final AST.
- Splicing can generate entire functions, statements, or expressions.
- The comptime block's return value is automatically spliced when it is an
  AST node, enabling code generation:

```sigma
@comptime {
    // Generate a function at compile time
    expr func_ast = @ast {
        func add[a: i64, b: i64] return[i64] { return a + b; }
    };
    return func_ast;   // splices the function definition
};
// now `add` is defined
```

Safety: spliced AST nodes must be well-typed in their context; otherwise
semantic analysis fails.

## 22.5 Compile-time reflection

The compiler provides introspection of types and fields at compile time:

| Built-in | Description | Returns |
|---|---|---|
| `@typeInfo[T]` | A CTV struct describing type `T` | `{ name: str, kind: str, family: str, size: i64, align: i64 }` |
| `@fieldNames[store]` | Field names of a store | `array[str, N]` |
| `@fields[store]` | Field info structs | `array[FieldInfo, N]` |
| `@hasOp[T, "name"]` | Whether store `T` declares op `name` | `bool` CTV |
| `@tagName[v]` | The variant name of an enum, errset or union value (a type variant gives its type's name) | `str` |
| `@typeName[v]` | The name of `v`'s type; in a generic body, the bound type (`ProcError`, not `E`) | `str` |
| `@line[]` | Current source line number | `i64` CTV |
| `@file[]` | Current source file path | `str` CTV |
| `@ctx[]` | The toolchain context: what the compiler knows where it is asked | fields below, each a CTV |

Example:

```sigma
store point { x: i64; y: i64; }

const FIELD_NAMES: array[str, 2] = @fieldNames[point];   // ["x", "y"]

@comptime func size_of_point[] return[expr] {
    expr info = @typeInfo[point];
    @compileLog[info.size];   // logs 16 when the compiler evaluates this
    return @ast { };
}
```

Use cases: serialization generators, ORM mappers, and protocol-buffer-style
code generation. For generating code over all variants of a union or all
fields of a store, `@fields` and `@typeInfo` are used; the compiler does
not provide a direct foreach over types, but combinators can be written:

`@hasOp` lets a generic function use an op that only some of its type
arguments have. In an instance, the branch of `if[@hasOp[T, "name"]]` that
does not apply is dropped before it is checked, and the branch that does
may call `T`'s ops whatever `T`'s bound is:

```sigma
func hint[T][v: T] return[str] {
    if[@hasOp[T, "fix"]] {
        return v.fix[];          // checked only for a T that has fix
    };
    return "";
}
```

The condition may combine `@hasOp` tests with `!`, `&&` and `||` (and
other compile-time values). In each instance it folds to a constant: the
`if` becomes the branch it takes (an `else`, an `elif`, or nothing), and
that branch may use the ops of every parameter the condition names. A
condition that also reads a run-time value folds as far as its `@hasOp`
tests decide it: `@hasOp[T, "fix"] && n > 0` is false for a `T` without
`fix` (the branch is dropped unchecked), and `@hasOp[T, "fix"] || n > 0`
is true for one with it. When the run-time value still decides, the `if`
stays, and both branches may use the ops of every `@hasOp` test that is
true in this instance (those ops exist).

```sigma
func describe[T][v: T] return[str] {
    if[!@hasOp[T, "fix"]] {
        return "no fix";
    } else {
        return v.fix[];          // the else is the branch taken here
    };
}
```

```sigma
@comptime func generate_serializer[T: type] return[expr] {
    expr fields = @fieldNames[T];
    expr body = @ast { ... };
    return @ast { func serialize[obj: T] return[own str!AllocError] { ... } };
};
```

This pattern enables zero-cost abstraction over data structures.

`@ctx[]` asks the compiler about the build and the place being checked. Each
field is a compile-time value; nothing is kept for run time.

| Field | Value |
|---|---|
| `target` | `str`: `"amd64"`, `"arm64"`, `"rv64"` or `"arm32"` |
| `ptr_bytes` | `i64`: the size of a pointer on the target |
| `is_32bit` | `bool`: pointers are 4 bytes |
| `opt` | `str`: the optimization level (`"0"`, `"1"`, `"2"`, `"s"`), `""` for the default |
| `debug` `freestanding` `no_runtime` | `bool`: `-g`, `--freestanding`, `--runtime none` |
| `where` | `str`: the construct being checked (`"the function 'main'"`), or `""` |
| `injected` | `bool`: this expression was injected by a generator, comptime block or `derive` (22.8) |
| `injected_by` | `str`: who injected it and where (`"generator 'g' at a.sig:3:5 ..."`), or `""` |
| `symbol` | `str`: the symbol code generation will give the function being checked |
| `gprs` `fprs` | `i64`: the backend's general-purpose and floating-point registers on the target |
| `csel` | `bool`: the backend has a conditional select on the target |
| `c_int_bytes` `c_long_bytes` `c_ptr_bytes` | `i64`: `sizeof` of `int`, `long` and a pointer in C on the target (sigcc) |
| `c_char_signed` | `bool`: plain `char` is signed in C on the target (sigcc) |
| `link_image_bytes` | `i64`: the bytes the program's loaded image spanned at its last link (sigld), 0 before the first |

`symbol`, the backend fields and the C fields are answered by the parts of
the toolchain that own them — code generation, the backend (`sigil`), the C
compiler (`sigcc`) — at the moment they are asked, before those parts have
run. A tool that cannot answer makes the field D051.

The linker (`sigld`) answers from the previous link of the program's output:
the incremental link state kept beside it. Questions about the link come
before the link, so the answer is a prediction. The build relies on it
safely:

- A module that reads a `link_*` field is never taken from the module cache.
- The driver itself asks for `link_image_bytes` once per build. On arm64,
  when the last image spanned at most 512 KiB, it compiles every module to
  address data with one `adr` (±1 MiB) instead of `adrp` + `add`.
- The link checks every relocation. If the prediction no longer holds, the
  build compiles again without link context. `SIGMA_LINK_CTX=0` turns link
  context off.

```sigma
const BITS: i64 = @comptime {
    mut b: i64 = 64;
    if[@ctx[].ptr_bytes == 4] { set b = 32; };
    return b;
};
```

Any other field is C029. A diagnostic at an injected expression carries the
same provenance as `injected_by`, as its note (23.12).

### 22.5.1 User-defined types at comptime

Because `typeof` makes types compile-time values (Section 1.2.1) and type
constructors are compile-time functions (Chapter 2), comptime code can
construct new types, not just inspect existing ones. A `type`-typed const
bound inside a `@comptime` block becomes a usable type in the surrounding
program:

```sigma
@comptime {
    const W = compute_width[];
    const MyInt = int[signed=0, width=W];   // a constructed integer type
}
```

This is Jai-style metaprogramming: the compiler builds part of the program
before code generation. The general form is a tuple of field
descriptions fed to a built-in type constructor:

```sigma
@comptime {
    const Fields = (
        ("x", i32),
        ("y", i32),
        ("z", f32),
    );
    type Vec3 = @make_store[Fields];
}
// Vec3 is now equivalent to:
// store Vec3 { x: i32; y: i32; z: f32; }
```

`@make_store[Fields]` produces the same kind of type node an ordinary store
declaration produces. There is no runtime reflection and no textual macro
expansion; the metaprogram constructs actual language entities through the
compiler's type graph.

Typical uses:

| Pattern | Example |
|---|---|
| Generated protocol structs | `type Packet = generate_packet_layout[spec];` |
| Dimension-safe math | `type Mat = matrix_type[f64, rows, cols];` |
| FFI bindings | `type CStruct = import_layout[header_info];` |
| Compile-time serialization | `const Serializer = derive_serializer[MyStruct];` |

#### Rules for type construction

Comptime code constructs types under these rules:

- `typeof` gives compile-time type information.
- Comptime code can manipulate type values (compare, decompose via the
  reflection built-ins of Section 22.5).
- New types come only from the built-in constructors (`int`, `array`,
  `store`, `func`, `ptr`, and so on) or from user-defined constructors,
  which are themselves pure comptime functions over those built-ins.
- Every generated type passes the same semantic checks as a handwritten
  one: name collisions, layout rules, recursion limits, and visibility are
  enforced identically.

## 22.6 Entities, not text

Comptime generation produces language entities, never text. There is no
preprocessor, no `#define`, and no string-to-code path anywhere in the
compiler:

```
text macros (rejected):

    source code -> text expansion -> parse again -> hope

Sigma (specified):

    Sigma AST -> comptime transformation -> new Sigma entities -> normal compilation
```

The compiler already understands the structure of the program, so
generated code is not a string that needs to be reparsed. Comptime may
create:

| Entity | Created by |
|---|---|
| functions | returning a function node from comptime |
| stores / enums | type constructors such as `@make_store` (Section 22.5.1) |
| types | constructing over the built-in constructors |
| constants, variables | ordinary `const`/`expr` bindings at comptime |
| operations | store operation nodes |

Forbidden — there is no mechanism that could make this work:

```sigma
@comptime {
    emit["func foo[] {}"];   // no such builtin; text has no semantic meaning
}
```

Macro hygiene problems therefore do not arise: nothing is expanded
into a token stream, because nothing exists as a token stream after
parsing. Every generated entity goes through the same semantic pass as
handwritten code (Section 22.9).

## 22.7 Syntax-tree access and manipulation

Because generated code is structured, comptime can read and transform the
program's own syntax trees. The `@syntax` built-in captures the AST of any
named item in scope as a compile-time node value:

```sigma
func process[x: i64] return[i64] { return x * 2; }

@comptime {
    expr fn = @syntax[process];     // node handle for `process`
    inspect[fn.kind];          // "function"
}
```

The compiler sees structure, not characters:

```
FunctionNode
 ├── name:        "process"
 ├── parameters:  [(x, i64)]
 ├── return_type: i64
 └── body:        BlockNode(...)
```

Node values are ordinary CTV stores, so inspection and transformation use
the normal field and call syntax:

| Node kind | Fields |
|---|---|
| `FunctionNode` | `name`, `parameters`, `return_type`, `body`, `attributes` |
| `StoreNode` | `name`, `constraint`, `members` |
| `BlockNode` | `statements` |
| `ExprNode` | `expr_kind`, `children` |

Transformations are method-style operations on the node, and they take
structured arguments — an attribute is `#[pure]`, not the string
`"#[pure]"`:

```sigma
@comptime func instrumented[target: expr] return[expr] {
    expr fn = @syntax[target];
    fn.add_attribute[#[pure]];
    return fn;              // spliced back into the program
}
```

A transformed node returned from comptime splices exactly like an `@ast`
node (Section 22.4): it must still type-check where it lands, or semantic
analysis fails with the usual diagnostics.

## 22.8 Generating declarations

The generation patterns compose into whole declarations.

Generated functions. A generator over a store's fields produces real
functions indistinguishable from handwritten ones. Inside an `@ast`
block, `(expr)` splices a compile-time value into the tree:

```sigma
@comptime func generate_getter[T: type][field: str] return[expr] {
    return @ast {
        func get_(field)[self: T] return[str] { return self.(field); }
    };
}

@comptime {
    generate_getter[User]["name"];   // get_name now exists, fully typed
}
```

Generated stores. Field tuples feed the type constructor of Section
22.5.1:

```sigma
@comptime {
    const Fields = (
        ("x", f32),
        ("y", f32),
        ("z", f32),
    );
    type Vector3 = @make_store[Fields];
}
// equivalent to: store Vector3 { x: f32; y: f32; z: f32; }
```

Generated enums. Variant-name tuples produce enum stores with automatic
discriminant assignment, layout calculation, and exhaustive matching
(Chapters 12 and 14):

```sigma
@comptime {
    const Variants = ("Load", "Store", "Jump");
    type Opcode = @make_enum[Variants];
}
```

Derive-style sugar. Because a derive is just a generator call, it needs
no compiler magic. Placing `derive[G]` on a declaration invokes the
comptime generator `G` with the declared type once analysis of the
declaration completes, and splices whatever entities the generator
returns into the enclosing module:

```sigma
derive[Serialize]
store User {
    name: str;
    age: i64;
}
```

is shorthand for calling `Serialize[User]` at comptime after the store is
analyzed — typically producing `serialize[self: User]` and companions.
`G` is named as at any call: a generator of this module, one imported
with `use[G from m]`, or `m::G`.
Name collisions between generated and handwritten entities are the
ordinary duplicate-definition errors.

## 22.9 Validation, purity, and parallelism

**Generated does not mean trusted.** Generated entities enter the normal
pipeline and cannot bypass anything: type checking, visibility rules,
contracts, purity rules, escape analysis, and ABI checks all run exactly
as for handwritten code. A generator that produces

```sigma
func bad[] return[i64] {
    return "hello";
}
```

is rejected with the same diagnostic a human would have earned.

**Purity.** Generation runs under the standard comptime rules of Chapter
21: pure, deterministic, terminating, no I/O beyond `@embedFile`
(Section 22.3). There is no stateful generation mode to opt into — a
generator that wrote files would make builds non-reproducible. Because
generators are pure, they run **in parallel**, their results are **cached** by input, and
their output is **reproducible** across machines.

**Parallelism.** Because transformations are structured and deterministic,
independent generators compose through the compiler's parallel frontend
(Section 28.3):

```
Generator A  \
Generator B  ---> compiler graph ---> validated program
Generator C  /
```

**Relationship with sigIL.** Generation happens above sigIL. sigIL never
sees generated versus handwritten code — only the final validated
program:

```
Sigma source
      |
      v
AST
      |
      v
comptime transformations
      |
      v
typed Sigma program
      |
      v
sigIL  (Chapter 29)
      |
      v
machine code
```

## 22.10 `@compileLog` — compile-time print

`@compileLog[msg]` prints a message to the compiler's stderr during
compilation, useful for debugging meta-programs. It is evaluated with the
`@comptime` function around it: in a plain `@comptime { }` block the
built-in is not available, and the compiler reports S062.

```sigma
@comptime func log_point[] return[expr] {
    @compileLog["Generating function for point..."];
    return @ast { };
}
```

Inside a `@comptime` function (a generator, a listener's generator) the
arguments are values that exist only when the function runs, so
`@compileLog` prints each time it runs, with those values: a `str` as its
text, a type by name, a number in decimal.

```sigma
@comptime func audit[T] return[expr] {
    expr fs = @fields[T];
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        @compileLog[fs[i].name, fs[i].type.family];   // x num, label word, ...
    };
    return @ast { };
}
@comptime on[store] audit;
```

## 22.11 Splicing versus inlining

- Splicing (`@ast` return) embeds generated AST nodes directly into the
  program.
- Inlining (automatic for small functions) is a compiler optimization, not
  meta-programming.

Splicing happens during semantic analysis, before code generation, so
spliced code is checked like any other; inlining happens later, on sigIL.

## 22.12 Limitations

- No mutable state across `@comptime` blocks: a block may mutate its own
  locals, but each block is isolated, so nothing it mutates survives it.
- No recursion with side effects: recursive `@comptime` functions must be
  pure (no `set`).
- No reflection on runtime values: `@typeInfo` works only on types known at
  compile time.
- No `@comptime` in `@asm` or `@sigil` blocks; those are low-level and do
  not support meta-programming.

## 22.13 Best practices

| Practice | Reasoning |
|---|---|
| Use `@comptime` for constants and code generation | Avoids runtime overhead |
| Keep `@comptime` functions small and pure | Ensures fast compilation |
| Use `@embedFile` for static data | More efficient than runtime file I/O |
| Use `@compileLog` liberally during development | Debugging meta-programs is hard |
| Prefer generics (Chapter 16) for type-polymorphic code | Generics are more predictable than manual AST splicing |

## 22.14 Error codes

| Code | Scenario |
|---|---|
| S060 | `@comptime` function depends on a runtime value |
| S061 | Infinite recursion in `@comptime` evaluation (limit exceeded) |
| S062 | `@ast` block is malformed, or a generator returns something that is not code |
| S109 | A generator's code is the wrong category for where it is spliced (Section 22.15) |
| S106 | A `@placeholder` function that no listener defined (Section 22.16) |
| S110 | `@comptime on[...]` names an event that is not `store`, `func`, `done` or `checked` (Section 22.16) |
| P037 | A syntax extension's pattern does not match, or its word is already a keyword (Section 22.17) |
| P038 | `comptime` written without its `@` (Section 22.1) |
| S111 | `make_store` / `make_enum` written without their `@` (Section 22.5.1) |
| D039 | `@embedFile` file not found |
| D051 | Unknown toolchain-context query, or a tool that cannot answer one |

## 22.15 Generators run

A generator is a `@comptime func` returning `expr` (or `code`). It is not a
template: the compiler checks its body like any other function and runs it
in the compile-time interpreter. A generator may bind locals, branch, loop
and call other comptime code, and the code it returns is spliced where it
was called. Only what it returns enters the program.

### 22.15.1 Code values

`code` is the type of `@ast { ... }` and of a generator's result. It exists
only at compile time. An `@ast` block is parsed once, where it is written;
running it makes a fresh copy of that tree in which every name bound in the
running generator stands for its value:

| The name's value | In the copy |
|---|---|
| `code` (a code parameter, an `@ast` result) | that code |
| a `str` in a name hole, `get_(f)` / `x.(f)` | the name, spelled out |
| a `str` elsewhere | a string literal |
| an integer, float or bool | a literal |
| a type parameter | the type |

Code values join with `++`: `a ++ b` is `a`'s declarations or statements
followed by `b`'s, and `@ast { }` is empty code. A loop can build a
declaration per field:

```sigma
@comptime func getters[T] return[expr] {
    expr names = @fieldNames[T];
    mut out = @ast { };
    mut i: i64 = 0;
    limit[i < names.len][i += 1] {
        expr f = names[i];
        set out = out ++ @ast {
            func get_(f)[self: T] return[str] { return self.(f); }
        };
    };
    return out;
}

@comptime {
    getters[user];   // get_name, get_email, ... one per field
};
```

### 22.15.2 Parameters

A generator's parameters say what its arguments are:

- `T: type`, or an untyped parameter whose argument names a type, is a
  type parameter. The generator runs as an instance for that type, so
  `@fieldNames[T]` and `@typeInfo[T]` see it. `G[T][args]` generics work
  the same way.
- A parameter typed `expr` or `code`, or untyped with an argument that is
  not a type, receives the argument's code. Splicing it inserts that
  expression, evaluated where the result lands.
- Any other typed parameter receives the argument's value when the
  argument is a literal. Otherwise it receives the argument's code: it may
  still be spliced, and using it as a value at compile time is S060.

```sigma
@comptime func power[x: i64, n: i64] return[expr] {
    mut acc = @ast { 1 };
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        set acc = @ast { acc * x };
    };
    return acc;
}

func cube[k: i64] return[i64] {
    return power[k, 3];   // k * k * k * 1: n is 3, x is the code `k`
}
```

### 22.15.3 Categories

Code is an expression, a list of statements, or a list of declarations. A
call in expression position needs an expression; a call as a statement of
a top-level `@comptime` block, or a `derive`, needs declarations. Anything
else is S109.

`@syntax[x]` inside a generator is code that *refers to* the declaration
`x` names, rather than a copy of it. Its `kind` and `name` read the
declaration, and `add_attribute[#[a]]` changes it in place. A generator
that returns it splices nothing new, because the declaration is already
where it belongs:

```sigma
@comptime func make_pure[target: expr] return[expr] {
    expr fn = @syntax[target];
    if[fn.kind == "function"] {
        fn.add_attribute[#[pure]];
    };
    return fn;
}
```

A generator that returns something other than code is S062.

### 22.15.4 Statements, `@insert`, and hygiene

A generator called as a statement inside a function body splices
statements in its place, or an expression statement when its code is an
expression. `@insert[g[...]]` is the same call, written so that a reader
sees code being inserted, and it works in both positions:

```sigma
@comptime func swap_[a: expr, b: expr] return[expr] {
    return @ast {
        expr tmp = a;
        set a = b;
        set b = tmp;
    };
}

func main[] {
    mut x: i64 = 1;
    mut tmp: i64 = 7;
    swap_[x, tmp];             // statements in place of the call
    @insert[swap_[x, tmp]];    // the same, explicitly
}
```

Spliced code is hygienic. The bindings that an `@ast` block declares
itself, rather than receiving through a parameter, get fresh names in
every instance. So the second `swap_` doesn't redeclare `tmp`, and the
caller's own `tmp` is not captured by the generator's. Names that the code
uses without declaring them resolve where it lands, and code that came
from an argument keeps the caller's names. Declarations returned among
statements are S109.

The same rule means that two `@ast` blocks of one generator share no
locals: a name one declares is fresh there, so the other does not see it
(C020). Put both uses in one block, or pass the name through a hole.

Inside a generator body, a generator called for its value (not as a
statement, and not through `@insert`) does not splice anything yet. It
runs when the outer generator does, on the outer generator's values, and
gives its code, so generators can share helpers that build code. Type
values, such as a field's `type` held in a local, bind the helper's type
parameters, and a helper may call itself:

```sigma
@comptime func word[t: type] return[expr] {
    expr n = t.name;
    return @ast { io::print[n, " "]; };
}

@comptime func words[T] return[expr] {
    expr fs    = @fields[T];
    mut out    = @ast { };
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        expr ft  = fs[i].type;
        expr one = word[ft];      // runs here, gives code
        set out  = out ++ one;
    };
    return @ast { func show_words[] { out; } };
}
```

`@typeName[t]` of such a type value is its name.

### 22.15.5 Reflection as code

Inside a generator, reflection returns code values rather than strings, so
the results splice directly:

| Built-in | Gives |
|---|---|
| `@fields[T]` | `array[code, N]`: one value per field of store `T` |
| `@syntax[x]` | code referring to declaration `x` |
| `@decls[]` | `array[code, N]`: the module's functions and stores (Section 22.16) |

Code that refers to a declaration, from `@syntax` or `@decls[]`, stands
for the declaration's *name* in an `@ast` hole. `f[]` calls the function
`f` refers to.

| Field of a code value | Value |
|---|---|
| `kind` | `str`: `"function"`, `"store"`, `"field"`, `"const"`, `"type"`, `"expression"`, `"statements"` |
| `name` | `str`: the declaration's or field's name |
| `type` | a type value (Section 22.15.6): a field's type. It splices where a type goes, and `t == num`, `t.family`, `t.size` read it |
| `offset`, `size` | `i64`: a field's layout |

```sigma
@comptime func getters[T] return[expr] {
    expr fs = @fields[T];
    mut out = @ast { };
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        expr f  = fs[i].name;
        expr ft = fs[i].type;
        set out = out ++ @ast {
            func get_(f)[self: T] return[ft] { return self.(f); }
        };
    };
    return out;
}
```

Because a generator runs as an instance for its type arguments, the
meta-type tests of Chapter 1 fold inside it like anywhere else:
`if[T == i64]`, `match typeof[T] { ... }` and `@hasOp[T, "name"]` choose
what code is made.

### 22.15.6 Types as values, and building types

Inside a generator, an expression that names a type is a value of type
`type`. It may be bound, compared, read and spliced:

| On a type value `t` | Gives |
|---|---|
| `t == u`, `t != u` | `bool`. `u` may be a meta-type: `t == num` asks whether `t` is in the family |
| `t.name`, `t.kind`, `t.family` | `str` |
| `t.size`, `t.align`, `t.bits` | `i64` |
| `t.signed` | `bool` |
| `t.elem` | `type`: of an array, slice or pointer, `T` of `?T`, or a generic store's first argument |
| `t.len` | `i64`: an array's length |
| `t` in an `@ast` hole | the type, where a type goes |

A type constructor is resolved when the generator runs, with the
generator's values in place of its names. So a type can be computed in a
loop:

```sigma
@comptime func widths[] return[expr] {
    mut members = @ast { };
    mut w: i64 = 8;
    limit[w <= 32][w = w * 2] {
        expr t = int[signed=0, width=w];          // u8, u16, u32
        set members = members ++ @field["f" ++ t.name, t];
    };
    return @make_store["wide", members];           // store wide { fu8: u8; fu16: u16; fu32: u32; }
}
```

`@field[name, T]` is code for one store field. Fields join with `++`.
Inside a generator, `@make_store[name, fields]` and `@make_enum[name,
names]` are declarations as code, which the generator returns or joins
with other code. The names may be strings, built with `str ++ str`, or
names' code. A generated store goes through the same checks as a
handwritten one: two fields of one name are D024, wherever they came
from.

```sigma
// a struct of arrays: one array[field type, 4] per field of T
@comptime func soa[T] return[expr] {
    expr fs = @fields[T];
    mut members = @ast { };
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        expr ft = fs[i].type;
        set members = members ++ @field[fs[i].name, array[ft, 4]];
    };
    return @make_store["particles", members];
}
```

### 22.15.7 Lists

An array's length is part of its type, so a generator cannot grow one.
`@list[T]` is an empty *list*, a compile-time array whose length is known
only when the generator runs:

- `xs ++ ys` and `xs ++ [x]` give a longer list, so `set xs = xs ++ [x]`
  works in a loop;
- `xs[i]` and `xs.len` read it, and so do `make_enum` and holes;
- a list exists only while the generator runs: it may be read into the
  code it returns, but never reaches run time itself.

```sigma
@comptime func int_fields[T] return[expr] {
    expr fs = @fields[T];
    mut names = @list[str];
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        if[fs[i].type.name == "i64"] {
            set names = names ++ [fs[i].name];
        };
    };
    return @make_enum["intfield", names];   // one variant per i64 field
}
```

## 22.16 Compiler events

A *listener* runs a generator when compilation reaches an event, and
splices what the generator returns. Jai's metaprogram gets a stream of
compiler messages. A Sigma listener names the event it wants:

```sigma
@comptime on[store] G;    // G[S] for each store S the module declares
@comptime on[func]  G;    // G[f] for each function the module declares
@comptime on[done]  G;    // G[] once every declaration of the module is known
@comptime on[checked] G;  // G[] once every function body is checked
```

- `on[store]` and `on[func]` fire as each declaration is collected. The
  generator receives the declaration as its argument: as a type when the
  parameter is a type parameter, or as code that `@syntax` turns into the
  declaration when the parameter is `code`. What it returns is spliced
  after the declaration, like a `derive` that applies to all of them.
- `on[done]` fires once every declaration of the module is collected,
  laid out and resolved, before any function body is checked. Its
  generator usually reads `@decls[]`. The declarations it returns are
  collected, laid out and resolved in turn, and checked with every other
  body. That is why code written before them may already use them.
- A listener sees its own module's events. An `export @comptime on[...]
  G;` also sees the events of every module that `use`s its module:
  importing opts in, and a listener without `export` stays private. Its
  generator is resolved in its own module, while the declarations it
  receives, what `@decls[]` lists, and where its output lands are the
  importer's.
- Events fire for handwritten declarations, never for code a generator
  injected or for the compiler's own declarations, so listeners cannot
  trigger each other without end.
- `on[checked]` fires after every function body of the module is
  checked, the last point at which code can still be added. What it
  returns takes all five passes. A function written before it exists must
  be declared with `@placeholder func name[params] return[T];`, a
  declaration without a body. Calls to it are checked against that
  signature as usual, and a function of that name made by an
  `on[checked]` (or `on[done]`) listener fills in its body. A placeholder
  that nothing fills is S106.
- An event word other than `store`, `func`, `done` and `checked` is S110.

```sigma
@placeholder func run_all[] return[i64];

@comptime func runner[] return[expr] {
    expr ds = @decls[];
    mut calls = @ast { };
    mut i: i64 = 0;
    limit[i < ds.len][i += 1] {
        expr nm = ds[i].name;
        if[nm.len > 2 && nm[0] == "t_"[0] && nm[1] == "t_"[1]] {
            expr f = ds[i];
            set calls = calls ++ @ast { set total += f[]; };
        };
    };
    return @ast {
        func run_all[] return[i64] {
            mut total: i64 = 0;
            calls;
            return total;
        }
    };
}

@comptime on[checked] runner;

func main[] {
    io::print[run_all[]];   // calls every t_ function
}
```

```sigma
@comptime func registry[] return[expr] {
    expr ds = @decls[];
    mut body = @ast { };
    mut i: i64 = 0;
    limit[i < ds.len][i += 1] {
        if[ds[i].kind == "function"] {
            expr nm = ds[i].name;
            set body = body ++ @ast { io::print[nm, " "]; };
        };
    };
    return @ast {
        func list_all[] { body; }
    };
}

@comptime on[done] registry;

func main[] {
    list_all[];   // prints every function's name; list_all is generated
}
```

A statement that is only the name of statement code, like `body;` above,
splices those statements.

`@ctx[]` (Section 22.5) is the synchronous form of the same idea: it asks
a later part of the toolchain now and gets its answer, or its prediction,
immediately. A listener instead waits until the compiler reaches the
event.

## 22.17 Syntax extensions

A module can add a form to the language: a new statement, expression or
declaration, introduced by a word of its own. The `syntax` declaration
gives the form's shape, and a generator gives its meaning:

```sigma
syntax stmt unless "[" cond: expr "]" body: block => unless_impl;

@comptime func unless_impl[cond: expr, body: code] return[expr] {
    return @ast {
        if[!(cond)] {
            body;
        };
    };
}

func main[] {
    expr x = 42;
    unless[x > 100] {
        io::print["small"];
    };
}
```

The declaration reads `syntax CATEGORY word pattern => generator;`:

- The category is `expr`, `stmt` or `item`, which says where the form may
  stand: as an expression, as a statement in a body, or as a module-level
  declaration.
- The word introduces the form and must not already be a keyword (P037).
  An imported module's forms are read only for their words. A mistake in
  one is reported by that module, at its own text, never at the
  importer's. The form is active from its declaration to the end of the module. An
  `export syntax` form is also active in every module that imports its
  module, from that `use` on, where it expands through the import
  (`m::G`). A module that does neither uses the word as an ordinary name.
- The pattern is a sequence of literal tokens, written as strings, and
  captures written `name: kind`. A kind is `expr`, `block`, `ident`,
  `type` or `stmt`. `name: kind,*` captures any number of them, separated
  by commas.

The compiler's own parser reads every capture. A capture is an ordinary
expression, block, name or type, never a run of tokens, so a form gets the
language's grammar, precedence and diagnostics for free. A literal token
that is not there is P037, at that token, naming the form.

A use of the form becomes a call of its generator, with the captures as
arguments: each one is code, and a repetition is an `array[code, n]`. The
call is then expanded where it stands, like any generator call (Section
22.15). A statement form splices statements, an expression form an
expression, and an item form declarations into the module. All of the
generator's power is available: it may loop over a repetition, branch,
and build declarations. What it produces is hygienic, carries the form
as its provenance, and is checked like handwritten code.

```sigma
// a counted loop; its counter cannot capture the caller's names
syntax stmt repeat count: expr body: block => repeat_impl;

@comptime func repeat_impl[count: expr, body: code] return[expr] {
    return @ast {
        mut i: i64 = 0;
        limit[i < count][i += 1] {
            body;
        };
    };
}

// a declaration form: one bit constant per name, and <name>_all
syntax item flags name: ident "{" fs: ident,* "}" => flags_impl;

@comptime func flags_impl[name: code, fs: code] return[expr] {
    mut out = @ast { };
    mut v: i64 = 1;
    mut k: i64 = 0;
    limit[k < fs.len][k += 1] {
        expr f = fs[k];
        set out = out ++ @ast {
            const (f): i64 = v;
        };
        set v = v * 2;
    };
    expr all = v - 1;
    return out ++ @ast {
        func (name)_all[] return[i64] { return all; }
    };
}

flags perm { read, write, exec }   // read = 1, write = 2, exec = 4, perm_all[] = 7
```

A name captured as `ident` fills a name hole, as in `const (f)` and
`(name)_all`, the way a string does. A bare `(hole)` is a name only where
a name goes: after `const`, `func`, `store`, `type` or `.`. Elsewhere,
`(x)` keeps its ordinary meaning as parentheses.

There is no other way to change the grammar: a form is keyword-led, the
pattern is matched by the real parser, and the expansion is a generator.
So an extension can't make existing code mean something else, and it
reaches only the modules that ask for it with `use`.

```sigma
// forms.sig
export syntax stmt repeat count: expr body: block => repeat_impl;
export @comptime func repeat_impl[count: expr, body: code] return[expr] { ... }

// main.sig
use[forms];
func main[] {
    repeat 4 { ... };   // forms::repeat_impl expands it
}
```

### 22.17.1 Procedural forms

A pattern cannot express every grammar. A form declared without one is
*procedural*. Its generator is a parse function that receives the form as
a `parser` cursor and reads it by calling the compiler's own parser:

```sigma
syntax item machine => parse_machine;

@comptime func parse_machine[p: parser] return[expr] {
    expr name = p.ident[];
    p.expect["{"];
    mut consts = @ast { };
    mut steps  = @ast { };
    mut n: i64 = 0;
    limit[!p.at["}"]] {
        expr from = p.ident[];
        p.expect["->"];
        expr to = p.ident[];
        p.expect[";"];
        set consts = consts ++ @ast { const (from): i64 = n; };
        set steps  = steps ++ @ast { if[s == from] { return to; }; };
        set n += 1;
    };
    p.expect["}"];
    return consts ++ @ast {
        func (name)_next[s: i64] return[i64] { steps; return s; }
    };
}

machine light {
    red -> green;
    green -> amber;
    amber -> red;
}
```

| Method | Reads | Gives |
|---|---|---|
| `ident[]` `expr[]` `type[]` | a name, an expression, a type | `code` |
| `block[]` `stmt[]` | a block, a statement | `code` (statements) |
| `expect["t"]` `expect_word["w"]` | the token `t`, or the word `w` | nothing; P037 when it is not there |
| `at["t"]` `at_word["w"]` | nothing | `bool`: is the next token `t` / `w`? |
| `done[]` | nothing | `bool`: is the form all read? |

No method returns a token or its text, so a parse function cannot turn
text into code (22.6). Everything it builds comes from the compiler's own
parser, and all of it is checked where it lands.

The form's extent is decided before the parse function runs, by
brackets alone:
- a statement form runs to its `;`;
- an item form ends after its first balanced `{ ... }`, or at a `;`;
- an expression form ends at a `;` or a `,`, or at a closing bracket
  that is not its own.

The parse function runs when the form is checked, like any generator
call. A token it leaves unread is P037, and so is a token `expect` does
not find, reported at that token in the form. Words such as `state` or
`else` inside a form are just names that the parse function looks for;
they are not keywords anywhere else.

Generators cross modules the same way. An exported generator is called
as `m::g[...]`, or by name after `use[g from m]`, because a module's
interface keeps generator bodies (Section 18.12.1).

# Chapter 23: Error Handling and the Zork Protocol

Errors in Sigma are values:
recoverable failures travel through `Option[T]` and `Result[T, E]`
(Sections 23.2 through 23.8), and the Zork protocol underpins all compiler
errors, warnings, runtime panics, and the reporting of error values that
reach a program boundary.

> **The four tools you will use.** Most error-handling code needs only
> these; everything else in this chapter refines them.
>
> | Tool | What it does | Section |
> |---|---|---|
> | `T!E` return type | Says a function can fail, and with which errors | 23.4.2 |
> | `expr?` | Propagates the error to the caller | 23.5 |
> | `catch` | Recovers: a fallback value (`catch[v]`), selected errors only (`catch[Err => v]`), or a handler block (`catch[e] { ... }`) | 23.6 |
> | `defer` | Runs cleanup on every exit from the scope | 23.7.2 |
>
> ```sigma
> func load[path: str] return[Config!IOError] {
>     expr f = fs.open[path, fs.O_RDONLY]?;   // fail: propagate
>     defer fs.close[f];                      // always clean up
>     expr text = fs.read_all[f] catch[""];   // fail: fall back
>     return Ok[parse_config[text]];
> }
> ```
>
> Reach for `match` when every outcome needs its own code, `errdefer` for
> cleanup that runs only on failure (Section 23.7), and `panic` only for
> bugs that must stop the program (Section 23.9).

## 23.1 Overview of Zork

Zork is Sigma's diagnostic system. It consumes structured context from
every compiler phase and produces deterministic English diagnostics using a
grammar-driven template engine.

The engine is data-driven: a word lexicon, per-code templates and grammar
rules compose each message from the error kind and the context the phase
supplies. The same registry serves the compiler, the runtime and the
separate tools, so a code's wording and `= why:` / `= fix:` rows have one
source.

## 23.2 The error model: errors are values

Sigma does not use exceptions. Errors are values. Zork provides the
language-level protocol for propagating, formatting, and reporting those
values. There is no `throw` and no stack unwinding. Every operation that
can fail says so in its return type, and every failure path appears in the
source.

Error handling has three layers, each answering a different question:

```
recoverable errors
        |
        v
Option[T] / Result[T, E] values     "did it work?"
        |
        v
Zork protocol                       "how is failure reported?"
        |
        v
diagnostic / termination            "can the program continue?"
```

- `Option[T]` represents absence: a value may or may not be there.
- `Result[T, E]` represents success or failure: an operation produced a
  value or an error.
- Zork handles errors that escape normal program control: it formats,
  locates, and reports them, then terminates or dispatches to a custom
  handler.

The layers are deliberately thin. Option and Result are ordinary unions
(Chapter 12) built in the enum-store form (Chapter 14); they receive no
special treatment beyond sugar, the `?` propagation operator, the
`catch` recovery operator, and `errdefer` cleanup. Because they are
unions, exhaustive `match` (Chapter 10) applies to them unchanged, and a
missing error path is the standard non-exhaustive-match error S041.

Error types are ordinary stores (Section 23.8). Tag-only error types —
the common case where an error is just a name — use the `errset` keyword
(Section 23.4.1), which desugars to a zero-payload `store[enum]`. The `!`
type operator (Section 23.4.2) provides `T!E` as sugar for `Result[T, E]`,
and inferred error sets (`T!_`, Section 23.4.3) let the compiler compute
the error type from the function body. All three are purely syntactic;
they desugar to the union machinery above.

## 23.3 Option[T]: absence as a union

`Option[T]` is syntax sugar for the nullable union pattern of Section
12.3:

```sigma
func find_user[id: i64] return[Option[User]] {
    ...
}
// exactly equivalent to:
func find_user[id: i64] return[User | null] {
    ...
}
```

Presence and absence are written as plain values; the compiler maintains
the union tag:

```sigma
return user;    // conceptually Some(user): tag set to User, payload stored
return null;    // conceptually None: the null variant
```

Because `T | null` is a union, everything from Chapter 12 applies: the
zero-cost nullable optimization gives pointer options an 8-byte slot with
no separate tag byte; scalar options use the offset encoding; and the
payload can only be extracted through `match` or `as` (direct payload
access is S004, and a tag mismatch in the cast stops at run time with
R003). `Option` is provided by `std/option` and expands
to the alias `type Option[T] = T | null;`.

## 23.4 Result[T, E]: errors as tagged unions

`Result` is an ordinary enum store with two payload
variants, provided generically by `std/result`:

```sigma
store[enum] Result[T, E] {      // variants with payloads: tagged union layout
    Ok[T];
    Err[E];
}
```

```sigma
func open[path: str] return[Result[File, IOError]] {
    expr fd = sys::open[path, flags, 0o644];
    if[fd < 0] {
        return Err[io_error[-fd]];
    };
    return Ok[file_from_fd[fd]];
}
```

Both constructors are ordinary union construction: `Ok[value]` sets the
`Ok` tag, `Err[error]` sets the `Err` tag. Nothing is allocated; the
layout is the standard tagged union of Chapter 12, sized to the larger of
`T` and `E` plus a discriminant.

Handling goes through `match`, which must be exhaustive:

```sigma
match file {
    Ok[f]  => read[f],
    Err[e] => report[e],
}
// omitting the Err arm: S041 missing variants: Err[E]
```

Exhaustiveness checking turns "someone forgot to handle the error" into a
compile-time error rather than a runtime surprise. There is no way to
observe the payload of an `Err` without naming it in an arm.

### 23.4.1 Error sets

Most errors are just names: "not found", "permission denied", "timeout."
Declaring a full `store[enum]` with the `message` op and a `code` op for
every one is verbose. An **error set** is lightweight sugar for the common
case: a `store[enum]` whose variants carry no payload — just named tags.

```sigma
errset IOError {
    NotFound;
    PermissionDenied;
    Timeout;
    OutOfMemory;
}
```

This desugars to:

```sigma
store[enum] IOError {
    NotFound;
    PermissionDenied;
    Timeout;
    OutOfMemory;
}
```

Each variant is a zero-payload tag. The errset type can be used as the `E`
parameter in `Result[T, E]`. Construction is by tag name:

```sigma
return Err[IOError.NotFound];     // construct an error value
return Err[IOError.Timeout];
```

For errors that carry context — a path, a code, a partial result — use a
regular `store[enum]` with fields. Both are valid `E` types:

```sigma
// Tag-only error: no context, just a name
errset ParseError { UnexpectedToken; UnexpectedEof; InvalidEscape; }

// Contextual error: carries the location and offending byte
store[enum] LexError {
    Unterminated[at_source: str];
    InvalidChar[codepoint: u32, offset: i64];
}
```

The `?` and `catch` operators work on both: they match on the variant tag.
For an errset, the tag is the variant name; for a contextual store-enum,
the tag is the variant name and the payload is extracted in the `match`
arm. No distinction at the `Result` level — `Result[T, ParseError]` and
`Result[T, LexError]` are both ordinary `Result` values.

**Errset subtyping.** Errsets are unions (Section 3.3.8). A smaller errset
is assignable to a larger one when its variant set is a subset:

```sigma
errset IOError { NotFound; Timeout; }
errset Error { NotFound; Timeout; PermissionDenied; OutOfMemory; }
// IOError ≤ Error  (variant set is a subset)
```

This is the existing union subtyping rule applied to errset declarations.
It is what lets a function returning `Result[T, IOError]` propagate into a
caller returning `Result[T, Error]` without an explicit conversion.

**Errset composition.** Errsets compose with `+`, which is set union
matching the normalization rule of Section 3.2.7:

```sigma
errset OpenError = IOError + ParseError;
errset AppError = IOError + ParseError + { InvalidPath, BadConfig };
```

The right-hand side is a union of named errsets and inline variant lists.
`+` flattens and deduplicates: `IOError + ParseError` where both contain
`NotFound` produces an errset with one `NotFound` variant, not two.

### 23.4.2 The `!` type operator

`T!E` is syntax sugar for `Result[T, E]`. It reads naturally: "a `T`, or an
`E`." The `!` separates the success type (left) from the error type (right):

```sigma
func openfile[path: str] return[File!IOError] { ... }
// desugars to:
func openfile[path: str] return[Result[File, IOError]] { ... }
```

This is the form the user actually writes. It mirrors Zig's `E!T` but keeps
Sigma's ordering convention: the value type comes first, matching
`Result[T, E]`. The `!` is a type operator — it appears only in type
positions (`return[...]`, field types, `expr x: T!E`), never in expression
positions, so it never conflicts with the `!=` operator.

Because `T!E` is literally `Result[T, E]`, everything already works unchanged:

- `expr?` propagates the `Err` payload.
- `expr catch[...]` recovers from named variants.
- `match` handles both arms exhaustively.
- `errdefer` fires on error exits.
- `Ok[v]` and `Err[e]` construct values.

No new control flow, no new runtime. The `!` is purely syntactic sugar.

### 23.4.3 Inferred error sets

When the error type is obvious from the function body, `T!_` tells the
compiler to infer it. The compiler collects every error that can reach a
`?` propagation or an explicit `Err[...]` return, then unions them into the
function's error set:

```sigma
func openfile[path: str] return[File!_] {
    expr fd = sys::open[path, flags, 0o644]?;     // contributes SysError
    if[fd < 0] {
        return Err[IOError.NotFound];       // contributes IOError.NotFound
    };
    return Ok[file_from_fd[fd]];
}
// compiler infers: File!(SysError | IOError.NotFound)
// the signature is equivalent to:
//   return[Result[File, SysError | IOError]]
```

The inferred set is the union of all error types that can flow through
`?` or be returned as `Err[...]`. The compiler computes it bottom-up:

1. Every `expr?` contributes the error type of `expr` (if `expr` is
   `Result[T, E]` or `T!E`, it contributes `E`).
2. Every `return Err[Variant]` contributes the variant's errset.
3. Every `return Err[store_instance]` contributes the store's type.
4. The union of all contributions is normalized (Section 3.2.7) into the
   inferred error set.

If the return type is `T!_`, the inferred set becomes the function's
actual error type. It appears in generated documentation and in the
signatures callers see. Because the set is decided by the body, the
module interface carries the body of a `T!_` function (Section 18.12.1),
and an importer completes the signature from it.

Because an inferred set is known only after the body is checked, a caller
of a `T!_` function is checked after its callee. The compiler therefore
checks a module's functions in call-graph order: the strongly connected
components of the module's call graph, callees first. Within one
component (mutually recursive functions), the inferred sets start empty
and are unioned until none changes; each set can only grow and is bounded
by the error sets named in the component, so this terminates, and the
whole ordering is linear in the size of the call graph. Source order never
matters. If the return type is an explicit `T!E`, the
compiler checks that the inferred set is assignable to `E` (S100):

```sigma
func openfile[path: str] return[File!IOError] {
    expr fd = sys::open[path, flags, 0o644]?;  // SysError is NOT in IOError
    // S100: inferred error set (SysError | IOError) is not assignable to IOError
}
```

An inferred set that is empty — the function has no error paths — is
S099. If the function cannot fail, declare it `return[T]`, not `return[T!_]`.

Inferred error sets are a convenience for early development and prototyping.
For library APIs, an explicit errset is preferred: it documents the
contract and prevents a new `?` in the body from silently widening the
error set. The compiler emits W036 when an inferred set is used in a
`public` function, as a reminder to pin the signature.

## 23.5 Error propagation: the `?` operator

Writing a `match` at every call site is noisy when the only sensible
response to an error is to pass it up. The postfix `?` operator expresses
exactly that:

```sigma
func load_config[path: str] return[Result[Config, Error]] {
    expr file = open[path]?;
    expr data = read[file]?;
    return parse[data];
}
```

Semantics:

- On `Ok[x]`, `expr?` evaluates to `x`.
- On `Err[e]`, `expr?` returns `Err[e]` from the enclosing function
  immediately.
- On an `Option[T]`, `?` propagates absence instead: it yields the `T`
  payload or returns `null`.

`?` desugars mechanically to a `match`; nothing else happens. No hidden
branches, no cleanup frames, no unwinding.

Type requirements. The enclosing function must return a type that can hold
the propagated failure:

```sigma
func read_all[path: str] return[Result[str, Error]] {
    expr f = open[path]?;      // ok: IOError is assignable to Error
}

func read_len[path: str] return[i64] {
    expr f = open[path]?;      // S090 invalid ? propagation:
}                         //      function does not return a compatible error type
```

An `Err[E1]` propagates into a function returning `Result[_, E2]` only
when `E1` is assignable to `E2` under the store subtyping rules of Section
3.3.7, or when an explicit conversion is applied:

```sigma
expr f = open[path] as SystemError?;   // convert the Err payload, then propagate
```

### 23.5.1 Return traces

An error that reaches a boundary is reported with the path it took.
`return Err[...]` starts a *return trace* at that line, and every `?` that
propagates the error adds its own site. `std::zork` prints the trace under
the error, origin first:

```
[Zork][Runtime] error: ConfigError.NotFound
   = trace: src/config.sig:10:27
            src/config.sig:14:21
            src/main.sig:18:20
```

- Recording costs nothing on the success path: the calls sit on the
  failure branch of `?` and in `return Err[...]`.
- The first 32 frames are kept, so the origin is never lost; later frames
  are counted (`... and 9 more`). A frame repeated in a row, as in
  recursion, is printed once with its count (`(x31)`).
- `catch` and `match` handle an error without clearing the trace; the next
  `return Err[...]` starts a new one.
- There is one trace per process, so errors propagating on two threads at
  once can mix their frames.
- `-Z zork-traces=off` removes the recording. arm32 targets never record.

## 23.6 Recovery: the `catch` operator

`?` propagates everything. `match` handles everything. Between them is
the common case: recover from *some* errors, propagate the rest. The
postfix `catch` operator expresses exactly that, with the same
desugaring discipline as `?`: it expands to a `match`, nothing else
happens, and every recovery is visible in the source.

Zig's `catch` grabs every error variant or none; it cannot catch one
and propagate the rest without falling back to a full `switch`. Sigma's
`catch` is selective: you name the variants you recover from, and the
compiler verifies that the uncaught ones can propagate.

### 23.6.1 The three forms

**Selective catch** — recover from named variants, propagate the rest:

```sigma
expr file = open[path] catch[IOError.Timeout => default_file];
```

If `open` returns `Err[IOError.Timeout]`, use `default_file`. Any other
error propagates automatically, exactly as if you had written `?` for
those variants.

Multiple selective arms:

```sigma
expr file = open[path] catch[
    IOError.Timeout    => retry_open[path],
    IOError.NotFound   => create_default[],
];
// everything else propagates
```

**Catch-all with error binding** — recover from any error, inspect it:

```sigma
expr file = open[path] catch[e] {
    io::print["degraded mode: ", e.message[]];
    default_file
};
```

Catches every error variant, binds it to `e`, runs the block, and uses
the block's final expression as the value. No error escapes.

**Catch-all fallback** — recover from any error, ignore the details:

```sigma
expr file = open[path] catch[default_file];
```

Catches every error, unconditionally yields `default_file`. The simplest
form. The compiler emits W035 to note that the error is swallowed
without inspection; the warning is informational because sometimes the
fallback is unconditional by design.

### 23.6.2 Desugaring

Every `catch` form desugars mechanically to a `match`. The rule is one
sentence: `catch` inserts the `Ok` arm automatically and adds a
`return Err[e]` propagate arm for every uncaught variant.

**Selective catch:**

```sigma
// Source:
expr file = open[path] catch[IOError.Timeout => default_file];

// Desugars to:
expr file = match open[path] {
    Ok[f]                  => f,
    Err[IOError.Timeout]   => default_file,
    Err[e]                 => return Err[e],    // auto-propagate
};
```

**Multiple selective arms:**

```sigma
// Source:
expr file = open[path] catch[
    IOError.Timeout  => retry_open[path],
    IOError.NotFound => create_default[],
];

// Desugars to:
expr file = match open[path] {
    Ok[f]                  => f,
    Err[IOError.Timeout]   => retry_open[path],
    Err[IOError.NotFound]  => create_default[],
    Err[e]                 => return Err[e],    // auto-propagate
};
```

**Catch-all with binding:**

```sigma
// Source:
expr file = open[path] catch[e] { log[e]; default_file };

// Desugars to:
expr file = match open[path] {
    Ok[f]  => f,
    Err[e] => { log[e]; default_file },
};
```

**Catch-all fallback:**

```sigma
// Source:
expr file = open[path] catch[default_file];

// Desugars to:
expr file = match open[path] {
    Ok[f] => f,
    Err[_] => default_file,
};
```

The desugared form written by hand compiles to identical code.

### 23.6.3 Type requirements

Selective `catch` propagates uncaught variants the same way `?` does.
The enclosing function must return a type that can hold them:

```sigma
func load[path: str] return[Result[File, Error]] {
    expr f = open[path] catch[IOError.Timeout => default_file];
    // ok: IOError's other variants are assignable to Error
    return Ok[f];
}

func load_raw[path: str] return[File] {
    expr f = open[path] catch[IOError.Timeout => default_file];
    // S097: uncaught variants (IOError.NotFound, etc.) cannot propagate
    //       into a function returning File (not a Result)
}
```

S097 is the companion to S090: `?` checks that *all* errors can
propagate; selective `catch` checks that the *uncaught* errors can
propagate. Catch-all forms (`catch[e] { ... }` and `catch[value]`)
never propagate, so they have no type requirement on the enclosing
function — they handle every variant.

`catch` applied to a non-`Result` or non-`Option` type is S096.

### 23.6.4 `catch` on `Option[T]`

`catch` also applies to `Option[T]`. The `null` variant is the only
"error":

```sigma
expr user = find_user[id] catch[guest_user];
// desugars to: match find_user[id] { User => <the user>, null => guest_user }
```

For `Option`, only the fallback form applies: `null` is the only failure
mode, so there are no variants to select and no error value to bind.

### 23.6.5 Safe degradation

This is the pattern `catch` exists for: when something goes wrong,
degrade visibly instead of halting:

```sigma
func load_config[path: str] return[Result[Config, Error]] {
    // Degrade to defaults if the file is missing
    expr data = fs::load[path] catch[IOError.NotFound => return Ok[DEFAULT_CONFIG]];

    // Degrade to a minimal config if parsing fails
    expr config = parse[data] catch[e] {
        io::print["degraded: using minimal config: ", e.message[]];
        return Ok[minimal_config[]];
    };

    return Ok[config];
}
```

Every degradation is a visible `catch` arm. The reader sees what error
triggers the degradation, what the degraded behavior is, and that
uncaught errors propagate. `panic` aborts the program; `catch` lets the
program continue in a degraded state. No `catch` form panics.

### 23.6.6 The error-handling ladder

With `catch`, Sigma's error handling is a complete ladder from most
explicit to most concise. Every rung desugars to `match`:

```
most explicit                                              most concise
    |                                                           |
    v                                                           v

match {          catch[Err => v]       catch[v]         catch[e]{..}    expr?
  Ok => ...,       (selective:          (catch-all       (catch-all      (propagate
  Err => ...        recover some,        fallback:        with binding:   everything)
}                  propagate rest)      recover any)     inspect + act)
  ^                  ^                    ^                ^              ^
  |                  |                    |                |              |
  handle             recover from         recover          recover        propagate
  everything         specific errors,      from any         from any       all errors
                     propagate rest        error, no        error,           to caller
                                           inspection       inspect it
```

`onerror[e] { ... }` (Section 23.7.3) sits beside the ladder rather than
on it: it adds context to an error that `?` propagates, and handles
nothing.

Each rung either handles the error, recovers with an explicit fallback,
or propagates with `return Err[e]`.

## 23.7 Cleanup on error: `errdefer`

`?` and `catch` propagate errors, but they do not clean up resources
acquired before the failure. Writing cleanup code on every error path
is noisy and error-prone: a resource acquired at line 5 needs freeing
on the error exits at lines 8, 12, and 15. `errdefer` declares cleanup
once, at the point of acquisition, and the compiler runs it on any
error exit from the enclosing scope.

```sigma
func process[alloc: mem, path: str] return[Result[Data, Error]] {
    expr buf = alloc.malloc[4096]?;          // propagate allocation failure
    errdefer alloc.free[buf];            // cleanup on any error exit

    expr file = fs::open[path, fs::O_RDONLY]?;  // propagate open failure (errdefer fires)
    errdefer fs::close[file];

    expr data = fs::read_all[file]?;           // propagate read failure (errdefer fires)
    return Ok[process_data[buf, data]];
    // success: errdefer does NOT fire; resources are owned by the caller
}
```

Semantics:

- `errdefer` registers a cleanup action at the point it appears.
- The action runs when the enclosing scope exits via an error path:
  `?` propagation, selective `catch` propagation, or an explicit
  `return Err[...]`.
- The action does **not** run on a successful return, a `break`, or a
  non-error `return Ok[...]`. Cleanup on *all* exits is a separate
  feature (below).
- `errdefer` actions run in reverse order of registration (last
  registered runs first), matching the acquisition stack.
- An `errdefer` that captures a variable captures it by value at the
  point of registration, not at the point of exit. Owned values are the
  exception (Section 5.10), because they cannot be copied. The action
  refers to the binding itself, and ownership is checked on the desugared
  form below. An owned binding that an action consumes, such as
  `alloc.free[buf]`, must still be available on every error path where
  the action runs (S017 otherwise). On the success path it may be moved
  freely.

`errdefer` desugars to explicit cleanup branches on every error path.
The compiler inserts the cleanup body before each `return Err[e]` that
the `?`, `catch`, or explicit `return Err` produces:

```sigma
// Source:
func process[alloc: mem, path: str] return[Result[Data, Error]] {
    expr buf = alloc.malloc[4096]?;
    errdefer alloc.free[buf];
    expr file = fs::open[path, fs::O_RDONLY]?;
    return Ok[process_data[buf, file]];
}

// Desugars to (errdefer branches shown explicitly):
func process[alloc: mem, path: str] return[Result[Data, Error]] {
    expr buf = match alloc.malloc[4096] {
        Ok[v] => v,
        Err[e] => return Err[e],         // no errdefer registered yet
    };
    // errdefer: alloc.free[buf] on error
    expr file = match fs::open[path, fs::O_RDONLY] {
        Ok[v] => v,
        Err[e] => { alloc.free[buf]; return Err[e]; },  // errdefer fires
    };
    return Ok[process_data[buf, file]];  // success: no errdefer
}
```

The programmer writes `errdefer` once; the compiler
threads it into every error exit. Under `-Z report-checks`, each
inserted cleanup is visible as a diagnostic, so the programmer can
audit exactly where cleanup runs.

### 23.7.1 `errdefer` with `catch`

`catch` creates a subtle distinction: a selective `catch` that
recovers (returns a value) is a *success* exit, not an error exit.
`errdefer` fires only on propagation, not on recovery:

```sigma
func load[path: str] return[Result[File, Error]] {
    expr buf = alloc.malloc[4096]?;
    errdefer alloc.free[buf];

    // Recovery: returns Ok[default_file]. This is a success exit.
    // errdefer does NOT fire — buf is still live and must be freed
    // by the caller or a later cleanup.
    expr file = open[path] catch[IOError.Timeout => return Ok[default_file]];

    // Propagation: the uncaught variants propagate. errdefer fires.
    return Ok[read_into[buf, file]];
}
```

This is deliberate: `errdefer` means "cleanup on error," and a
recovered error is no longer an error. If cleanup should run on *all*
exits including recovery, use `defer` instead (which fires on every
exit from the scope). The distinction is visible: `errdefer` is for
error paths, `defer` is for all paths.

### 23.7.2 `defer` — cleanup on all exits

`defer` (without the `err` prefix) registers a cleanup that runs on
*every* exit from the enclosing scope: success, error, `break`, or
`return`. It is the general form; `errdefer` is the error-only
specialization:

```sigma
func process[path: str] return[Result[Data, Error]] {
    expr lock = acquire[mutex]?;
    defer release[mutex];               // runs on every exit

    expr file = fs::open[path, fs::O_RDONLY]?;
    errdefer fs::close[file];             // runs only on error exit

    expr data = fs::read_all[file]?;
    return Ok[data];
    // success: release[mutex] runs (defer), fs::close[file] does NOT (errdefer)
}
```

Both `defer` and `errdefer` desugar to explicit cleanup branches. The
difference is which branches they target: `defer` targets all exits,
`errdefer` targets error exits only. Neither uses hidden control flow;
both expand to visible code the programmer could write by hand.

### 23.7.3 `onerror` — context on the way out

`onerror[e] { ... }` is an `errdefer` that sees the error. Its body runs
when an error leaves the function after the `onerror` (through `?` or
`return Err[...]`), with `e` bound read-only to the error value. The error
then carries on to the caller unchanged:

```sigma
func load_level[path: str] return[Level!LoadError] {
    onerror[e] {
        zork::note[path];
        zork::fix["Re-export the level from the editor."];
    };
    expr data = fs::read_all[path]?;
    return parse_level[data];
}
```

- The body adds context and does not handle anything. To recover, use
  `catch`. It cannot `return`, use `?`, or `break` or `continue` out of
  itself (S105).
- It needs a function that returns `T!E`, and `e` has type `E` (S105).
- Like `errdefer`, it runs on error exits only, newest first, together
  with the `errdefer`s and `defer`s of the function.
- `zork::note`, `zork::why` and `zork::fix` add rows to the error. When
  the error reaches a boundary (Section 23.8), they are printed above its
  return trace (Section 23.5.1), innermost first:

```
[Zork][Runtime] error: LoadError.Corrupt
   = note: assets/level1.dat
   = fix:  Re-export the level from the editor.
   = note: while starting up
   = trace: src/level.sig:4:28
            src/level.sig:12:26
            src/main.sig:17:39
```

Up to 8 rows are kept, each up to 152 bytes; the text is copied, so it
may be built on the stack. A new `return Err[...]` starts afresh.

**Attached rows.** The code that raises an error often knows the most
about it: a plain errset carries no payload, so `ProcError.Failed` alone
does not say which command failed. `zork::attach_note`, `attach_why` and
`attach_fix` (and `attach_note_with[label, text]`, which joins two parts)
add a row for the error about to be returned, and the `return Err[...]`
right after keeps it rather than starting afresh:

```sigma
if[code != 0] {
    zork::attach_note_with["this command failed: ", line];
    return Err[ProcError.Failed];
};
```

The first attach after an error was raised drops that error's rows, so
the rows of an error that was handled do not reach the next one. The
standard library attaches the failed command line and exit code
(`std::process`) and the path (`std::fs`):

```
[Zork][Runtime] error: ProcError.Failed
   = note: this command failed: build/sigc fmt --check sigma/lib (exit code 1)
   = fix:  Read the command's own output above; it says why it failed.
   = trace: sigma/lib/std/process/cmd.sig:242:31
            tools/tasks/fmt.sigs:13:59
```

## 23.8 Error values and the Zork interface

Error types are ordinary stores. To participate in Zork reporting, an
error store provides the following operations; a store that declares them
satisfies the protocol structurally:

| Operation | Required | Returns | Purpose |
|---|---|---|---|
| `message` | yes | `void` | Writes a human-readable one-line description to `out` |
| `code` | no | `i64` | Stable numeric identity for tooling |
| `location` | no | `SourceLocation` | Where the error originated |

```sigma
store file_not_found {
    path: own str;
    // Writes into a caller-supplied writer: reporting needs no allocation,
    // so even OutOfMemory can be rendered.
    op message[self: noescape ptr[file_not_found], out: inout ptr[io::buf_writer]] {
        out.write["file not found: "];
        out.write[self.path];
    }
    op code[self: file_not_found] return[i64] {
        return 2;
    }
}
```

When an `Err` value reaches a boundary where it can no longer be
propagated — `main`, a thread entry, an interrupt handler — Zork renders
it like any other diagnostic, using the error's own `message` and `code`:

```
[Zork][Runtime] error(code 2): file not found: /etc/sigma.conf
 --> src/main.sig:14:10
  = The path was opened for reading.

  [Zork] Check that the file exists and is readable.
```

The program then terminates or dispatches to the active handler (Section
23.9).

`main` may itself return `T!E`. An `Ok` value is the exit status when `T`
is `i64` (0 otherwise); an `Err` is reported by `std::zork::boundary`,
and the exit status is 1:

```sigma
func main[] return[i64!ConfigError] {
    expr cfg = load["app.conf"]?;      // an Err here is reported, exit 1
    return Ok[run[cfg]];
}
```

The report is `std::zork::from_error[e]`. Its message is `e.message[]`
when the error type has that op, and otherwise the variant name
(`@tagName[e]`, Section 22.5) under its type's name (`@typeName[e]`:
`ConfigError.Missing`), so a plain `errset` needs no code at all. An
inferred error set (`T!_`) has no plain name and prints the variant alone.
The optional ops `code` (`i64`) and `why`, `fix`, `note` and `book`
(`str`) fill the matching rows. They are found with `@hasOp`, so an error
type declares only the ones it has.

A thread's entry is the same kind of boundary. `thread::spawn_result[f]`
runs a closure returning `i64!E`; an `Err` it returns is reported (through
`std::zork::fail`, which renders with one stack buffer and one write) and
the whole program exits with status 1. Everything a thread calls is
isolated (Section 5.13), so an error store used there declares its
`message` and row ops `isolated` or `pure`.

## 23.9 panic and custom handlers

For unrecoverable failure Sigma provides controlled panic:

```sigma
panic["config directory missing"];
```

- `panic[msg]` renders `msg` through the Zork runtime renderer (R012),
  then terminates with exit code 1.
- Control never resumes at the panic site: the optimizer treats execution
  after `panic` as unreachable.
- `halt` remains the raw abort: immediate exit code 1, no diagnostic.
- Freestanding environments may replace the default panic path entirely
  (below); the compiler emits calls through the replaceable symbol.

Applications can replace the default boundary behavior with their own
handler:

```sigma
zork handler KernelPanic {
    op handle[self: KernelPanic, e: Error] {
        write_uart[e.message[]];
        halt;
    }
}
```

A custom handler receives every error that reaches a program boundary and
every runtime panic. It must not return. The built-in `Error` it receives
has `message[]` and `code[]`, and `path[]`, `line[]` and `col[]` for where
the panic happened (`""` and 0 when there is no location, as for an `Err`
that reached `main`). A program that declares its own `Error` store gets
the message and code only. Typical uses: kernels (log over
UART and halt), embedded systems (fail on a watchdog), games (crash
reporter), servers (flush logs, alert, exit).

**Caller location.** A function marked `#[track_caller]` reports a
`panic` at the place it was called rather than inside itself, so a checking
helper points at the caller's bug. `core::errors::require` and
`unreachable` are marked this way:

```sigma
#[track_caller]
func expect_index[i: i64, len: i64] {
    if[i >= len] { panic["index past the end"]; };   // reported at the call
}
```

A tracked function that calls another tracked function passes its own call
site on, so the report names the outermost call into tracked code. Only
`panic` uses the location; the checks of Section 30.3 report where they
are. (The call site is kept in one process-wide cell, so two threads
panicking in tracked code at once may see each other's location.)

## 23.10 Integration with contracts and comptime

Contracts (Chapter 17) and comptime evaluation (Chapter 21) feed the same
protocol:

- A provably violated contract is a compile-time error (S081). A contract
  violated at runtime traps through the standard panic path with the
  contract text attached (R011): `Contract violated: pre[n > 0]`. It does not silently become an `Err`
  value: contracts state facts callers may already rely on, so a violation
  is a bug, not an expected failure.
- Comptime code produces and consumes `Result` values like any other
  value. If a comptime computation cannot proceed because an unhandled
  `Err` is produced, the compiler reports the embedded error as a
  compile-time diagnostic (S092). No runtime Zork is involved: if the
  failure is detectable at compile time, compilation fails.

```sigma
const config = parse["bad"];
// S092 comptime evaluation produced Err:
//   parse error at offset 3: unexpected '}'
```

## 23.11 Zork components

| Component | Role |
|---|---|
| Context provider | Each compiler phase (lexer, parser, semantic, codegen, driver) passes a structured error context: kind, location, node type, expected and actual types, symbol names, and more |
| Word lexicon | A curated list of words used to build diagnostics, including keywords ("mutable", "variable", "reassigned") and connecting words ("only", "can", "be"). The list is deterministic and versioned |
| Grammar engine | A deterministic rule-based system that maps error codes to phrase templates. Templates have slots filled with words from the lexicon and context values |
| Renderer | Outputs the final diagnostic in human-readable form, matching the current Zork format: `[Zork][Phase] error[CODE]: ...` |

Example (grammar-driven):

```
Error Code: S009
Template: "Only [word1] [word2] can be [word3]."
Context: word1 = "mutable", word2 = "variables", word3 = "reassigned"
Output: "Only mutable variables can be reassigned."
```

## 23.12 Context sources

Each phase provides a context object:

| Phase | Context fields |
|---|---|
| Lexer | Token kind, line/col, source snippet, unexpected character |
| Parser | Expected token, current token, nesting depth, file name |
| Semantic | Expected type, actual type, symbol name, node kind, mutability flag, scope depth |
| Codegen | Store name, op name, missing label, BSS collision |
| Driver | Module path, search paths, duplicate names, mode conflicts |

Example context:

```json
{
  "phase": "semantic",
  "kind": "S009",
  "symbol": "x",
  "node_type": "const",
  "line": 12,
  "col": 8,
  "source_file": "main.sig"
}
```

The Zork engine renders this into:

```
[Zork][Semantic] error[S009]: Cannot mutate an immutable binding
  --> main.sig:12:8
    |
 12 |     set x = 3;
    |         ^ 'x' is not declared mut
    |
    = why:  The binding 'x' was declared without mut, so it cannot change.
    = fix:  Declare it with mut if it needs to change.
    = book: 8.6
```

A diagnostic is kept short enough to read at a glance:

- the offending token is underlined in the source line, and a short note
  sits beside the underline (a longer one gets its own `note:` row);
- at most four labelled rows follow, aligned to the gutter and wrapped at 80
  columns: `note`, `why` (what is wrong), `fix` (what to do) and `book` (the
  section that defines the rule);
- after 20 errors the compiler stops (`[Zork] Stopped after 20 errors`),
  because later errors mostly follow from earlier ones. `-Z
  zork-max-errors=N` changes the limit; 0 removes it.

Phase banners are `[Zork][Parse]`, `[Zork][Semantic]`, `[Zork][Codegen]`,
`[Zork][Lexer]`, `[Zork][Driver]`, `[Zork][Runtime]`, `[Zork][Link]`
(the linker, `sigld`), and `[Zork][Warning]`.

### 23.12.1 Explanations as a paragraph

The labelled rows are the default, since each can be read and copied on its
own. `-Z zork-prose`, or `prose = true` in the `[zork]` table of `SIGMA.toml`,
prints the same sentences (`why`, `fix` and `see`) as one paragraph under the
snippet; the other rows follow it. What a `because` row says is part of the
paragraph: "its first value is a signed 64-bit integer, the type 'buf' got at
line 8." `-Z zork-prose=off` overrides the project's setting.

```
[Zork][Semantic] error[S009]: Cannot mutate an immutable binding
 --> main.sig:3:9
   |
 3 |     set x = 3;
   |         ^ 'x' is not declared mut
   |
   'x' is a signed 64-bit integer, was declared without mut at line 2, and
   cannot change. Declare it with mut where it is declared, if it needs to
   change.
   = book: 8.6
```

A name becomes "it" in the next sentence only when the sentence before named
nothing else. The order of the sentences is the `diag` schema (Section
23.21.1).

With prose on, the closing summary box also says which names several errors of
the run share: "Four of the errors name 'buf' (lines 7, 8, 9 and 10). Start
with line 7: the others may follow from it." In a `sigc build` the targets'
own boxes are merged into one, which carries the counts only.

`sigc explain CODE --about FILE:LINE` checks the file and explains the one
report at that line: where it is, the paragraph, and the other reports of the
same name. The code may be left out. The exit status is 1 when nothing (or not
that code) is reported there, and the message lists what is.

## 23.13 Word lexicon

The lexicon is a sorted list of word stems used in diagnostics. It is
compiler-versioned and deterministic, so error messages are reproducible
across builds.

| Category | Examples |
|---|---|
| Keywords | mutable, immutable, constant, variable, function, store, field, type |
| Actions | reassigned, declared, defined, expected, found, accessed, escaped |
| Connectors | only, can, be, has, is, are, was, were, am, I, you, we |
| Quantifiers | no, some, all, each, every, any |
| Operators | cannot, must, should, may, might |

Words are chosen to be clear, concise, and context-neutral; the grammar
engine combines them into coherent sentences.

## 23.14 Grammar engine (template-based)

Each error code has templates for two kinds of sentence: `why` says what is
wrong, and `fix` says what to do. A code may have several templates of a
kind. Of those that can be filled, the one that fills the most context slots
is used, and the earlier one wins a tie, so a library that adds a more
specific template for a built-in code is heard over the generic one. The
last template of a kind should need no context.

```
S009  why  [The {what} ]{symbol} was {&declare:part} without mut, so it cannot {&change}.
S009  why  Only {&mutable} {&binding:pl} can {&change}.
S009  fix  {&declare} it with mut if it needs to {&change}.
C020  why  Nothing {&name:part} {symbol} is {&declare:part} or {&import:part} here.
```

The engine fills the slots as follows:

- `{&word}` takes a word from the lexicon; `{&word:pl}`, `{&word:past}`,
  `{&word:part}`, `{&word:ing}` and `{&word:3s}` inflect it (irregular forms
  come from the lexicon, regular ones from the English inflection rules).
- `{symbol}`, `{expected}`, `{actual}` and `{what}` use a value from the
  context object; a template whose field is unset cannot be filled.
- `{suggestion}` and `{module}` are the repair's own values, unquoted: the name
  a fix suggests writing, and the module alias or path it lives in.
- `{callee}` and `{param}` name the function a call is to and the parameter
  an argument is for, quoted. `{verb}` and `{role}` come from the function's
  `@zork frame` (Section 23.21.1); `{verb:ing}` and the other forms inflect the
  verb phrase's first word ("fill a buffer" becomes "filling a buffer").
- `{expected:noun}` and `{actual:noun}` say what a type is called, and
  `{expected:gloss}` and `{actual:gloss}` what it is like, from `@zork noun`. A
  type with no noun leaves the slot unset, so a `[group]` or a later template
  spells the type instead.
- `{&word@SLOT}` makes a verb agree with SLOT: `{&be@actual}` is "is" for a
  string and "are" for a type whose noun is plural. `{&be@actual:past}` is
  "was" or "were".
- `{line}` is a line a fix refers to, such as where a binding is declared.
- `{suggestion}` and `{choices}` name what in scope would fit. When a name is
  misspelled, the candidates one edit away are ranked: a name whose type fits
  the place beats one that only looks close, and a local beats a module-level
  name. When an argument has the wrong type, or is missing, and exactly one
  local fits the parameter, it is the suggestion; two or three are the choices
  (`'a' or 'b'`).
- `{a SLOT}` puts "a" or "an" before SLOT, agreeing with what SLOT produces,
  and nothing before a plural. `{the SLOT}` puts "the" before it.
- `[...]` is optional: it is left out when a field inside it is unset.
  Adjacent groups `[A][B]` are alternatives: the first that can be filled.

A fix that has prerequisites is written as `step` templates. All the steps of
a code (and reason) are used, in order, and joined into one `= fix:` row: one
step is a sentence, two are "First A, then B.", three or more end with ", and
then C". A step whose slots the report did not fill is left out, so the chain
holds only what the report knows. When a code has steps that can be filled,
its `fix` templates are not used.

```
S009  step  {&declare} {symbol} mut[ at line {line}]
S009  step  {callee} can {&write} into {symbol}
->    First declare 'buf' mut at line 12, then 'fill' can write into it.
```

A why that is several facts about one thing is written as `fact` templates.
Every fact that can be filled is a clause, and clauses that open with the same
quoted name share it, as SimpleNLG aggregates them:

```
S009  fact  {symbol} {&be@actual} {a actual:noun}
S009  fact  {symbol} was {&declare:part} without mut[ at line {line}]
S009  fact  {symbol} cannot {&change}
->    'n' is a signed 64-bit integer, was declared without mut at line 8, and cannot change.
```

Facts with different subjects are joined with "; ". When a code's facts can be
filled, its `why` templates are not used.

A report remembers the names earlier reports in the same file were about. When
one comes back on another line, the `see` templates (code `*` for all codes)
add a `= see:` row, with `{earlier}` the earlier line and `{earlier_code}` its
code: `The name 'n' is also in the S009 error at line 4.`

Within one row, a quoted name said again in a later clause becomes "it" when
it was the last name before that clause (a name earlier in the same clause,
such as its subject, does not count). A name that follows a noun ("the
parameter 's'") stays a name. Each row is read on its own, so a pronoun never
reaches back into another row.

The engine capitalizes the sentence and ends it with a full stop. A sentence
is kept under 100 characters, so it reads beside the source line rather than
instead of it.

When a code has no template that fits, the engine falls back to the frame
defaults: templates whose code is `*`. Each names the context fields it needs,
so the sentence is built only from what the report knows (the expected and
found values, a missing or extra token, the construct around it). A report with
an empty frame prints no explanation rather than a guess. A template writes
`\[`, `\]`, `\{` and `\}` for those characters as literals, so it can quote
Sigma code such as `array[u8, 256]`.

Determinism: given the same context, the output is always the same string.

## 23.15 NLP pass

The grammar engine produces structured, deterministic messages and nothing
rewrites them afterwards. An optional natural-language pass is planned
(Appendix D.5.3).

## 23.16 Runtime panics and `halt`

- `halt;` terminates execution immediately with exit code 1. No Zork
  message is produced; it is a raw abort.
- Runtime panics (bounds check, null dereference, union tag mismatch) emit
  a Zork-style diagnostic at runtime using the same word-lexicon engine.

Panic example:

```
[Zork][Runtime] error[R001]: Array index out of bounds
 --> (at program counter 0x402012)
  = Index 10 exceeds length 8.

  [Zork] Access to array 'arr' was out of bounds.
```

Runtime panic messages are generated by the runtime library, which calls
the Zork runtime renderer (Chapter 31).

## 23.17 Implementation notes

In the current tree, Zork is implemented in Sigma under `sigma/zork/`:
`registry.sig` reads the `@zork` declarations and the word lexicon into
tables, `grammar.sig` and `morph.sig` fill the templates, and `render.sig`
writes the banner, location, snippet, caret, rows and explanation. The
compiler's C tools (`sigil`, `sigcc`) use `sigma/zork/c/`, which writes the
same report records for `sigc` to replay through the Sigma renderer.

Every diagnostic follows one reporting flow:

1. A compiler phase detects an error condition.
2. It sets the error context (phase, code, source position, names, types).
3. It calls Zork with the phase and code.
4. Zork resolves the active source, prints the report, then flushes it to
   stderr.
5. The phase checks the error flag and aborts.

Source identity is tracked through a source registry: the main file is
source id 0, and each spliced module gets a higher id, so parse errors
inside imported modules render the module's path and snippet. Semantic
diagnostics carry the statement or expression position of the offending
node; codegen diagnostics thread the offending AST node so the renderer can
resolve its source. Kinds whose nodes carry no position render a
path-only `--> <file>` line.

## 23.18 `strace` integration

A strace-like facility (`std::trace`, compiler flag `-C trace`) that would
intercept system calls and log them through the Zork protocol is planned,
not part of the current toolchain (Appendix D.2.7).

## 23.19 Localization

Diagnostics are in English. Translating the word lexicon and grammar
templates is planned (Appendix D.5.3).

## 23.20 Error and warning codes

| Code | Phase | Description |
|---|---|---|
| S009 | Semantic | Immutable binding mutation attempt |
| S011 | Semantic | Type mismatch in assignment |
| S090 | Semantic | Invalid `?` propagation (incompatible error type) |
| S096 | Semantic | `catch` applied to a non-`Result`/non-`Option` type |
| S097 | Semantic | Uncaught error variant in selective `catch` cannot propagate into the enclosing function's return type |
| S099 | Semantic | Inferred error set is empty (function has no error paths) |
| S100 | Semantic | Inferred error set is not assignable to the declared error type in `T!E` |
| C020 | Codegen | Undefined identifier |
| R001 | Runtime | Bounds check failure |
| R002 | Runtime | Null pointer dereference |
| R003 | Runtime | Union tag mismatch |
| R013 | Runtime | Cast range check failed (`as` on a value that does not fit the target type) |

The complete code tables are consolidated in Appendix A.

## 23.21 Zork in the language: `@zork` and `std::zork`

Zork is not only the compiler's: a library describes its own mistakes with
the same codes, explanations and banners, and a program reports through the
same layout at run time.

### 23.21.1 Declarations

`@zork` declarations stand among a module's items. The ones that describe the
module (`domain`, `code`, `explain`, `idiom`, `noun`) apply when the compiler
reads the module; the ones that describe a function (`deprecated`, `misuse`,
`frame`) attach to the function declared next.

```sigma
@zork domain["GFX", "Graphics"];
@zork code["GFX001", error, "Sprite is too large", "4.2"];
@zork explain["GFX001", why, "A sprite is at most 64 by 64 pixels."];
@zork explain["GFX001", fix, "Split the sprite into tiles."];
@zork code["GFX002", warning, "Sprite size is not a power of two", ""];

@zork deprecated["Use gfx::draw instead.", "4.3"];
export func blit[x: i64] return[i64] {
    return x;
}

export store Sprite { w: i64; h: i64; }
@zork noun["Sprite", "sprite", "a bitmap the hardware draws"];

@zork frame["place a sprite", s = "the image to draw"];
export func place[s: Sprite, x: i64] return[i64] {
    return x;
}
```

An importer that passes a number to `gfx::place` reads:

```
   = why:  To place a sprite, 'place' needs a sprite as the image to draw, but
           this is a signed 64-bit integer.
```

No one wrote that sentence. The call gives the verb and the role, the types
give the nouns, and one template of S007 joins them. A function with no frame
still gets a sentence from its name and parameter:
`'scale' needs a string for 'label', but this argument is a signed 64-bit integer.`

| Form | Arguments | Meaning |
|---|---|---|
| `domain` | prefix, banner | Codes that start with the prefix print `[Zork][banner]` |
| `code` | code, `error` or `warning`, title, book sections (`""` for none) | A diagnostic code: capital letters, then digits |
| `explain` | code, `why`, `fix`, `step`, `fact` or `see`, text, optional reason key | A `= why:` or `= fix:` row, one step of a fix, one fact of a why, or a `= see:` row (Section 23.14); the text may use the template slots of Section 23.14 |
| `idiom` | pattern, why, fix | Another language's spelling and Sigma's (Section 23.14) |
| `noun` | type, noun, gloss (`""` for none), optional `plural` | What Zork calls the type in a sentence. The type is spelled as messages spell it; the most specific entry wins: the whole type (`mut slice[u8]`), its head (`mut slice`), then a path's last segment (`Map`) |
| `frame` | verb phrase, then `param = role` for any parameters | The next function's verb and its parameters' roles, for argument errors; a verb with `{param}` slots is also a phrase `@decl` reads (Section 23.22.3) |
| `schema` | name, then its parts (`identity params+ contracts?`) | The order of a paragraph's messages: `x+` gathers every message tagged `x` into one sentence, `x` or `x?` takes the first; see Section 23.21.6 |
| `deprecated` | message, book section | A call to the next function is warning W042, with the message as its fix |
| `misuse` | case, why, fix, try, book section | Advice for a known misuse of the next function (`std::io` uses it for `io::scan`) |

A module's interface (`.sigi`, Section 18.12) carries its `@zork` declarations,
so importers get the library's codes, banners and advice exactly as written,
whether the library is compiled with them or separately. A malformed
declaration is S103. The same code declared twice with one title is one
code; with two titles it is S104. `#[zork misuse[...]]`, the older attribute
spelling, is still read.

### 23.21.2 Raising a diagnostic at compile time

`@zork[severity, code, message]` reports a diagnostic at compile time. Named
arguments add the rows a compiler report has: `why`, `fix`, `try` (corrected
code), `note` (beside the underlined token) and `book`.

```sigma
@comptime func check_sprite[w: i64] return[i64] {
    if[w > 64] {
        @zork[error, "GFX001", "Sprite is wider than 64 pixels"];
    };
    return w;
}

const HERO: i64 = check_sprite[48];
```

Inside a comptime function a raise is reported when compile-time evaluation
reaches it, at the call that started the evaluation, with a note naming where
the raise is:

```
[Zork][Graphics] error[GFX001]: Sprite is wider than 64 pixels
 --> game.sig:9:34
   |
 9 | const BOSS: i64 = check_sprite[80];
   |                                  ^
   |
   = note: raised by @zork at gfx.sig, while this call ran at compile time
   = why:  A sprite is at most 64 by 64 pixels.
   = fix:  Split the sprite into tiles.
   = book: 4.2
```

Anywhere else a raise is reported when the compiler checks it, as
`@compileLog` prints (Section 22.10). The expression is `void`. Its code must
be declared (S104), and its severity word must be the one the code declares
(S103): the severity belongs to the code, so a tool reading Zork's output can
rely on it.

### 23.21.3 `std::zork` at run time

`std::zork` gives a running program Zork's layout, for tools written in Sigma:
a build script, an asset checker, a linker.

```sigma
use[std::zork];

func main[] return[i64] {
    mut r = zork::error["GFX001", "Sprite is 80 pixels wide"];
    r.at["assets/hero.png", 3, 7];
    r.why["A sprite is at most 64 by 64 pixels."];
    r.fix["Split the sprite into tiles."];
    r.book["4.2"];
    zork::report[r];
    return zork::finish[];
}
```

`zork::error` and `zork::warning` make a `Report`; its ops `at`, `banner`,
`note`, `why`, `fix`, `try_code` and `book` fill the rows. `zork::report`
writes it to stderr, `zork::errors[]` and `zork::warnings[]` count what was
reported, and `zork::finish[]` is the exit status: 1 when an error was
reported.

### 23.21.4 The built-in codes are declarations too

The compiler's own catalog, explanations and idioms are `@zork` declarations in
`std::zork`: `std/zork/catalog.sig` (generated from Appendix A),
`std/zork/explain.sig`, `std/zork/idioms.sig` and `std/zork/nouns.sig` (the
built-in types' nouns). The compiler embeds those
files, so Zork's data has one format, the one this section describes.

### 23.21.5 sigdecl: declarations in English

`sigc decl` reads a declaration or a type with the compiler's own parser and
says it in English, as C's `cdecl` does for C:

```
$ sigc decl explain 'type Bytes = own mut slice[u8]'
Bytes is another name for an owned, mutable slice of unsigned 8-bit integers.
$ sigc decl declare 'buf as mutable array of 16 bytes'
mut buf: array[u8, 16];
$ sigc decl c 'char *argv[]'
expr argv: ptr[ptr[u8]];
$ sigc decl to-c 'func strlen[s: ptr[u8]] return[u64]'
uint64_t strlen(uint8_t *s);
```

| Verb | Reads | Writes |
|---|---|---|
| `explain` | Sigma | English |
| `declare` | English (`NAME as TYPE`, `function NAME taking ... returning ...`) | Sigma, checked by parsing it again |
| `print` | Sigma | canonical Sigma |
| `query` | Sigma | the facts Zork reads: kind, mut, owns, arity, effect level, element type |
| `c` | a C declaration | Sigma |
| `to-c` | Sigma | the C declaration of the same shape |

A named type is read through what it names, when the input or the program
declares it: `b: Bytes` is "a Bytes value (an owned, mutable slice of
unsigned 8-bit integers)". C is read with LP64 sizes (`int` is `i32`, `long`
`i64`, `char` a byte); `to-c` says which parts have no C form (a slice, a
result, an optional, a closure). What `declare` and `c` write is parsed again
before it is shown.

Zork uses the same reading in its reports. When S009 (a binding changed that
is not `mut`) or S011 names a declared binding or parameter, a `= decl:` row
says what it is:

```
[Zork][Semantic] error[S009]: Cannot mutate an immutable binding
 --> main.sig:5:9
   |
 5 |     set b = raw[0 until 2];
   |         ^ 'b' is not declared mut
   |
   = decl: b is an immutable binding holding a Bytes value (an owned, mutable
           slice of unsigned 8-bit integers).
   = why:  The binding 'b' was declared without mut, so it cannot change.
   = fix:  Declare 'b' with mut where it is declared, if it needs to change.
   = book: 8.6
```


`declare` reads every sentence `explain` writes, so the two directions are
one grammar (`explain(declare(e)) == e` is tested for every case). It also
reads the shorter forms in the table, and its errors say where the words
stopped: `sigc decl declare 'x as pointr to bool'` is "did you mean
'pointer'? (at 'pointr')".

### 23.21.6 Paragraphs: `std::zork::prose`

The engine that writes Zork's paragraphs (`sig explain`, `sig doc`) is a
library too. A program builds clauses as structure and gets English back:

```sigma
use[std::io];
use[std::zork::prose];

func main[] {
    mut p     = prose::paragraph[];
    expr fill = p.entity["fill", "function", prose::IT];
    expr a    = p.clause[p.intro[fill], "take"];
    p.object[a, p.ident["n"]];
    expr b = p.clause[p.mention[fill], "take"];
    p.object[b, p.ident["out"]];
    expr c = p.clause[p.mention[fill], "take"];
    p.object[c, p.ident["r"]];
    expr d = p.clause[p.mention[fill], "return"];
    p.object[d, p.a["count"]];
    p.write[p.join[[p.leaf[a], p.leaf[b], p.leaf[c], p.leaf[d]]]];
    expr e = p.clause[p.mention[fill], "require"];
    p.complement[e, "that n is positive and at most 10"];
    expr f = p.clause[p.mention[fill], "ensure"];
    p.complement[f, "that the result is between 0 and n"];
    p.write[p.join[[p.leaf[e], p.leaf[f]]]];
    io::print[p.text[], "\n"];
    p.deinit[];
}
```

```
The function fill takes n, out and r and returns a count. It requires that n
is positive and at most 10, and it ensures that the result is between 0 and n.
```

There are three layers:

| Layer | Ops | Does |
|---|---|---|
| Clauses | `clause`, `object`, `indirect`, `complement`, `adverb`, `pp`, `modal`, `tense`, `negate`, `passive`, `perfect`, `progressive`, `imperative`; noun phrases `name`, `ident`, `a`, `the`, `pronoun`, `list`, `include`, `plural`, `poss` | Agreement, auxiliaries ("cannot be used"), do-support ("does not take"), pronoun case, "a" or "an" by sound ("an hour", "a unit", "an SSA value"), lists without the serial comma |
| Discourse | `entity`, `mention`, `intro`, `topic_is` | A mention is a name or a pronoun: a pronoun only when the entity is in focus and no other entity of the same gender competes ("Ada greeted Eve. She liked Eve.") |
| Plans | `leaf`, `words`, `join`, `seq`, `so`, `because`, `but`, `when`, `elab`, `although`, `para`, `append`, `tag`, `schema`, `order` | Relations between clauses ("x was declared without mut, so it cannot change"), one subject for neighbours that share it, one verb for objects that share it ("takes n, out and r") |

`p.schema[name, parts]` and `p.order[name, node]` put tagged messages in
the order an `@zork schema` gives (Section 23.21.1). `p.write` appends a
plan as finished sentences, `p.text[]` returns the text and `p.wrapped[w]`
returns it broken into lines. Text given to a paragraph is borrowed, so
it must outlive the paragraph.

## 23.22 `@decl`: declarations in English

`@decl` writes declarations in the English of Section 23.21.5. A block holds
sentences, each ending in a full stop:

```sigma
@decl {
    Point is a store with 2 fields, x (a 64-bit float) and y (a 64-bit float).
    Bytes is another name for an owned mutable slice of bytes.
    LIMIT is a constant: a signed 64-bit integer equal to 3, known at compile time.
    area is a function that takes w (a signed 64-bit integer) and h (a signed
        64-bit integer), and returns a signed 64-bit integer.
}

func area[w: i64, h: i64] return[i64] {
    return w * h;
}
```

A sentence about a store, a type alias, a constant or a binding is that
declaration. It is checked like any other declaration, and its errors point
at the sentence. A sentence about a function is a **spec**, not a function.
The module must define the function (S113 when it does not), and the
signature must say the same thing (S112 when it does not). Visibility is not
part of a spec. `@decl "..."` before a declaration is the spec of that
declaration, and its name can be left out:

```sigma
@decl "a pure function that takes x (a signed 64-bit integer), and returns a boolean"
pure func is_small[x: i64] return[bool] {
    return x < 3;
}
```

A spec that no longer matches its code is an error, so a spec cannot drift
from the code the way a comment can:

```
[Zork][Semantic] error[S112]: the @decl sentence and the declaration of 'area' disagree
 --> shapes.sig:5:5
   |
 5 |     area is a function that takes w (a signed 64-bit integer), and returns a signed 64-bit integer.
   |     ^
   |
   = note: the sentence says `func area[w: i64] return[i64];`, the code says
           `func area[w: i64, h: i64] return[i64];`
   = decl: area is a function that takes w (a signed 64-bit integer) and h (a
           signed 64-bit integer), and returns a signed 64-bit integer.
   = fix:  change the code or the sentence so they agree
```

### 23.22.1 Adjectives

A definition gives a type an adjective (Inform's `Definition:`). It becomes
a pure function `is_ADJ`, and with `rather than` its opposite too:

```sigma
@decl {
    a number is even rather than odd if it mod 2 is 0.
    a number is small if it is between 0 and 9.
    a Point is near if its x is less than 1 and its y is less than 1.
}
```

This defines `is_even`, `is_odd`, `is_small` and `is_near`. In a definition,
`it` is the value and `its x` is its field `x`. A **condition** is clauses
joined by `and` / `or`. Each clause is `SUBJECT is [not] PREDICATE`. The
predicate is an adjective defined earlier, `positive`, `negative`,
`greater than E`, `less than E`, `at least E`, `at most E`, `equal to E`,
`between E and E`, or a value `E`. A value is built with `plus`, `minus`,
`times`, `divided by` and `mod` from these:

| English | Sigma |
|---|---|
| `3`, `zero`, `x`, `it` | `3`, `0`, `x`, `it` |
| `its x`, `p's x` | `it.x`, `p.x` |
| `the length of s` | `s.len` |
| `item 2 of s`, `the first item of s`, `the last item of s` | `s[2]`, `s[0]`, `s[s.len - 1]` |
| `the area of b` | `area[b]` (a pure function, Section 17.9) |
| `the gcd of a with b`, `the clamp of (x, 0, 9)` | `gcd[a, b]`, `clamp[x, 0, 9]` |
| `the result`, `the old x` | `result`, `old[x]` (postconditions) |

`number` reads as `i64`.

### 23.22.2 Preconditions

`@decl "CONDITION"` before a function is its precondition, the same as
`pre[...]` (Chapter 17):

```sigma
@decl "n is even and n is at least 2"
func half[n: i64] return[i64] {
    return n / 2;
}
```

A call that breaks it is reported like any contract (S081). A condition that
names `the result` or `the old X` is a postcondition, the same as
`post[...]`:

```sigma
@decl "the length of s is at least 1"
@decl "the result is at least the first item of s"
func biggest[s: slice[i64]] return[i64] {
    mut m: i64 = s[0];
    over[i = 0 until s.len] {
        if[s[i] > m] {
            set m = s[i];
        };
    };
    return m;
}
```

A broken contract at run time quotes the sentence:
`Contract violated: @decl "the result is at least the first item of s"`.

### 23.22.3 Phrases and scenarios

A frame verb with `{param}` slots is a **phrase**, written like a Cucumber
expression. Fixed words must appear, and each slot reads a value for its
parameter:

```sigma
store Stock {
    count: i64;
}

@zork frame["a stock of {n} items"]
func stock_of[n: i64] return[Stock] {
    return Stock[count = n];
}

@zork frame["{k} more items arrive"]
func arrive[s: Stock, k: i64] return[Stock] {
    return Stock[count = s.count + k];
}

@zork frame["the stock holds {n} items"]
pure func holds[s: Stock, n: i64] return[bool] {
    return s.count == n;
}

@decl test {
    Feature: stock

    Scenario: deliveries add up
        Given a stock of 3 items
        When 5 more items arrive
        And 2 more items arrive
        Then the stock holds 10 items
        And its count is at least 10
}
```

`@decl test { }` holds Gherkin scenarios over phrases. Each `Scenario:`
becomes an `@test` (Section 27.11), and each line is a step:

| Step | Reads | Becomes |
|---|---|---|
| `Given` (the first) | a phrase whose function returns a value | `mut it = stock_of[3];` |
| `When`, later `Given` | a phrase | `f[...];`, or `set it = f[...]` when the function returns a value |
| `Then` | a condition (Section 23.22.1) | `test::check[COND, "Then ..."];` |
| `And`, `But` | the same as the step before | |

A phrase that returns `bool` is a predicate in any `@decl` condition, and
`is not` negates it. `@zork frame["{a} divides {b}"]` makes
`@decl "3 divides n"` the precondition `pre[divides[3, n]]`. Zork says a
slotted verb with nouns: "To place a sprite at a signed 64-bit integer,
'place' needs a sprite ...".

A parameter that no slot names gets `it`, the scenario's value: `arrive`
receives the stock, and `5` and `2` fill `{k}`. A `Then` that fails prints its
line: `failed: Then the stock holds 2 items`. Phrases come from the frames of
the module and of its imports. A step that no phrase reads is P039, at the
word where the closest phrase stopped, with the phrases in a note:

```
[Zork][Parse] error[P039]: @decl cannot read this sentence: did you mean 'stock'? (at 'stok')
 --> stock_test.sig:6:17
   |
 6 |         Given a stok of 3 items
   |                 ^ the phrases here: 'a stock of {n} items'
```

### 23.22.4 Words

The word list is closed. It is sigdecl's grammar (one table, read and
written, in `zork/sigdecl/grammar`), the adjectives defined so far, and the
nouns from `@zork noun` (Section 23.21.1), in this module and in the modules
it imports. With `@zork noun["Vec2", "plane vector", ""]` in the module,
`a slice of plane vectors` reads as `slice[Vec2]`. After `use[geo]` it reads
as `slice[geo::Vec2]`, the importer's name for the type. An exported `@decl` block goes into the module's interface as written, and
an importer reads it again, so every declaration it makes is visible there.
A sentence that does not read is P039, at
the word where reading stopped, with the word it is one letter away from
when there is one. That holds for type words too: `a slice of strngs` is
"did you mean 'string'?", not an unknown type:

```
[Zork][Parse] error[P039]: @decl cannot read this sentence: did you mean 'float'? (at 'flaot')
 --> shapes.sig:3:72
```

# Chapter 24: Projects and Builds

A Sigma project is a directory with a `SIGMA.toml` at its root. Its build
is a Sigma program, `build.sig`, that `sigc` compiles and runs. The program
describes targets and commands, and `sigc` executes that description with
caching and parallelism. The project's other everyday commands (`sigc
test`, `sigc fmt`, `sigc nit`, and any task the project defines) are
ordinary Sigma programs too: the compiler ships no build language, test
runner, formatter or linter of its own, only the defaults in the standard
library that a project may replace (Section 24.6.2).

Dependency management (fetching packages, version solving, lock files,
registries and publishing) belongs to Haul, the planned package manager.
Haul is not implemented; its design is in Appendix D.1.

## 24.1 Overview

| File at the project root | Role |
|---|---|
| `SIGMA.toml` | Marks the project root; mode, default target and optimization, cache limits, pointers to tool rules (Section 24.2) |
| `build.sig` | The build program: targets, steps and tasks (Sections 24.3–24.8) |
| `build.sigs` | A build script instead of a build program: `sigc build` runs it as `sigc run` would (Section 24.3) |
| `tests.sig` / `test.sig` | The project's test program for `sigc test` (Section 27.2) |
| `NAME.sig` / `NAME.sigs` | The program `sigc NAME` runs (Section 24.6.2) |
| `nit.rules`, `fmt.rules` | Settings for `sigc nit` and `sigc fmt` (Sections 24.2, 27.12, 27.13) |
| `.sigma-cache/` | Build runners, compiled modules, tool results (Section 24.10) |

## 24.2 `SIGMA.toml`

The nearest `SIGMA.toml` at or above a source file's directory governs that
file; `--root DIR` names the project root explicitly. The toolchain reads
these tables and keys:

| Key | Meaning |
|---|---|
| `[sigma] mode` (or `[build] mode`) | The global mode (Section 18.2.4) |
| `[sigma] target` (or `[build] target`) | The default target triple (Section 30.2), and the default `arch` of a build file's targets |
| `[build] optimize` | The default optimization level: `"O0"`, `"O1"`, `"O2"` or `"Os"` (which maps to `-O1`) |
| `[build] debug` | `true` compiles with debug information (`-g`) |
| `[build] jobs` | The default `-j`; `SIGMA_JOBS` overrides it |
| `[build] linker` | `"sigld"` or `"cc"` (`--linker`) |
| `[build] lib_dirs` | An array of module and library search directories (`-L`), relative to the `SIGMA.toml` |
| `[build] libs` | An array of libraries to link (`-l`) |
| `[build] link` | `"static"` (the default), `"dynamic"` or `"pie"` |
| `[build] libc` | `true` or `false`: `--libc` or `--no-libc` |
| `[build] runtime` | `"default"` or `"none"` (`--runtime none`) |
| `[checks] bounds`, `contracts` | `false` removes the bounds checks or the contract checks (Section 27.6); both default to `true` |
| `[checks] deny_unchecked`, `report`, `unsafe_pointers`, `unsafe_union_cast` | `true` is `-Z deny-unchecked`, `-Z report-checks`, `-C unsafe-pointers` or `-C unsafe-union-cast` (Section 27.6) |
| `[comptime] max_ops`, `max_depth` | The limits of compile-time evaluation (`-Z cte-ops`, `-Z cte-depth`) |
| `[profile.MODE] optimize`, `debug` | The optimization level and debug information of a build mode: `debug`, `release`, `size` or `profile` (Section 24.4) |
| `[build.cache] gc`, `gc_interval`, `max_age_days`, `max_generations`, `max_size` | The build cache's collection policy (Section 24.10) |
| `[nit] rules` | The nit rules file, or an array of them, relative to the `SIGMA.toml`; default `nit.rules` beside it when present (Section 27.13) |
| `[nit]`, `[nit.config]` | Lint levels and lint settings written inline; applied after the rules files |
| `[fmt] rules` | The fmt rules file, or an array of them; default `fmt.rules` beside it when present (Section 27.12) |
| `[fmt.config] ignore` | Paths the formatter skips, written inline; applied after the rules files |
| `[zork] prose` | `true` prints a diagnostic's explanation as a paragraph (Section 23.12.1) |
| `[zork] max_errors` | The number of errors after which a compilation stops; `0` is no limit |
| `[zork] traces` | `false` removes error-return traces (Section 23.5.1) |
| `[zork] format` | `"text"` or `"json"` |

```toml
[build]
optimize = "O2"
lib_dirs = ["vendor/lib"]

[checks]
contracts = false

[profile.release]
debug = true
```

A setting is the default of a command-line option, and the option wins where
both are given. `-C bounds-check=on`, `-Z contract-on`, and the `=off` form of
the other check options restore what `[checks]` changed. `--no-settings`
ignores every key of the table above except the mode, the target,
`optimize`, `[zork] prose`, the cache policy, and the tools' rules.

The `SIGMA.toml` that governs the root module supplies the settings of the
whole program, including the modules it imports. A nested `SIGMA.toml`, such
as a vendored package's, cannot remove a check from the program. It can keep
one for its own modules that the root file removed. A `--whole` compilation
uses the root file's settings alone.

`debug`, `link`, `libc`, `runtime` and `libs` apply to a program compiled by
name. A target of a build file states its own link, and takes its level and
debug information from its mode. `[profile.MODE]` changes what a mode means;
`sigc --profile MODE FILE` compiles a single program with a mode's level.

An unknown key in one of these tables has no effect and is warning D055, as
is a table one letter away from one of them (`[check]`). Other tables are
allowed and ignored, so a project can record its own metadata, for example:

```toml
[project]
name = "sigma-lang"
edition = "PRE-1-0"
```

A syntax error in `SIGMA.toml`, a setting of the wrong kind, or a rules
file that does not exist is D047.

A rules file is TOML with the keys of the table that points to it, without
the table's name: a `nit.rules` file holds lint levels at its top and its
settings under `[config]`; a `fmt.rules` file holds `ignore = [...]`.

## 24.3 `build.sig`: builds as Sigma programs

A Sigma build file is an ordinary Sigma program
named `build.sig`. Its `main` declares the targets through the standard
library's `std::build::plan` and calls `plan::emit[]`. `sigc --build`
compiles the program, runs it, and executes the build graph it emits:

```
build.sig ──sigc──> runner ──runs──> plan ──sigc executes──> binaries
```

No external build language is required: write `build.sig`, run
`sigc build`, get binaries.

`sigc build [target ...]` builds the project at the root (the nearest
directory with a `SIGMA.toml`, else the working directory). When the root
has a `build.sigs`, that script is run, as by `sigc run`, with the
arguments; otherwise `build.sig` is compiled and run as described below.
`sigc --build` always runs a build program, and takes a path:

```bash
sigc build                      # the project's build, every target
sigc --build                    # ./build.sig, every target
sigc --build kernel             # one target and what it depends on
sigc --build path/to/project    # the build.sig in that directory
sigc --build other.sig          # another build program
sigc --build -j 4 --force       # four jobs at a time, ignoring the cache
sigc --build --plan             # print the build graph only
```

Paths in a build program are relative to the file's directory, which is
also where the build runs.

The smallest possible build file:

```sigma
use[std::build::plan];

func main[] {
    expr t = plan::target["target"];
    t.source["kernel.sig"];
    t.arch["aarch64"];
    plan::emit[];
}
```

The compiled program is the **runner**. It is cached as
`.sigma-cache/build/<stem>.runner` next to the build file and compiled again
only when `sigc` itself changes or a file its last compilation read changes:
the build file, a module it imports, or `std::build`. Editing `build.sig`
therefore rebuilds the runner on the next `sigc --build`, and an unchanged
one starts at once. `sigc` runs the runner with the build file's directory,
its name, and the default architecture (Section 24.4), and reads the graph
it writes.

Because the build language is Sigma itself, everything a programmer already
knows applies: functions, conditionals, loops, modules, the standard
library, and Zork diagnostics. A mistake in the build program is an
ordinary compile error, reported at its line before anything is built. The
build graph's own checks (Section 24.11) run when `plan::emit[]` is called,
and a failed check stops the build before any target starts.

A build file without `func main` is D043. The declarative form of earlier
versions, `build name { ... }`, is no longer Sigma; the parser reports it as
one P001 that names this section.

## 24.4 Targets and properties

`plan::target[name]` declares one output artifact and returns its
`plan::Target`. The name becomes the node in the build graph, and a second
target with the same name is D044:

```sigma
use[std::build::plan];

func main[] {
    expr kernel = plan::target["kernel"];
    kernel.source["src/kernel.sig"];
    kernel.output["kernel.bin"];
    plan::emit[];
}
```

Properties are set by calling the target's operations. The common ones:

```sigma
use[std::build::plan];

func main[] {
    expr app = plan::target["app"];
    app.sources[plan::of[["main.sig", "math.sig"]]];
    app.output["app"];
    app.arch["x86_64"];         // x86_64 | aarch64 (alias arm64) | riscv64
    app.os["linux"];            // linux | darwin | windows | baremetal
    app.mode["release"];  // debug | release | size | profile
    plan::emit[];
}
```

| Operation | Values | Default | Meaning |
|---|---|---|---|
| `source[p]`, `sources[list]` | path, `plan::List` | required | Input `.sig` files (each call replaces the earlier ones) |
| `compile[p]` | path | none | One more source, after `source` (Section 24.6) |
| `output[p]` | path | target name | Output artifact path |
| `arch[a]` | `x86_64`, `aarch64`, `arm64`, `riscv64` | host | Selects the sigIL backend (Chapter 30) |
| `os[o]` | `linux`, `darwin`, `windows`, `baremetal` | `linux` | Completes the target triple |
| `mode[m]` | `debug`, `release`, `size`, `profile` | `debug` | `-O0 -g`, `-O2`, `-Os`, `-O2 -g` respectively, unless `[profile.MODE]` says otherwise (Section 24.2) |
| `depends[t]` | a `Target` | none | Built first (Section 24.5); call once per dependency |
| `include[d]` | path | none | One more module search directory (like `-L`) |
| `entry[name]` | name | none | The symbol `_start` calls (Section 24.7) |
| `test[on]` | `true`, `false` | `false` | A `std::test` build of the sources (Section 27.11) |
| `harness[f]` | name | none | A test build whose cases go to this function (Section 27.11.6) |

Calling a setter again replaces the earlier value. A value of the wrong
kind is a type error in the build program; a string with an unknown value
(`arch["sparc"]`, `mode["fast"]`) is D043 when the plan is emitted.
`os["darwin"]` and `os["windows"]` are D046 until sigil emits their object
formats. sigil has no size-specific optimization level, so `size` compiles
at `-O1` for now.

The default architecture is the `target` of the nearest `SIGMA.toml` above
the build file, else the host. `t.value["arch"]` reads back what a target
was given (an empty string when the property was never set, since defaults
are applied when the plan is emitted), and `t.name[]` is its name.

`arch` and `os` compose into the GNU-style triples of Section 30.2:
`arch["riscv64"]` with `os["linux"]` targets `riscv64-linux-gnu`. 

`plan::List` is the list type of build programs: `plan::list[]` is an empty
one, `plan::of[[...]]` makes one from strings, `l.push[s]` and
`l.extend[other]` add to it, and `plan::concat[a, b]` joins two.
`plan::join[[...]]` concatenates strings into one.

## 24.5 The build graph

Targets declare dependencies on other targets, and the declarations form a
directed acyclic graph:

```sigma
use[std::build::plan];

func main[] {
    expr boot = plan::target["bootloader"];
    boot.source["boot.sig"];
    boot.freestanding[true];
    expr drivers = plan::target["drivers"];
    drivers.sources[plan::of[["uart.sig", "timer.sig"]]];
    expr kernel = plan::target["kernel"];
    kernel.source["kernel.sig"];
    kernel.depends[boot];
    kernel.depends[drivers];
    plan::emit[];
}
```

```
bootloader ──┐
             │
drivers ─────┼──> kernel
```

Semantics:

- A target builds only after its dependencies succeed.
- Independent targets compile in parallel: the graph feeds directly into
  the parallel frontend described in Section 28.3, where purity is the
  unit of parallel compilation.
- The graph must be acyclic. A cycle is D045, naming the targets on it,
  and so is a target that depends on itself.

A target whose sources define no `main` (and that names no `entry` and
calls no `linked[]`) is a raw library. Its modules are compiled one by one,
exactly as a program's are (Section 18.12), but there is no root and no
link: the result is each module's interface and object in the module
cache. Its artifact is a **manifest**, `<output>.lib`, one line per
module in import order. (A packaged library built with `plan::library` or
`sigc build --lib` instead gets the `libN.manifest` and `libN.iface` bundle
described in Section 24.9.)

```
# sigma-lib amd64 -O2
std.io  /src/lib/std/io.sig  <cache>/std.io.<K>.sigi  <cache>/std.io.<K>.o
```

The first line names the target the manifest was built for; `sigc`
refuses a manifest built for another one. A target that depends on a raw
library is given its manifest (`sigc --lib <output>.lib`); a packaged
library is given `libN.manifest` (Section 24.9). It reads the library's
interfaces, links the library's objects, and never compiles the library's
source: `use[std::io]` in the dependent resolves to the interface the
manifest names, whether it is found through the library's source
directories or by its canonical name alone. A library's sources are
therefore needed to build it, not to use it.

Caching follows from determinism. The key for each node is a
cryptographic hash over its source contents, the compiler version, and the
resolved configuration; unchanged nodes are skipped without recompilation,
the same principle as the incremental compilation of Section 28.3.3.
Because every input is hashed and the compiler is deterministic, identical
inputs produce identical outputs: builds are reproducible by construction.
Each artifact records its provenance — compiler version, target, and
optimization settings — as build metadata.

In `sigc`, the cache lives in `.sigma-cache/` next to the build file. A
target's key is a SHA-256 hash over four things:

- its configuration, as the build program emitted it;
- the identity of the compiler, backend, and runtime;
- the keys of the targets it depends on;
- the contents of every file its last compilation read: sources, imported
  modules, `SIGMA.toml` files, embedded files, and the linker script.

The key does not depend on how the build program computed the
configuration, only on the result: two build programs that emit the same
graph share the same cache entries.

Inside a target, each module has its own key (Section 18.12.2), stored
under `.sigma-cache/mod/<arch>/<module path>.{key,sigi,sigil,o}`. A target
whose key changed recompiles only the modules whose keys changed. Neither
key ever uses a file's modification time.

A target that uses `use header` or `internc` is always rebuilt, and so is
every header module, since the C files they include are not tracked. Provenance is a `.sigma.provenance`
section in each linked binary.

`sigc` compiles each target as a separate compilation, so independent
targets run in parallel up to `-j` (by default, the number of CPUs). A
failed target is D048, after its own diagnostics; targets at later levels
are not started.

`sigc build -v` ends with a paragraph on what the build did: "sigc and sigil
were built, and the other 86 targets were up to date. The slowest was sigc at
28.0 s.", or after a failure "tool failed, so 2 targets were not built."

## 24.6 Actions and programmability

A target can be given its sources one call at a time with `compile[...]`,
and `linked[]` makes it a program with an entry point even without a
`main` (Section 24.7):

```sigma
use[std::build::plan];

func main[] {
    expr kernel = plan::target["kernel"];
    kernel.compile["kernel.sig"];
    kernel.linked[];
    plan::emit[];
}
```

Because the build file is an ordinary program, reusable logic is a plain
function, a loop is a loop, and a decision is an `if`:

```sigma
use[std::build::plan];
use[std::core::strings];

func add_example[name: str, arch: str] {
    expr t = plan::target[plan::join[[name, "_", arch]]];
    t.source[plan::join[["examples/", name, ".sig"]]];
    t.arch[arch];
    t.mode["release"];
}

func main[] {
    expr arches: array[str, 3] = ["x86_64", "aarch64", "riscv64"];
    over[i = 0 until 3] {
        add_example["hello", arches[i]];
    };
    expr kernel = plan::target["kernel"];
    kernel.source["kernel.sig"];
    if[strings::equal[kernel.value["os"], "baremetal"]] {
        kernel.include["arm"];
    };
    plan::emit[];
}
```

The build program can
use any module, read files (`std::fs`), look at the environment
(`std::process::env`) or run a program to ask a question
(`std::process::cmd`, Section 25), all before it emits the graph. What it
emits is only a description: the targets compile, and the commands of
Section 24.6.1 run, when `sigc` executes that description, so they are
cached and run in parallel no matter how the program computed them.

### 24.6.1 Commands and tools

Not every artifact comes from Sigma source. A build file runs any other
program as a **step** of a target, added with `run`:

```sigma
use[std::build::plan];

func main[] {
    expr tables = plan::target["tables"];
    tables.run[plan::of[["tools/gen.sh", "grammar.txt", "tables.sig"]],
               plan::of[["grammar.txt"]],     // inputs
               plan::of[["tables.sig"]]];     // outputs
    plan::emit[];
}
```

The first list is the command: the program, then its arguments. A program
written with a `/` is relative to the build file's directory. One written
without a `/` is looked up on `PATH`. The second and third lists are the
files the step reads and writes; `plan::list[]` is none.

A step can also be built one piece at a time. `step[]` returns a
`plan::Step` with `arg`, `args`, `input`, `inputs`, `output` and `outputs`,
and `tool[t]`, which stands for target `t`'s output path. A target used as
a tool also becomes a dependency (Section 24.5), so a Sigma program built
by the same file can serve as a tool:

```sigma
use[std::build::plan];

func main[] {
    expr gen = plan::target["gen"];
    gen.source["tools/gen.sig"];
    expr tables = plan::target["tables"];
    expr s = tables.step[];
    s.tool[gen];
    s.arg["grammar.txt"];
    s.arg["tables.sig"];
    s.input["grammar.txt"];
    s.output["tables.sig"];
    plan::emit[];
}
```

A target that runs steps is a **command target**. It compiles nothing, so
it takes no source and no compile property, only `depends`; giving it one
is D043. A command target cannot serve as a tool either (D043), and a step
that runs its own target is D045. Steps come from functions and loops like
anything else:

```sigma
use[std::build::plan];

func assemble[t: plan::Target, m: str] {
    expr src = plan::join[[m, ".s"]];
    expr obj = plan::join[[m, ".o"]];
    t.run[plan::of[["nasm", "-f", "elf64", src, "-o", obj]],
          plan::of[[src]], plan::of[[obj]]];
}

func main[] {
    expr objects = plan::target["objects"];
    expr parts: array[str, 2] = ["lexer", "parser"];
    over[i = 0 until 2] {
        assemble[objects, parts[i]];
    };
    plan::emit[];
}
```

The steps of one target form a graph of their own. A step waits for the
earlier steps whose outputs it reads. Steps that do not wait for each
other run in parallel, within the same `-j` bound as targets. A step
runs in the build file's directory, with the environment `sigc` was
started with. Its output and errors are shown when it finishes.

Two helpers build file lists:

- `plan::glob["dir/*.sig"]` is the sorted list of paths matching a pattern.
  Only the last component may hold `*` (D043 otherwise). Names starting
  with `.` match only a pattern that starts with `.`.
- `plan::lines["file"]` is the file's lines as a list. Surrounding
  whitespace is dropped, and empty lines and lines starting with `#` are
  skipped.

Both read relative to the build file's directory. A missing directory or
file is D039.

Each step is cached like a target (Section 24.5). Its key is a SHA-256
hash over its command, its inputs' contents, the contents of the program
it runs, and the paths of its outputs. The keys are kept under
`build/.steps/step/<target>/` (with the targets' own records,
`build/.steps/<target>.key`, next to the outputs they describe, so that
clearing `.sigma-cache` does not rebuild up-to-date outputs). A step whose key is unchanged and whose
outputs all exist does not run, and `--force` runs it anyway. Outputs
are not hashed, so deleting one is how to make a single step run again.
The key of a command target combines its steps' keys, so dependents
rebuild when any step's inputs change.

An input that is missing when its step is about to run is D039. A step
that exits with a non-zero status fails its target, which is D048. A step
that succeeds without writing one of its outputs is D050. Either way the
target's remaining steps and the later levels are not started.

### 24.6.2 Tasks

A task is a named command that is not part of the build graph:

```sigma
use[std::build::plan];

func main[] {
    plan::task["deploy", plan::of[["sh", "tools/deploy.sh"]]];
    plan::emit[];
}
```

`sigc deploy staging` runs `sh tools/deploy.sh staging`: the command, with
the rest of the command line appended, from the build file's directory.
Its exit status is `sigc`'s. A task is never cached and builds nothing
first. A build file may declare tasks and no targets. Two tasks with one
name are D044, and a task with an empty command is D043.

`sigc NAME [args...]` looks for NAME in this order, from the project root
(the nearest directory above the working directory with a `SIGMA.toml`, else
the working directory):

1. `<root>/NAME.sigs`, run as by `sigc run`;
2. `<root>/NAME.sig`, compiled and run (`tests.sig` or `test.sig` for `test`);
3. the task NAME in `<root>/build.sig`;
4. for `fmt`, `nit` and `test`, the toolchain's default program.

When none of these exists, `sigc` reports `no NAME task` and exits with 2.
`sigc build` keeps its own order (Section 24.3).

## 24.7 Linking, freestanding, and boot images

Final layout can be described in the build file. A linker script may be
referenced with `t.linker_script["kernel.layout"]`, or the sections placed
directly:

```sigma
use[std::build::plan];

func main[] {
    plan::section[".text", 1048576];     // every target without its own layout
    expr kernel = plan::target["kernel"];
    kernel.source["kernel.sig"];
    kernel.section[".text", 2097152];    // this target only
    plan::emit[];
}
```

`plan::section[name, address]` applies to every target that has neither
sections of its own nor a linker script. `t.section[name, address]`
applies to that target only. Each places a section at an address.

This matters most where Sigma goes lowest: kernels, bootloaders, and
embedded devices. Freestanding targets drop every OS assumption:

```sigma
use[std::build::plan];

func main[] {
    expr kernel = plan::target["kernel"];
    kernel.source["kernel.sig"];
    kernel.freestanding[true];
    kernel.runtime["none"];
    kernel.entry["kmain"];
    plan::emit[];
}
```

- no libc and no dynamic linker;
- no operating-system-dependent startup: the `_start` protocol of Section
  30.5.4 is emitted only if the target defines an entry;
- no runtime library unless one is linked explicitly (Chapter 31).

`os["baremetal"]` implies `freestanding[true]`. A freestanding target with
`entry["kmain"]` gets a `_start` that calls `kmain` and exits with its
result. Without an entry, no `_start` is emitted; the ELF entry point is
`main` if the program defines one, and address 0 otherwise.
`runtime["none"]` leaves out the Sigma runtime, so any call the program
makes into it (a panic path, `io::out`) is an unresolved symbol at link
time. A freestanding target with `extern_c` is D046.

The parts of a boot image are a bootloader and a kernel, each either a
source path (`bootloader_src`, `kernel_src`) or another target
(`bootloader`, `kernel`). A source path becomes an implicit freestanding
target named `<image target>.bootloader` (or `.kernel`), which inherits
the image's `arch`, `os` and mode. The image is each part's loadable
bytes, padded to a 512-byte sector, in that order. A target with a part
but no `image` is D043, and so is a target that sets `image` together
with a source. A whole boot image is one more target whose inputs are
other targets' outputs:

```sigma
use[std::build::plan];

func main[] {
    expr os = plan::target["os"];
    os.bootloader_src["boot.sig"];
    os.kernel_src["kernel.sig"];
    os.image["disk.img"];
    plan::emit[];
}
```

## 24.8 C interoperability in builds

Sigma builds link against C libraries through the normal FFI paths of
Chapter 26:

```sigma
use[std::build::plan];

func main[] {
    expr app = plan::target["application"];
    app.source["app.sig"];
    app.extern_c["libc"];
    app.extern_c["graphics"];
    plan::emit[];
}
```

The listed libraries remain external: they are linked, never rebuilt. When
C source should become part of the build instead, `internc` blocks
(Section 26.4.1) compile it through Sigma's own C frontend, sigcc, into
sigIL — so even mixed C/Sigma projects need no external C build system.

## 24.9 Libraries

`sigc build --lib` packages Sigma source as a library that other programs
link without its source:

```bash
sigc build --lib src/mylib.sig -o dist --name mylib            # libmylib.a, libmylib.iface, libmylib.manifest
sigc build --lib src/mylib.sig -o dist --name mylib --dynamic  # ... and libmylib.so
sigc app.sig --lib dist/libmylib.manifest -o app             # link against it
```

The `libmylib.iface` bundle holds the module interfaces (Section 18.12)
that a user of the library compiles against; the manifest names the
archive, the interface bundle and the modules they provide. With
`--dynamic`, `sigc --dynamic` links the shared object instead of the
archive. A build program declares the same thing with
`plan::library[name, source, dir]`, which returns a target like
`plan::target`.

## 24.10 The build cache

Everything `sigc` can reuse lives in `.sigma-cache/` beside the project
root: build runners, compiled module objects and interfaces, and the result
caches of `sigc test`, `sigc fmt` and `sigc nit`. The standard library's
modules are compiled once into a shared cache per architecture and reused
by every project. Entries are written atomically, so a build interrupted at
any point leaves a usable cache, and concurrent builds share it safely.

The cache collects itself: at most once per `gc_interval` seconds, a build
drops entries older than `max_age_days`, keeps at most `max_generations`
older versions of each entry, and shrinks the tree under `max_size` MiB.

| `[build.cache]` key | Environment | Default |
|---|---|---|
| `gc` | `SIGMA_CACHE_GC` | `true` (set `false` or `0` to switch collection off) |
| `gc_interval` | `SIGMA_CACHE_GC_INTERVAL` | `3600` seconds |
| `max_age_days` | `SIGMA_CACHE_DAYS` | `7` |
| `max_generations` | `SIGMA_CACHE_GENERATIONS` | `3` |
| `max_size` | `SIGMA_CACHE_MAX` | `2048` MiB |

The environment overrides the file. `sigc cache` manages caches by hand:

```bash
sigc cache stats  [--all] [dir]             # sizes by part of each .sigma-cache
sigc cache gc     [--all] [--dry-run] [dir] # collect now
sigc cache clean  [--all] [--dry-run] [dir] # remove caches no build is using
sigc cache verify [--all] [dir]             # check commit markers against members
```

`--all` acts on every `.sigma-cache` below `dir` instead of only its own.

## 24.11 Error codes

A build program is checked like any Sigma program: a mistake in it is an
ordinary compile error, reported at its line. The build graph it emits is
checked with driver codes (Appendix A.5), not H codes:

| Code | Scenario |
|---|---|
| D039 | A source, include directory, linker script, `glob` directory, `lines` file, or step input in the build file is missing |
| D043 | Invalid build program or graph: no `func main`, an unknown value, a target with no source, a compile property on a command target, a command target used as a tool, a boot-image part without `image`, a bad glob pattern, a `files_at` rule without a setting |
| D044 | Duplicate build target |
| D045 | Build graph cycle (through `depends` or a step that runs its own target) |
| D046 | Unsupported configuration (`os`, or a freestanding target with `extern_c`) |
| D047 | Invalid `SIGMA.toml` |
| D048 | A target's compilation, link, or build step failed (its own diagnostics come first) |
| D050 | A build step succeeded without writing one of its declared outputs |
| D052 | Per-file build settings: two sources set one key to different values, or an unknown or malformed setting |
| D055 | Unknown setting in a `SIGMA.toml` table of the toolchain (a warning; Section 24.2) |

## 24.12 Per-file build settings

A target compiles every source with the same settings, unless a file says
otherwise. Each source file is its own compilation unit (Section 18.12), so
one file can be built differently from its neighbours, and the cache key of a
file includes its settings.

A file states its own settings in an `@build[...]` line, before its
declarations:

```sigma
@build[opt = O2]

export func checksum[data: slice[u8]] return[u32] { ... }
```

A build program states settings for many files at once with a target's
`files_at[pattern, settings, line]`. The pattern is relative to the build
file; `*` matches within one directory, `**` across directories, `?` one
character. Each setting is `key=value`, and `line` is the build file line a
D052 conflict names; `@line[]` (Section 22) is the line it is written on:

```sigma
use[std::build::plan];

func main[] {
    expr app = plan::target["app"];
    app.compile["main.sig"];
    app.files_at["hot/*.sig", plan::of[["opt=O2"]], @line[]];
    app.files_at["debug/**.sig", plan::of[["opt=O0"]], @line[]];
    plan::emit[];
}
```

| Setting | Values | Meaning |
|---|---|---|
| `opt` | `O0`, `O1`, `O2` | The file's optimization level |
| `debug` | `On`, `Off` | Debug information (`-g`) for the file; `@ctx[].debug` in it follows |
| `bounds` | `Checked`, `Unchecked` | The runtime bounds checks of indexing (R001); `Unchecked` is `-C bounds-check=off` for this file (Section 27.5.1) |
| `contracts` | `On`, `Off` | Contract checks (Chapter 17); `Off` is `-Z contract-off` for this file |
| `simd` | `Base`, `Avx2` | On amd64, `Avx2` lets the backend use 32-byte vectors; other targets ignore it |

A setting changes only the file it applies to. A file built with
`bounds = Unchecked` has no bounds checks, while the files that call it keep
theirs. `debug = On` in a release build gives that one file debug
information. A file's setting also overrides the command line in both
directions: `bounds = Checked` puts the checks back in a file of a program
built with `-C bounds-check=off`.

The settings are defined by the standard library, not by the compiler:
`std::build` (`sigma/lib/std/build.sig`) declares one `store[enum]` per
setting, whose name in lower case is the key and whose variants are the
values (`store[enum] Opt { O0; O1; O2; }` is `opt`). The compiler reads
that module to check a setting, and a program can use the same enums
(`build::Opt.O2`, `build::describe[...]`).

The command line's `-O` and the target's mode are only the default. The
file's settings are the union of every `files_at` rule that matches it and
its own `@build[...]`. When two of them set one key to different values, the
compilation fails with D052, naming both places; nothing silently wins. Two
sources that agree are fine. An unknown key or value is D052 as well.

Settings apply to separately compiled modules. Under `--whole` (one process
for the whole program) only the root file's `@build[...]` applies, to the
whole program.

# Part V — The Standard Library and Interoperability

# Chapter 25: The Standard Library

Sigma ships with a standard library that provides I/O, memory management,
filesystems, processes, threads and concurrency, networking, text and data
formats, compression, cryptography and more. The library is implemented in
Sigma itself, using `@sigil` and `@asm` blocks at system call boundaries,
and is portable across x86-64, AArch64 and RISC-V Linux.

The standard library is named **libsig**. It does not depend on libc,
except when a program uses the C ABI for FFI (Chapter 26); it makes
system calls directly from `@sigil` blocks. libsig ships prebuilt as a
static library and as a shared library (`libsig.so`); programs link it statically by default (Section 25.4).

## 25.1 Design principles

| Principle | Description |
|---|---|
| Self-hosted | The stdlib is written in Sigma and compiled by the Sigma compiler; no C code |
| Cross-platform | `@sigil` blocks abstract architecture-specific syscall conventions; the same `.sig` source compiles for x86-64, AArch64, and RISC-V |
| No libc dependency | The stdlib talks to the OS directly through asm and sigIL at syscall boundaries; the compiler never links against libc unless the user explicitly requests C FFI |
| Prebuilt | The stdlib ships as `libsig.a` and `libsig.so` with module interfaces, so programs never recompile it |
| Broad | POSIX-like system access plus formats, compression, cryptography and HTTP, with no foreign code |
| Importable everywhere | Every stdlib module is declared `mode[functional]`: declarations only, no initialization code, so a module of any mode may import it (Section 18.2.3) |
| Explicit allocation | Every allocating API takes an allocator or returns an owned value; there is no hidden global heap |

## 25.2 Standard library modules

The stdlib (libsig) is organized in layers; each depends only on the ones
below it (`core` is the bottom). `std::io`, `std::fs`, `std::net`,
`std::time`, `std::thread` and `std::fmt` are small hub modules that
re-export the names of their subdirectory, so `use[std::io]` and
`io::println[...]` read the same as ever:

```
std/
├── core/         # freestanding: types, errors, integers, math, floatconv, memory,
│                 #   bytes, endian, slices, strings, order, option, result
├── alloc/        # allocator interface; arena, fixed, page, pool, slab, general, heap
├── platform/     # the OS and machine boundary (after musl's arch/<arch>)
│   ├── syscall/      # syscall0..6, 325 named calls, errno, POSIX emulations
│   ├── linux/        # constants, per-arch layouts and syscall numbers, signals, auxv, clone
│   ├── virtual_memory/ # mmap family, regions, executable memory
│   ├── atomic/       # native atomics with memory orderings
│   ├── concurrency/  # per-arch stack switching for tasks
│   └── ffi/          # c_abi, libdl
├── collections/  # vector, hashmap, hashset, stack, queue, ring, tree, stringmap, text
├── io/           # fd, stdio, print, reader, writer, buffered, terminal;
│                 #   concurrency runtimes: threaded, tasks, pool, endpoint, cancel
├── fs/           # error, file, dir, stat, link, path, stream, ignore
├── sync/         # atomic, mutex, rwlock, semaphore, channel, shared, thread
├── process/      # args, env, cmd (spawn), proc (parallel pool), chain (pipes), pty, progress
├── time/         # clock, civil dates, RFC 3339
├── net/          # address, socket, tcp, udp, unix, resolve (DNS), url, ipnet, tls, async
├── http/         # HTTP/1.x codec, server, client, server-sent events
├── fmt/          # brace and percent formatting into any writer
├── text/         # regex, IDNA/Punycode, diff
├── encoding/     # JSON, TOML, YAML, XML, INI, CSV, HTML over one document tree
├── comp/         # deflate, zlib, gzip, zstd, brotli, xz/LZMA, bzip2, snappy, LZ4, checksums
├── crypto/       # hashes, MACs, ciphers, AEADs, KDFs, signatures, key exchange, TLS 1.3, X.509
├── num/          # big integers, pseudo-random generators
├── db/, git/     # an atomic key-value store; the git index format
├── uuid          # UUID generation and parsing
├── test/, build/ # std::test and its harness; std::build's planning API (Chapters 24, 27)
├── nit/, syntax/ # the linter and the frontend-as-a-library (Chapter 27)
└── zork/, script # diagnostics for user programs (Chapter 23); SigScript helpers
```

Two more libraries ship beside `std`: `term` (`sigma/lib/term`), a
terminal UI toolkit (colors, styles, layout, widgets, Markdown and diff
views), and `gba` (`sigma/lib/gba`), the Game Boy Advance hardware library
for the freestanding ARMv4T target (Chapter 30).

## 25.3 `@sigil` blocks — the cross-platform abstraction

`@sigil` blocks are the only place where architecture-specific code appears
in the stdlib. They provide a uniform interface to system calls:

```sigma
// std/platform/syscall/calls.sig (generated): the portable form
isolated func sys_write[a1: i64, a2: i64, a3: i64] return[i64] = @sigil {
    %a1 = arg a1
    %a2 = arg a2
    %a3 = arg a3
    %r = syscall write %a1, %a2, %a3   // portable: named, not numbered (Section 29.10)
    ret i64 %r
};
```

The block names the operation, not the ABI mechanics: the backend supplies
the syscall number, register convention and instruction for each target.
The x86-64 backend emits `mov eax, 1; syscall`, AArch64 `mov x8, #64;
svc #0`, RISC-V the `ecall` sequence.

When a target needs a sequence of its own, a function has one `@asm` body
per architecture, and the compiler picks the one for the target (Section
15.8). This is how the number-at-run-time forms are written:

```sigma
// std/platform/syscall/syscall.sig
isolated func syscall6[nr: i64, a1: i64, a2: i64, a3: i64, a4: i64, a5: i64, a6: i64] return[i64] = @asm x86_64 {
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov rdx, rcx
    mov r10, r8
    mov r8, r9
    mov r9, [rsp+8]
    syscall
};
// ... one body each for aarch64 and riscv64
```

How `@sigil` works:

1. The compiler parses the `@sigil` block as sigIL (Sigma Intermediate
   Language, Chapter 29), not as assembly. It contains named low-level
   operations that every backend knows how to lower.
2. The backend translates the sigIL to machine code for the target
   architecture.
3. There is no inline assembly in the portable path; `@asm` bodies are the
   explicit, per-architecture exception.

Cross-platform: the compiler selects the `@asm` body for the target being
compiled (`-t`, or the target of the nearest `SIGMA.toml`).
Higher-level modules (`io`, `fs`, `thread`) use only the generic APIs from
`std/platform/syscall`, never architecture-specific code.

## 25.4 Stdlib compilation

An installed toolchain carries libsig prebuilt for each architecture: the
archive `libsig.a`, the shared library `libsig.so`, the module interfaces
the compiler checks `use[std::...]` against, and a manifest. Programs link
it statically by default, with zero runtime dependencies; `--dynamic` links
`libsig.so` instead:

```bash
sigc main.sig -o main             # static: libsig.a is linked in
sigc main.sig -o main --dynamic   # dynamic: needs libsig.so at run time
```

In the source tree, the build program packages it with `plan::library`
(Section 24.9), and `sigc build --lib sigma/lib -o DIR` does the same by hand.
Neither the archive nor the shared object depends on libc; they use only
raw syscalls and the Sigma runtime.

## 25.5 Module descriptions

### 25.5.1 `std/platform/syscall` — system call wrappers

Every Linux system call that exists on amd64, arm64 and rv64 (325 of them)
is a function `sys_<name>` in `std::platform::syscall::calls`, generated
from musl's tables. Each takes `i64` arguments (addresses as `i64`) and
returns the kernel's raw result: the value, or `-errno` in `[-4095, -1]`.

| Function | Description |
|---|---|
| `sys_read[fd, buf, len]`, `sys_write[fd, buf, len]` | Read and write bytes |
| `sys_openat[dirfd, path, flags, mode]`, `sys_close[fd]` | Open and close |
| `sys_mmap[addr, len, prot, flags, fd, off]`, `sys_munmap[addr, len]` | Map and unmap memory |
| `sys_clone[...]`, `sys_execve[path, argv, envp]`, `sys_exit[code]` | Processes |
| `sys_socket[...]`, `sys_connect[...]`, `sys_sendto[...]`, `sys_recvfrom[...]` | Sockets |
| `syscall0[nr]` .. `syscall6[nr, a1, .., a6]` | A call by number, for numbers known only at run time |

Calls only some targets have (`open`, `stat`, `pipe`, `dup2`, `unlink` ...)
are emulated over their `*at` forms in `std::platform::syscall::posix`, and
`std::platform::syscall::errno` turns a raw result into a typed error.
Everything above this layer returns `Result` values (Section 25.6).

### 25.5.2 `std/io` — I/O primitives

| Name | Description |
|---|---|
| `io::out[x]` | Writes one value to stdout by its type |
| `io::print[a, b, ...]` | Writes each argument to stdout by its type, no separator |
| `io::println[[a, b, ...]]` | The same over a `slice[any]`, then a newline |
| `io::eprint[[a, b, ...]]` | The same to stderr |
| `io::readln[buf]` | Reads a line from stdin into a `mut slice[u8]`, returning its length |
| `io::stdout[]`, `io::stderr[]`, `io::fd_writer[fd]` | Writers (`io::writer`) |
| `io::stdin[]`, `io::fd_reader[fd]` | Readers (`io::reader`) |
| `io::bufw_new[...]`, `io::bufr_new[...]` | Buffered writers and readers over another |

```sigma
use[std::io];

func main[] return[i64] {
    expr n = 7;
    io::print["n = ", n, "\n"];
    io::println[["n squared = ", n * n]];
    return 0;
}
```

Each element of a `slice[any]` is an `any` (16 bytes: type id + address,
Section 5.3), so the cost is visible and nothing is allocated. `io::print`
with separate arguments is lowered by the compiler to one write per
argument; it is the one place the compiler knows a library name, and it
will become ordinary library code (Section 15.7). `io::reader` and
`io::writer` are the stream interfaces every other module writes to and
reads from: files, sockets, buffers and formatters (`std::fmt`, Section
25.5.16) all use them. Concurrency runtimes live in `std::io` too (Section
25.5.14).

### 25.5.3 `std/alloc/heap` — memory management

```sigma
errset AllocError { OutOfMemory; }

// Heap allocator (first-fit, mmap-backed)
func heap_init[] { ... }
func malloc[nbytes: i64] return[own voidptr!AllocError] { ... }
func free[p: own voidptr] { ... }

// Regions: bump allocators released as a whole (Section 5.12)
func arena_new[nbytes: i64] return[own ptr[arena]!AllocError] { ... }

store[region] arena {
    op alloc[self: noescape ptr[arena], nbytes: i64] return[voidptr!AllocError] { ... }  // rooted at the caller's arena
    op reset[self: inout ptr[arena]] { ... }                                // invalidates every allocation
    op release[self: own ptr[arena]] { ... }                                // consumes the arena
}
```

There is no garbage collector: allocation is explicit (`malloc`, `free`) or
arena-based, and memory leaks are the programmer's responsibility. Owned
pointers (Section 5.10) let the compiler catch use-after-free and double
free in safe code. Every allocating library call returns an owned value (`own ptr`,
`own str`, `own slice[T]`) with `!AllocError`. This includes
`string::concat`, `string::join`, and the whole-file helpers of `std/fs`.
`AllocError` is a subset of `IOError` and of any errset with
`OutOfMemory`, so `?` propagates it directly (Section 23.4). The arena's ops are implemented with `@unsafe` code; its `region`
category is what lets safe code build cyclic structures inside it.
`mem::pool` provides a fixed-size object pool for performance-critical code.

### 25.5.4 `std/fs` — filesystem

```sigma
errset IOError {
    NotFound;
    PermissionDenied;
    Timeout;
    OutOfMemory;
    DiskFull;
}

const O_RDONLY: i64 = 0;
const O_WRONLY: i64 = 1;

// File operations — using the ! sugar (Section 23.4.2)
func open[path: str, flags: i64] return[i64!IOError] { ... }
func close[fd: i64] { ... }
func read[fd: i64, buf: noescape ptr[u8], count: i64] return[i64!IOError] { ... }
func write[fd: i64, buf: noescape ptr[u8], count: i64] return[i64!IOError] { ... }
func lseek[fd: i64, offset: i64, whence: i64] return[i64!IOError] { ... }

// Whole-file helpers
func read_all[fd: i64] return[own str!IOError] { ... }   // rest of an open file
func load[path: str] return[own str!IOError] { ... }     // open, read_all, close

// Directory operations
func open_dir[path: str] return[i64!IOError] { ... }
func read_dir[fd: i64] return[own str!IOError] { ... }

// File information
func stat[path: str] return[FileInfo!IOError] { ... }
```

The `!` sugar keeps the signatures readable: `i64!IOError` is "an `i64`, or
an `IOError`" — exactly `Result[i64, IOError]` with less ceremony. The full
`Result[T, E]` form remains available and is preferred in generic contexts
or when `T` or `E` is itself a complex type expression.

Beyond that first set, `std/fs` is layered (`std/fs/error`, `file`, `stat`,
`dir`, `link`, `path`, `stream`), after Rust's `std::fs` and musl's stdio:

- `IOError` carries Rust's error kinds (`NotFound`, `AlreadyExists`,
  `NotADirectory`, `DirectoryNotEmpty`, `WouldBlock`, `UnexpectedEof`, ...),
  mapped from errno.
- `file`: `OpenOptions` (`read`, `write`, `append`, `truncate`, `create`,
  `create_new`, `permissions`), `pread` / `pwrite` / `read_exact`, `tell`,
  `set_len`, `sync_all`, `try_clone`, `lock_shared` / `lock_exclusive`, `copy`,
  `save`, `append_to`.
- `stat`: `Metadata` (type, size, permissions, owner, link count, access /
  modify / change / birth times), `metadata` and `symlink_metadata`,
  `exists`, `set_permissions`, `set_times`, filesystem statistics.
- `dir`: `create_dir_all`, `remove_dir_all`, a `dir_stream` cursor
  (`opendir` / `readdir`), `walk`, `current_dir`.
- `link`: `symlink`, `hard_link`, `read_link`, `canonicalize`, `rename` with
  `RENAME_NOREPLACE` / `RENAME_EXCHANGE`, `mkfifo`, `mkstemp`, `mkdtemp`.
- `path`: `basename`, `dirname`, `file_name`, `extension`, `stem`, `parent`,
  `join`, `normalize`, `fnmatch`.
- `stream`: a buffered `FILE` (`fopen`, `fread`, `fgets`, `getline`, `fseek`,
  `setvbuf`, `fmemopen`, `open_memstream`) that is also an `io::reader` and
  `io::writer`.

### 25.5.5 `std/time` — time

| Name | Description |
|---|---|
| `time::nanos[]`, `time::clock[]` | Monotonic time in nanoseconds, and in the clock's own unit |
| `time::now[]`, `time::now_ms[]` | Wall-clock time |
| `time::sleep[ms]` | Sleeps the calling thread |
| `time::timer_start[]`, `time::timer_elapsed[]` | A simple stopwatch |

`std::time::civil` (proleptic Gregorian dates, weekdays, Unix seconds to
`datetime` and back, UTC with a fixed offset; no zone database) and
`std::time::rfc3339` (parsing and formatting, with leap seconds and
fractions) are freestanding and imported directly.

### 25.5.6 `std/core/math` — math

`std::core::math` is freestanding `f64` math: `sqrt`, `exp`, `log`, `pow`,
`sin`, `cos`, `tan`, `sincos`, `floor`, `ceil`, `round`, `trunc`, `fract`,
`abs`, `copysign`, `lerp`, `approx_eq`, `is_nan`, `is_inf`, `is_finite`,
`to_bits` / `from_bits`, and the constants `PI`, `TAU`, `E`, `EPSILON`,
`MAX` and `MIN_POSITIVE`. `sqrt` has one
`@asm` body per target, so it is the hardware instruction; the rest are
written in Sigma, and the compiler may inline them.

```sigma
use[std::io];
use[std::core::math];

func main[] return[i64] {
    io::println[["sqrt(2) = ", math::sqrt[2.0], ", sin(1) = ", math::sin[1.0]]];
    return 0;
}
```

Big integers need no library: arbitrary-width `i[N]` / `u[N]` are built
into the language (Section 2.2.5).

### 25.5.7 `std/num` — big integers and random numbers

`std::num::bigint` is a heap-backed integer of any size (`big`), for values
whose width is not known at compile time. `std::num::prng` holds seeded,
reproducible generators: `splitmix64`, `xoshiro256` and `pcg32`. They are
not for cryptography; `std::crypto::random` reads the kernel's generator.

A symbolic-math module (`std::sym`) is planned (Appendix D.3).

### 25.5.8 `std/thread` — threading

```sigma
use[std::io];
use[std::thread];

func main[] return[i64] {
    expr n = 7;
    expr t = thread::spawn[closure[value[n]][] {
        io::print["hello from thread ", n, "\n"];
    }];
    thread::join[t];
    return 0;
}
```

`thread::spawn` starts a native thread (`clone` and futexes, no libc) and
`thread::join` waits for it; `thread::try_spawn` returns an error instead
of stopping the program, and `thread::spawn_result` runs a closure that
returns `T!E`. `spawn` accepts only an `isolated` closure, whose captures
are sendable: pointer-free or static immutable values by `value[...]`,
owned values by `move[...]` (S021, Section 5.13), and whose calls are
isolated or pure (S054). Data reaches a thread by transfer, never by
sharing.

`std::sync` provides the shared-state primitives over typed words and
stores: `mutex` (with condition variables), `rwlock`, `semaphore`,
`channel`, atomics, and `shared` memory regions (Section 25.5.14).

### 25.5.9 `std/net` — networking

The module follows Rust's `std::net` shape, on the socket calls musl wraps:

```sigma
// net/address
store Ipv4Addr   { octets: array[u8, 4]; }
store Ipv6Addr   { segments: array[u16, 8]; }
store IpAddr     { family: u16; v4: Ipv4Addr; v6: Ipv6Addr; }
store SocketAddr { family: u16; v4: SocketAddrV4; v6: SocketAddrV6; }

func ipv4_parse[s: str] return[Ipv4Addr!AddrParseError] { ... }
func ipv6_parse[s: str] return[Ipv6Addr!AddrParseError] { ... }
func socket_addr_parse[s: str] return[SocketAddr!AddrParseError] { ... }

// net/tcp
func tcp_connect[a: SocketAddr] return[own TcpStream!IOError] { ... }
func tcp_bind[a: SocketAddr] return[own TcpListener!IOError] { ... }
store TcpStream {
    op read[self: TcpStream, buf: mut slice[u8]] return[i64!IOError] { ... }
}
store TcpListener {
    op accept[self: TcpListener] return[own TcpStream!IOError] { ... }
}

// net/udp
func udp_bind[a: SocketAddr] return[own UdpSocket!IOError] { ... }
store UdpSocket {
    op recv_from[self: UdpSocket, buf: mut slice[u8],
                 peer: noescape ptr[SocketAddr]] return[i64!IOError] { ... }
}

// net/resolve
store AddrList { addrs: array[SocketAddr, 48]; len: i64; }
errset ResolveError { NotFound; InvalidName; InvalidSocketAddr; Timeout;
                      ServerFailure; Malformed; NoNameserver; Io; }
func lookup_host[host: str, port: u16] return[AddrList!ResolveError] { ... }
func to_socket_addrs[s: str] return[AddrList!ResolveError] { ... }
func parse_hosts_text[content: str, host: str, port: u16] return[AddrList] { ... }
func parse_resolv_text[content: str] return[ResolvConf] { ... }
```

Addresses print in Rust's forms: dotted quad, RFC 5952 IPv6 with the longest
zero run compressed and `::ffff:a.b.c.d` for IPv4-mapped values, and
`a.b.c.d:port` or `[ipv6]:port` / `[ipv6%scope]:port` for socket addresses.
`net/socket` keeps the raw syscall functions for code that needs them and adds
typed `connect_addr` / `bind_addr` / `accept_addr` / `local_addr` /
`peer_addr` / `send_to` / `recv_from`; it is the only place that crosses the
kernel's sockaddr boundary.

`net/resolve` is the name-resolution layer, after musl's `lookup_name.c`. A
lookup tries a numeric literal first, then `/etc/hosts`, then the DNS stub, so
`lookup_host["localhost", 80]` never touches the network when the hosts file
answers.

```sigma
mut addrs = net::to_socket_addrs["example.com:443"]?;
over[i = 0 until addrs.count[]] {
    // addrs.get[i] is a SocketAddr
};
```

The result is a fixed `AddrList` of 48 addresses (musl's `MAXADDRS`), so it
owns no heap memory and needs no deinit. `/etc/resolv.conf` supplies up to
three nameservers and the `timeout`, `attempts` and `ndots` options; with no
file the default is `127.0.0.1:53`. The DNS client is a UDP stub: it sends A
and AAAA queries, checks the transactional ID, retries per attempt under a
receive timeout, and follows CNAMEs to depth 4.

Search domains (the `ndots`-driven suffix search), `getaddrinfo` flag handling
and RFC 6724 address sorting, records other than A/AAAA, and the TCP fallback
for truncated replies are not implemented.

### 25.5.10 `std/io/terminal` — terminal control

| Name | Description |
|---|---|
| `terminal::is_tty[fd]`, `terminal::window_size[fd]` | Whether a descriptor is a terminal; its rows and columns |
| `terminal::rawmode_new[]`, `.enter[tty]`, `.leave[]` | Raw input mode and its restoration |
| `terminal::read_key[r]`, `terminal::next_byte[r]` | Key codes from a reader: 0-255 for bytes, 1000 and up for escape sequences (arrows, home, end ...) |
| `terminal::cursor_to[w, row, col]`, `cursor_up` .. `cursor_right` | Cursor movement |
| `terminal::clear_screen[w]`, `clear_line[w]`, `enter_alt_screen[w]`, `leave_alt_screen[w]` | Screen control |
| `terminal::sgr[w, code]`, `terminal::color_level[fd]` | A style code; the terminal's color support |

The `term` library (`sigma/lib/term`) builds a full terminal UI toolkit on
these.

### 25.5.11 `std/platform/ffi/c_abi` — C FFI (optional)

`c_abi` calls C through function pointers obtained with `dlopen` / `dlsym`
(Section 26.8): it marshals a `slice[any]` into the integer and
floating-point argument registers and calls the target with up to six
integer-class and eight `f64` arguments. It is part of the raw layer
(`internal`), used by the library's own C bindings; a program that needs C
declares the functions directly (Chapter 26). A program that uses it links
libc.

### 25.5.12 `std/core/option` — Option helpers

Helpers over the `Option[T]` sugar (Section 23.3):

| Operation | Description |
|---|---|
| `option::is_some[x]` | `true` if `x` holds a value |
| `option::is_none[x]` | `true` if `x` is `null` |
| `option::unwrap[x]` | The payload; S091 unless non-null is proven (prior `match`, contract) or an explicit runtime check is inserted |
| `option::unwrap_or[x, default]` | The payload, or `default` when absent |

### 25.5.13 `std/core/result` — Result helpers

Helpers over `Result[T, E]` (Section 23.4). The payload is extracted with
`match` or `?`; `as` to a type that is not a variant of the result is S044.

| Operation | Description |
|---|---|
| `result::is_ok[r]` | `true` if `r` is `Ok` |
| `result::is_err[r]` | `true` if `r` is `Err` |
| `result::unwrap_or[r, default]` | The `Ok` payload, or `default` on `Err` |
| `result::map[r, f]` | Applies `f` to the payload of an `Ok`, passes `Err` through |

### 25.5.14 `std/sync` and concurrency runtimes

`std::sync` holds the primitives for shared state: `mutex` with condition
variables, `rwlock`, `semaphore`, `channel`, atomics over typed words, and
`shared` regions of memory several threads may map.

Concurrency is part of `std::io`, after Zig's `Io`: `io::runtime` is an
interface value (Section 17.13), and `io::async`, `io::concurrent`,
`io::await` and `io::cancel` run a closure through whichever runtime the
caller passes and return a `future[T]`. Three runtimes ship:

| Module | Runtime |
|---|---|
| `io/threaded` | One native thread per launched unit |
| `io/tasks` | Stackful tasks on one thread, in FIFO or seeded (deterministic) order, over `epoll` and timers |
| `io/pool` | Stackful tasks on N worker threads; tasks migrate between workers |

I/O through a runtime (`rt.read`, `rt.write`, `rt.sleep`, or
`io::read_on` / `io::write_on` / `io::sleep_on`) is colourless: on the task
runtime the calling task is suspended until its descriptor is ready or its
deadline passes, and on the threaded runtime the same call blocks. The
same code runs on either. `io/cancel` provides cancellation tokens, and
`std::net`'s `_on` functions (`tcp_connect_on`, `lookup_host_on`,
`tls_connect_on` ...) are the network operations of a runtime.

### 25.5.15 `std/process` — processes

| Module | Description |
|---|---|
| `args` | `argc` / `argv` as allocation-free string views |
| `env` | The read-only environment block |
| `cmd` | Builds and runs one command: PATH search, redirects of stdin, stdout and stderr to files, captured output, a child environment overlay (`new_with`), working directory (`cwd`), new session/terminal, and signals (`signal`) |
| `proc` | A pool of running children, for parallel jobs |
| `chain` | Pipelines of commands |
| `pty` | Pseudo-terminals, so a child gets a controlling terminal |
| `progress` | The progress events the toolchain's footer displays |

A `Cmd` sends a child into a new session (`new_session`) or gives it a
controlling terminal (`terminal`), and `cmd::signal[pid, sig]` sends a
signal. The child inherits this program's environment, with the
`NAME=VALUE` lines passed to `new_with` replacing the variables they name.

### 25.5.16 `std/fmt` — formatting

`std::fmt` formats values into a caller-selected `io::writer`, with two
syntaxes over one rendering layer: Rust-style brace fields (`format_to`,
`format_to_named`) and Go-style percent directives (`formatf_to`). It
covers 128-bit integers, `f32` / `f64`, named and dynamic arguments,
pointer, type and rune verbs, Debug builders and custom callbacks, and
allocates only into a buffer the caller supplies. The source formatter
(`sigc fmt`) is the separate `std::fmt::source` (Section 27.12).

### 25.5.17 `std/encoding` — data formats

Parsers for JSON, TOML 1.0, YAML 1.2, XML 1.0, INI, CSV and HTML build one
shared tree, `std::encoding::document`; JSON, TOML, YAML and XML also have
writers. Each parser passes its format's conformance suite. Writers keep
values, not presentation (comments and styles are not reproduced); XML
namespaces, non-UTF-8 encodings and external entities, and binary formats
are not covered.

### 25.5.18 `std/text` — text processing

`text::regex` matches regular expressions in time linear in the text (a lazy
DFA, and trial with memory for groups and short texts); `text::idna`
implements UTS #46 ToASCII, Punycode and NFC over generated Unicode 16.0
tables (and passes IdnaTestV2); `text::diff` computes line diffs.

### 25.5.19 `std/comp` — compression

Allocation-free building blocks over caller-owned buffers: DEFLATE (RFC
1951), zlib (RFC 1950), gzip (RFC 1952), Zstandard (RFC 8878), Brotli (RFC
7932), xz and `.lzma`, bzip2, Snappy (blocks and frames), raw LZ4 blocks and
a bounded LZ4 frame profile, and the checksums CRC-32, CRC-32C, CRC-64,
Adler-32, XXH32 and XXH64. Every codec goes both ways. `comp::stream` bridges
the DEFLATE family to `io::reader` and `io::writer`; the others work on
slices. An encoder is handed its working memory: `zstd::work_len[n]`, and its
like in the other modules, says how much is worth giving.

### 25.5.20 `std/crypto` — cryptography

Written in Sigma with no foreign code, over caller-owned buffers:

| Area | Algorithms |
|---|---|
| Hashes | MD5, SHA-1, SHA-2, SHA-3, SHAKE, BLAKE2, BLAKE3 |
| MACs | HMAC, KMAC, Poly1305 |
| Ciphers and AEADs | AES (128/192/256, CTR), AES-GCM, ChaCha20, XChaCha20, ChaCha20-Poly1305 |
| Key derivation and passwords | HKDF, PBKDF2, scrypt, Argon2, PHC password strings |
| Public key | X25519, Ed25519, P-256 and P-384 ECDSA and ECDH, RSA PKCS #1 v1.5 and PSS verification |
| Certificates and protocols | X.509 path validation (RFC 5280, with policies, name constraints, CRL/OCSP and CT), TLS 1.3 client |
| Encodings | hex, base64, PEM, DER |

Comparisons of secrets are constant-time (`crypto::ct`), and
`crypto::random` reads the kernel's generator.

### 25.5.21 `std/http` — HTTP

An allocation-free HTTP/1.x layer over `std::net`, shaped after Go's
`net/http`: a message codec, a pattern router and serving loop, a client
for `http://` and `https://` (TLS 1.3 with certificate validation, redirects),
streaming response bodies, and server-sent events. Parsed messages borrow
from the caller's buffers. There is no connection pooling, HTTP/2 or 3,
proxy, cookie jar or multipart handling.

### 25.5.22 `std/collections` — data structures

`vector`, `hashmap`, `hashset`, `stack`, `queue`, `ring`, `tree` (an
ordered map), `stringmap` (owns copies of its keys) and `text` (a string
builder, `concat`, `join`). Every collection takes an allocator.

### 25.5.23 Tool libraries

`std::test` (Section 27.11), `std::build` (Chapter 24), `std::nit` (Section
27.13), `std::fmt::source` (Section 27.12) and `std::syntax` (Section 27.14)
are the libraries behind `sigc test`, `build`, `nit` and `fmt`; a project
uses them to write its own versions. `std::zork` gives user programs Zork
diagnostics (Chapter 23), and `std::script` gathers what a SigScript file
needs in one `use`.

## 25.6 Error handling in the stdlib

Above the raw `std/platform/syscall` layer, which returns the kernel's `i64` result
unchanged (Section 25.5.1), every stdlib function that can fail returns a
`Result[T, E]` as specified in Chapter 23. The normative definition of `Option`,
`Result`, the `?` propagation operator, the `catch` recovery operator,
`errdefer` cleanup, and Zork integration is Chapter 23;
`std/core/result` and `std/core/option` provide the constructors and helpers.

```sigma
func open[path: str, flags: i64] return[i64!IOError] {
    expr fd = sys::open[path, flags, 0o644];   // raw: negative errno on failure
    if[fd < 0] {
        return Err[io_error_from_errno[-fd]];
    };
    return Ok[fd];
}
```

## 25.7 Performance

The system-call wrappers are one call to the kernel each, with no buffering
or locking the caller did not ask for; buffered I/O is an explicit layer
(`io::bufw`, `io::bufr`, `fs::stream`). The allocators are chosen by the
caller, so a program pays only for the strategy it uses. The repository's
`bench/` directory holds the benchmark programs and harness used to compare
Sigma with C and Rust; their results depend on the machine and are not
fixed by this specification.

## 25.8 Hosted platform status

The current standard-library implementation is Linux-hosted. The compiler
backend contains additional ABI work, but an ABI emitter alone is not a
supported operating-system port: the frontend target, runtime, syscalls,
standard library, linker invocation and tests must work together.

| Platform | Current status | Evidence / limitation |
|---|---|---|
| Linux x86-64 | supported; primary hosted target | Full frontend, libsig, platform, filesystem and C-interop suites run in CI |
| Linux AArch64 | supported hosted target | The same cross-target suites run in CI |
| Linux RISC-V 64 | in progress | The same suites run in CI, but this target remains under active validation |
| macOS x86-64 / AArch64 | backend ABI work only; not a supported hosted stdlib target | No Darwin hosted runtime and standard-library test matrix is maintained here |
| FreeBSD | planned | Syscall and runtime support are not implemented |
| Windows | planned | A native Windows runtime and toolchain are not implemented |

Game Boy Advance is a separate freestanding ARMv4T target, not a hosted
operating system. Its hardware library and ROM build path are documented in
the GBA tooling and are validated separately from this hosted table.

## 25.9 Future stdlib extensions

Unicode normalization beyond NFC, a symbolic-math module and graphics
bindings are planned; see Appendix D.3.

# Chapter 26: C ABI and Foreign Function Interface

Sigma follows the platform C ABI on every supported target, which allows
direct interoperation with C libraries (the system libc, OpenGL, libcurl,
and so on) and with C code compiled under the same ABI. C interop has two
paths: `foreign` declarations against symbols built by any C compiler
(GCC or Clang; C only, not C++), and `internc` blocks, which compile C
source through Sigma's own C compiler, sigcc, directly into sigIL.
C++ FFI, including name mangling and exceptions, is not supported.

## 26.1 Core principle: ABI compatibility

Sigma follows the system-native C ABI:

| Architecture | ABI |
|---|---|
| x86-64 Linux | System V AMD64 |
| AArch64 Linux | AAPCS64 |
| RISC-V 64 Linux | RISC-V LP64D |
| macOS x86-64 | System V (Darwin variant) |
| macOS AArch64 | AAPCS64 (Apple variant) |

The calling convention, parameter and return registers, stack layout, and
alignment exactly match what a C compiler (GCC or Clang) would emit for
`extern "C"` functions.

## 26.2 Type mappings (Sigma to C)

| Sigma type | C type | Notes |
|---|---|---|
| `void` | `void` | |
| `bool` | `_Bool` (C99) | 0/1; compiles to 1 byte |
| `i8` / `u8` | `int8_t` / `uint8_t` | |
| `i16` / `u16` | `int16_t` / `uint16_t` | |
| `i32` / `u32` | `int32_t` / `uint32_t` | |
| `i64` / `u64` | `int64_t` / `uint64_t` | |
| `f32` | `float` | |
| `f64` | `double` | |
| `ptr[T]` / `*T` | `T*` | thin pointer; passes through unchanged |
| `rawptr[T]` | `T*` | thin pointer; passes through unchanged |
| `str` | `struct { char* data; size_t len; }` | not a `char*`; use `cstr` for null-terminated C strings |
| `cstr` | `const char*` | null-terminated thin pointer |
| `store { ... }` | `struct { ... }` | C-compatible layout (Section 26.5) |
| `func[...] return[R]` | `R (*)(...)` | thin code pointer, identical layout |
| `union[T1, T2]` | `struct { uint8_t tag; union { T1; T2; }; }` | tagged union; C-compatible layout |
| `array[T, N]` | `T[N]` | fixed-size array |

A Sigma `str` is not a C `char*`. To pass a Sigma string to a C function
expecting `const char*`, use `s.data`, the raw byte pointer, or declare a
`cstr` variable.

## 26.3 Exporting Sigma functions to C

Use the `export` keyword to make a Sigma function callable from C:

```sigma
// math.sig
export func add[a: i64, b: i64] return[i64] {
    return a + b;
}

export func greet[name: cstr] return[own cstr | null] {
    // Build a C-compatible string (must be null-terminated)
    expr msg = "Hello, ";
    match string::join[[msg, name, "!"]] {        // runtime join: explicit, may fail
        Ok[full] => return full as cstr,         // null-terminated; ownership passes to C
        Err[_]   => return null,
    }
}
```

Compiler behavior:

- The function name is not mangled: `add` stays `add`, not `_Z3addii`.
- The calling convention is the system C ABI: registers `rdi`/`rsi` for
  the first two arguments, and so on.
- The function is emitted as a global symbol in the object file.

Use `export` to expose symbols to a C linker.

A SigScript module (`.sigs`) has no C ABI by default (FFI is not among a
script's default capabilities), so there `export` only marks module API:
its exported functions carry the module prefix like its other functions,
and two scripts may export the same name.

## 26.4 Importing C

C is not a foreign language to Sigma. Sigma and C are two frontends of one
toolchain: sigcc (Section 26.4.2) compiles C to the same sigIL that Sigma
compiles to, so a C header can be imported like a Sigma module
(Section 26.4.3) and a C function called like a Sigma function, with no
declarations written by hand. What stays foreign is C that was compiled by
someone else:

| C comes from | Called as | Safety contract |
|---|---|---|
| a header's `static inline` functions and function-like macros | an ordinary function (compiled by sigcc) | none beyond Sigma's own |
| an `internc` block, or a header declaring a function an `internc` block defines | an ordinary function | none beyond Sigma's own |
| libc, a library, an object built by GCC or Clang | the same call syntax | `#[unsafe_ffi]` (W028), Section 26.9 |

The first two rows are **native** C: sigcc compiled it, so it shares the
optimizer, the backend and the types of the rest of the program. The third
row is **external** C: the symbol exists outside the build and only its
ABI is known. The call looks the same either way; only the safety rules
differ.

`foreign` declares an external symbol by hand, for the cases a header does
not cover: "this symbol exists outside Sigma; respect the foreign ABI". C
functions are declared in a `foreign "C"` block or with the
`#[foreign("C")]` attribute; GCC- and Clang-built C libraries work normally
through it:

```sigma
// Declare a C function from the standard library (or any C library)
foreign "C" {
    func printf[format: cstr, ...] return[i32];   // variadic — special case
    func malloc[nbytes: u64] return[voidptr];
    func free[block: voidptr];
}

// Or inline with an attribute:
#[foreign("C")]
func strlen[s: cstr] return[u64];
```

Variadic functions (`...`): Sigma does not support user-defined variadic
functions. A call to a C variadic function such as `printf` is supported
when every variadic argument is an integer or a pointer (a `cstr`); any
other argument type is S059. Floating-point variadic arguments follow a
different register convention, so use `std::platform::ffi::c_abi::call_c` (Section 26.6),
or wrap the call in a non-variadic C function compiled with `internc` or
imported from a header. C code that defines a variadic function cannot be
compiled by sigcc.

Argument passing: the compiler emits the correct C ABI register usage and
stack layout. Aggregate arguments (stores) are passed by value (copied)
when they fit in registers; otherwise they are passed by reference,
transparently.

### 26.4.1 `internc`: C compiled through Sigma's own C frontend

A `foreign` declaration links against a foreign-built object. An
`internc` block goes further: its C source is compiled inside the Sigma
build, lowered into sigIL, and flows through the same optimizer, register
allocator, and backend as Sigma code:

```sigma
internc {
    // C source, compiled through sigcc into sigIL
    #include <stdint.h>

    uint32_t crc32_update(uint32_t crc, const uint8_t *buf, uint64_t len) {
        crc = ~crc;
        for (uint64_t i = 0; i < len; i++) {
            crc ^= buf[i];
            for (int k = 0; k < 8; k++)
                crc = (crc >> 1) ^ (0xEDB88320u & -(crc & 1));
        }
        return ~crc;
    }
}

// The C function is now an ordinary callable, typed through Section 26.2:
expr c = crc32_update[0, data.addr, data.length];
```

The functions an `internc` block defines are native C: they are called
without `#[unsafe_ffi]`. A header that declares one of them (Section
26.4.3) declares the same native function.

The paths give a migration route:

- old C libraries: header import or `foreign` (external C, linked as-is);
- C you want integrated into the Sigma build: `internc` (one IR, one
  backend, one optimization pipeline);
- new code: Sigma.

### 26.4.2 sigcc: Sigma's C compiler

Sigma ships its own small C compiler, **sigcc** (`sigma/sigcc`, built as
`build/sigcc` and installed beside `sigc`): a compiler derived from
chibicc, with its x86-64 and LLVM backends removed, emitting sigIL
instead of assembly. C and Sigma code therefore share one backend:

```text
C source → sigcc → sigIL → Sigma backend → binary
```

sigIL is the common language: Sigma and C are frontends targeting the same
IR, so the backend needs no per-language logic.

```text
        Sigma
          |
        sigIL
          |
   +------+------+
   |             |
Sigma code    C code (sigcc)
```

Scope: freestanding systems C — kernel code, drivers, embedded code, and
existing C libraries. The difficult areas are the preprocessor, exact C integer promotion rules,
`volatile` semantics, atomics, ABI details, and struct layout matching
against GCC/Clang-built objects. Layout matching is covered by Section
26.5; the ABI is the same one `foreign` declarations already use.

sigcc has a second output besides sigIL. `sigcc --emit-decls` parses a
translation unit and writes what it declares — functions, variables,
structs with every field offset, enums, typedefs, constant macros and
function-like macros — in a stable line-oriented format. `sigc` reads that
dump to import a header (Section 26.4.3); the layout numbers come from the
same type records sigcc generates code from, so an imported struct and the
code that uses it agree. Things sigIL cannot represent (`long double` by
value, thread-local variables, variable-length arrays) appear in the dump as
explicit `skip` records instead of vanishing. sigc invokes sigcc for both
jobs; GCC and Clang are not involved, except to link and to build the
external C a program calls.

This is especially useful for OS development in Sigma: bootstrap with C
where necessary through `internc`, then migrate to a Sigma-native stack.
The ordering principle is deliberate: a strong sigIL and backend come
first, because both Sigma and C become frontends on that foundation.

### 26.4.3 Header import (`use "x.h"`)

Hand-writing `foreign` declarations for an existing C library duplicates
information the C header already contains, and drifts from it silently.
Sigma removes that step: because sigcc (Section 26.4.2) is a complete C
frontend, the compiler reads C headers directly and derives the bindings
itself. This is possible *because* generation produces entities, not text
(Section 22.6): the declarations arrive as real typed Sigma definitions,
not pasted source.

A header is imported like a module. All of these are `use`:

```sigma
use "stdio.h";                         // everything, as stdio::printf, ...
use "math.h" as m { sin, cos };        // only these: m::sin, and sin flat
use[c::sys::stat];                     // sys/stat.h, as stat::...
use[sin, cos from c::math];            // selective, flat
```

`c` is a reserved module root: `c::a::b` names the header `a/b.h`. The older
spelling `use header "x.h"` is accepted and means the same as `use "x.h"`.

Semantics:

1. At compile time, sigcc preprocesses and parses the header **for the
   current target triple** with `--emit-decls`, so platform conditionals
   resolve exactly as they would in a C build of the same target. The
   dump becomes a module of declarations, and the importer treats it as it
   treats a `use[...]` of a module. Header modules are regenerated on every
   build, because the files a header includes are not tracked
   (Section 24.5).
2. Declarations map through the type table of Section 26.2, in reverse,
   into real entities through the generation machinery of Chapter 22:

| C declaration | Imported as |
|---|---|
| function | `foreign` `func` (variadics per Section 26.4) |
| `static` / `inline` function the header defines | native `func`, compiled by sigcc (below) |
| `struct` / `union` | store with C layout (Section 26.5); `#[packed]` honored |
| bitfield member | integer storage field covering its bits (below) |
| function-pointer member | `rawptr`, or `array[rawptr, N]` for an array of them |
| `enum` | payloadless `store[enum, T]` using sigcc's inferred C backing integer |
| `typedef` | the type it names (`int32_t` is `i32`) |
| object-like macro that is a constant expression | `const` |
| function-like macro | native `func`, compiled by sigcc (below) |
| global variable | `foreign` `expr` (a global array of pointers is not imported) |

3. **Static inline functions.** A function a header defines `static` or
   `inline` has no symbol to link against, so sigcc compiles it: the
   import adds a C wrapper to the program that calls it under its own name,
   and the module declares that wrapper. It is called like any Sigma
   function.
4. **Function-like macros.** A macro is text rewriting, but its expansion
   is C, and sigcc can compile C. A macro the importing source names is
   wrapped in a C function that applies it, and that function is imported.
   sigcc has no types for the arguments, so the wrapper takes all its
   parameters as `long`, else all as `double`, else all as pointers — the
   first signature the macro compiles with — and the result type is the type
   sigcc gives the expansion. A macro that needs mixed argument types, that
   uses `#` or `##` on a parameter, or that takes `...`, cannot be imported;
   the import then emits warning W034 for it, but only if the program names
   it. A real function of the same name wins over its macro.
   A macro counts as named only through the header's own prefix or bare:
   with both `stdlib.h` and `sys/wait.h` imported (glibc defines
   `WIFEXITED` in each), `wait::WIFEXITED` wraps the macro for `wait` alone.
   A program defines each wrapper once: when both headers' modules need it,
   both declare it and the first header's wrapper serves both. Importing
   the name bare from both is D024, which names the two modules and the
   qualified calls that pick one.
5. If the C a header defines or expands does not compile, the header is
   imported without it, with warning W034 for the header.
6. Incomplete types such as `FILE` import as opaque stores: pointer-usable,
   field-invisible, with the size and alignment sigcc computed. A struct
   whose layout a Sigma store cannot reproduce exactly (an over-aligned
   struct, say) is not imported by value; pointers to it still work.
   sigcc does not honor `#pragma pack`: use `__attribute__((packed))`.
7. A bitfield member keeps C's bits: it imports as integer storage at the
   same bit positions, under a generated name (`_bits0`, ...) that no C
   header declares. An unpacked member allocates in units of its base
   type, never straddling one, so each unit in use is one field of that
   width; `#[packed]` bits are contiguous, so a packed run is one field as
   wide as its bytes (`u16` for the 7 + 9 bits of
   `struct __attribute__((packed)) { char c; unsigned a : 7, b : 9; }`), a
   byte array only when it is wider than eight bytes. The fields themselves
   are not addressable from Sigma, but the store's size, alignment, and the
   offset of every other member are C's, so a bitfield struct still crosses
   the boundary by value and its bytes can be read through C accessors — or
   written directly, since the storage *is* the object's memory. A layout C
   computes but a Sigma store cannot reproduce exactly — a unit that would
   overlap a member already emitted, as in
   `struct { char c; unsigned a : 3; }`, whose alignment comes from a unit
   no member covers — is imported as opaque.

Naming: the header's declarations land in a namespace named after the
header stem (`stdio`, `sdl`), reached with `::` like any module
(`stdio::printf`); `as` renames it. A brace list or a `from` list selects
declarations: only those are imported, and they are also bound flat in the
current scope. Name collisions with existing Sigma bindings are the ordinary
duplicate-definition errors.

C keeps struct, union and enum tags in a namespace of their own; Sigma has
one. A struct or union whose tag is also the name of a function, variable,
enumeration constant or macro of the same header is therefore imported as
`struct_<tag>` (`union_<tag>`), and the other declaration keeps the plain
name. glibc's `signal.h` declares both `struct sigaction` and `sigaction()`,
so the store is `signal::struct_sigaction` and the function
`signal::sigaction`; `struct stat` and `stat()` give `struct_stat` and
`stat`. A tag with no such clash keeps its own name; an anonymous struct named
by a typedef (`typedef struct { ... } div_t;`) takes the typedef's name. A header
that includes another (`sys/wait.h` includes `signal.h`) imports the
included declarations under the same rule, so the two headers together
import without collisions.

```sigma
use "math.h" as m { sin, cos };
use "data/clamp.h";                    // #define CLAMP(x, lo, hi) ...

expr x = m::sin[0.5];       // calls C sin, C ABI, checked arity and types
expr y = cos[0.5];          // the brace list also binds cos flat
expr z = clamp::CLAMP[n, 0, 255];   // the macro, compiled by sigcc
```

**Native and external.** Header declarations the program also compiles —
the static inline functions and macros above, and functions an `internc`
block defines — are native: they need no `#[unsafe_ffi]`. A declaration
with no definition in the build, such as `printf` or `sin`, is external C
(Section 26.4): the boundary hands out `PROVENANCE_UNKNOWN` pointers
(Chapter 5), calls carry the unsafe-FFI discipline of Section 26.9, and
linking works through Section 26.8. Header import composes with `internc`:
import the header for the interface, then either link the library or
compile its source through sigcc — either way the declarations were written
once, in the header, by whoever owned them.

## 26.5 Store layout for C compatibility

By default, Sigma stores are laid out with C-compatible alignment and no
optimization reordering: fields appear in declaration order with standard
padding. This corresponds to standard C struct layout (not
`__attribute__((packed))`):

```sigma
store Point {
    x: f64;
    y: f64;
}
// C equivalent: struct Point { double x; double y; };
```

Packed layouts: to match C `__attribute__((packed))` or `#pragma pack(1)`,
use the `#[packed]` attribute:

```sigma
#[packed]
store Packed {
    a: i8;
    b: i64;   // offset 1, not aligned to 8
}
```

Payload-bearing Sigma enums and unions (Chapter 12) are laid out as a C
struct containing the tag followed by an aligned payload area, with padding
to the maximum payload alignment. This is C-compatible with a C tagged
struct whose payload is a union, and can be passed to C functions expecting
that layout. Payloadless enums instead cross the boundary as their declared
or inferred integer backing type; their nominal identity is retained by the
Sigma type checker.

An untagged union, where the members overlap instead of carrying a tag,
is written `store[union]`: every field starts at offset 0, and the store
is as large as its largest member, aligned to the strictest one. This is
the layout of a C `union`, so a header's `union` imports as one (or a
`struct` holding one imports with the union inline):

```sigma
store[union] Value {
    i: i32;
    f: f32;
}
// C equivalent: union Value { int i; float f; };
```

An enum store's backing defaults to the smallest signed or unsigned integer
that can represent its discriminants (negative values select a signed type).
`store[enum, i32]` uses the declared signed 32-bit representation and
sizes/aligns a payload enum's tag as an `i32`. The C header importer follows
sigcc's LP64 GCC-compatible enum model: positive-only values use `u32` or
`u64`, while a range containing negative values uses `i32` or `i64`.
Enumerator constants and C wrapper signatures retain the selected width and
signedness, including when an enum is passed by value or stored in a C struct.
Positive-only enums support the full 64-bit unsigned range, including
`UINT64_MAX`; values above that range are diagnosed instead of being
saturated or truncated. A range that combines a negative value with a
positive value above `INT64_MAX` requires GCC's 128-bit enum representation
on LP64, which sigcc does not currently import.

## 26.6 Dynamic loading

A program loads a shared library at run time through the C library's
`dlopen` and `dlsym`, imported from `dlfcn.h` like any other header (Section
26.4), and calls what it finds through a function pointer of the right
type:

```sigma
use "dlfcn.h";
use[std::io];

#[unsafe_ffi]
// unsafe: calls a function pointer that dlsym returned.
@unsafe func main[] {
    expr libm: voidptr = dlfcn::dlopen["libm.so.6", dlfcn::RTLD_NOW as i32];
    expr sin_addr      = dlfcn::dlsym[libm, "sin"];
    expr c_sin: func[f64] return[f64] = bitcast[sin_addr, func[f64] return[f64]];
    io::out[c_sin[3.14]];   // ~0.00159
    io::out["\n"];
}
```

The `bitcast` to a function type is the program's promise about the
symbol's signature, which is why the call is `@unsafe`. Such a program
links the C library. The standard library's own C calls go through
`std::platform::ffi::c_abi`, which marshals a `slice[any]` into argument
registers; it is `internal` to `std`.

## 26.7 C++ FFI

Sigma calls C, not C++: name mangling, exceptions, classes and templates
are not supported. A C++ library is reached through a C wrapper with
`extern "C"` functions. The reasons and the design space are in Appendix
D.5.4.

## 26.8 Linking and runtime

Static linking with C libraries:

```bash
sigc main.sig -l m -l curl   # links libm and libcurl
```

Dynamic linking:

```bash
sigc main.sig -L /usr/lib -lcurl
```

The Sigma runtime is linked automatically when the stdlib is used. It is
sigIL source (`runtime/sigma_rt.sigil`), not a separate `libruntime.a` or
`libruntime.so`; libsig has no dependency on libc, communicating with the
operating system directly through asm and sigIL. If the user imports C
libraries (via `foreign`, `internc`, or `std/platform/ffi/c_abi`), the system's libc or
the specific C library is linked normally.

## 26.9 Safety and FFI

- No automatic marshalling: the programmer is responsible for ensuring that
  C-side memory management (`malloc` / `free`) matches Sigma's memory
  model.
- Pointer provenance: the escape invariants of Chapter 5 still apply at
  the FFI boundary. A scoped pointer may be passed to a foreign function
  only through a parameter declared `noescape` (S015 otherwise). The
  compiler cannot check that promise against C code, so it is part of
  the `#[unsafe_ffi]` contract (W028). An owned pointer passed to an `own`
  foreign parameter transfers ownership to C. Pointers returned by C are
  `PROVENANCE_UNKNOWN` (Section 5.8).
- C string handling: use `cstr` for null-terminated strings. A `str` must
  be explicitly converted (`as cstr`), which emits a null terminator and
  drops the length field.

The `#[unsafe_ffi]` attribute on a function marks that the programmer has
verified the safety of foreign calls. Without it, the compiler emits
warning W028. The rule is for external C only: functions sigcc compiles in
the same build (Section 26.4) are checked by the same rules as Sigma code
at the types that cross, and need no attribute.

## 26.10 Error and warning codes

| Code | Scenario |
|---|---|
| W028 | Unsafe FFI call (no `#[unsafe_ffi]` attribute) |
| S059 | Mismatched C ABI signature (parameter count or type mismatch in a foreign declaration) |
| C060 | Undefined foreign symbol (link-time error) |
| D040 | C header not found or failed to preprocess (`use "x.h"`) |
| W034 | A function-like macro, or the C a header defines, could not be compiled for import (Section 26.4.3) |
| C087 | Error in C compiled by sigcc (`internc`, or the C a header module compiles) |
| W041 | Warning from sigcc about C compiled for a Sigma program |

sigcc reports C errors and warnings through Zork (Chapter 23), at the C
source line, so `sigc` prints them with its own diagnostics.

# Chapter 27: Debugging, Profiling, and Tooling

This chapter covers the tools that ship with Sigma: what the compiler can
show about a program, the debug information it emits, runtime checks and
reports, and the project tools (`sigc test`, `sigc fmt`, `sigc nit`,
`std::syntax`). Tools that are designed but not yet built, such as a
language server, a documentation generator, debug-malloc and a syscall
tracer, are described in Appendix D.2.

## 27.1 Compile-time debugging

| Tool | Description |
|---|---|
| `@compileLog[...]` | Prints a message to stderr during semantic analysis (Chapter 22) |
| `sigc explain CODE` | Prints the full Zork explanation of a diagnostic code, or a lint's card given its name or N code |
| `sigc --tokens FILE` | Prints the token stream |
| `sigc --ast FILE` | Prints the parsed syntax tree |
| `sigc --parse FILE` | Parses without semantic analysis (a syntax check) |
| `sigc -S FILE -o OUT` | Stops after emitting sigIL (Chapter 29) |
| `--keep` | Keeps the intermediate files of a compile |
| `-v` | Reports module cache hits and misses; for `sigc build` and `sigc test`, a closing summary (Sections 24.5, 27.11.7) |
| `-Z report-checks` | Reports the runtime checks the compiler could not remove, and each `#[unchecked]` function (W037) |

Example:

```bash
sigc explain S012
sigc -S main.sig -o main.sigil   # read the sigIL the frontend produced
```

## 27.2 Debug information (`-g`)

With `-g`, the backend emits DWARF 5:

| Feature | Support |
|---|---|
| Source line numbers | yes (`.debug_line`) |
| Function names and ranges | yes (`.debug_info` subprograms) |
| Global data | yes (`.debug_info` variables) |
| Unwind information | yes (`.eh_frame`, from `.cfi` directives) |
| Local variables and types | no |

Line tables and unwind information are enough for a debugger to set
breakpoints by function name or line, step, and show a backtrace:

```bash
sigc main.sig -g -O0 -o main
gdb ./main
```

Function symbols carry the source-level name, not a mangled one.

## 27.3 Runtime checks and panics

A failed runtime check (an index out of bounds, R001; a null pointer, R002;
a misaligned access, R008; a contract violation, Chapter 17) prints a Zork
report with the source location of the check and exits with the code's
number:

```
[Zork][Runtime] error[R001]: Array index out of bounds (index 9, length 4)
  --> main.sig:3:14
```

On hosted targets with the C library and `-g`, a panic also prints a
backtrace, resolved against the program's function table:

```
  0x40212a: f+0x2a
  0x401ff0: main+0x10
```

Backtrace entries name the function and the offset into it, not a source
line. A crash outside the checks (a signal such as SIGSEGV from `@unsafe`
code or a foreign library) is not intercepted: the process dies with the
signal, and a debugger or core dump is the tool to use.

## 27.4 Profiling

The DWARF line tables and symbols of a `-g` build let `perf` map samples
back to Sigma functions and lines:

```bash
sigc main.sig -g -O2 -o main
perf record ./main
perf report
```

Benchmarks are part of `std::test` (Section 27.11.4): a `bench` item runs
under `--bench` and reports time per iteration.

## 27.5 Memory debugging

### 27.5.1 Bounds checking (`-C bounds-check`)

Runtime bounds checks are on in every build profile; the compiler removes
only the checks it proves redundant (Section 6.10), so release builds keep
every check that could fail. This default has a cost: a hot loop whose indices the compiler cannot prove in range
runs a compare-and-branch per access, and will be slower than the
equivalent C until the programmer supplies the missing fact. Most loops
never pay it, because the common shapes are proven automatically: `over`
loops and loops bounded by a slice's length (Section 10.8.1), and indices
covered by a `pre[...]` contract (Section 17.11).

When a proof is impractical, there are three opt-outs, from narrowest to
widest, each visible in the source or the build:

- `#[unchecked]` on a single function removes its remaining bounds checks.
  The attribute is part of the function's signature, appears under
  `-Z report-checks` (W037), and is the recommended tool for an audited
  numerical kernel.
- The per-file build setting `bounds = Unchecked`, in the file's own
  `@build[...]` line or a build program's `files_at` rule (Section 24.12).
- `-C bounds-check=off` for a whole build: an explicit unsafe setting, like
  `-C unsafe-pointers`:

```bash
sigc main.sig -C bounds-check=off   # unsafe: no runtime bounds checks
```

```sigma
#[unchecked]
func dot[a: slice[f64], b: slice[f64], n: i64] return[f64] {
    mut s: f64 = 0.0;
    limit[i = 0][i < n][i += 1] { set s += a[i] * b[i]; }
    return s;
}
```

### 27.5.2 Heap errors

In safe code, the compiler rejects the double frees and use-after-frees it
finds (S017, S018). For `@unsafe` code, `@asm` and foreign libraries, run the program
under Valgrind or a similar tool:

```bash
valgrind --leak-check=full ./main
```

## 27.6 Code-generation and check options

`-C` and `-Z` take these options:

| Option | Effect |
|---|---|
| `-C bounds-check=on`, `-C bounds-check=off` | Runtime bounds checks on (the default) or off for the build |
| `-C unsafe-pointers` | Treats the whole build as an `@unsafe` context, relaxing pointer capability checks (Section 2.2.1); it changes no layout |
| `-C unsafe-union-cast` | Removes the runtime tag check of union casts (Section 12.6) |
| `-Z contract-off`, `-Z contract-on` | Removes contract checks (Chapter 17), or keeps them (the default) |
| `-Z deny-unchecked` | Requires every contract assumption at a boundary to be verified or checked (S084, Section 17.13) |
| `-Z report-checks` | Reports the checks that remain (Section 27.1) |
| `-C internals` | Allows calls to `internal` declarations of another package (Section 18.7), for tests of a library's raw layer |
| `-Z zork-traces=on`, `-Z zork-traces=off` | Error-return traces of `T!E` values, on by default (Section 23.5.1) |

`-C unsafe-pointers`, `-C unsafe-union-cast`, `-Z deny-unchecked` and
`-Z report-checks` have an `=off` form. The last option given wins. A project
sets defaults for them in the `[checks]` table of `SIGMA.toml` (Section 24.2).

## 27.7 Tooling ecosystem

| Tool | Purpose |
|---|---|
| `sigc build` | Builds the project from its `build.sig` (Chapter 24) |
| `sigc test` | Runs the project's test program, `tests.sig`, or the default driver (Section 27.11) |
| `sigc fmt` | The formatter: one canonical layout (Section 27.12) |
| `sigc nit` | The linter: correctness, memory, performance and idiom lints (Section 27.13) |
| `sigc run`, `sigc repl` | Runs a SigScript (`.sigs`) file or program; the interactive SigScript prompt |
| `sigc explain` | Explains a diagnostic code, a lint, a language concept, a file or a declaration (Section 27.15) |
| `sigc doc` | Generates documentation pages from declarations and their comments (Section 27.15) |
| `sigc decl` | Inspects and translates declarations (Section 23.11) |
| `sigc cache` | Inspects and collects the build cache (Section 24.10) |
| `std::syntax` | The frontend as a library, for writing tools (Section 27.14) |

`sigc build`, `test`, `fmt`, `nit` and `doc` run programs, not built-in
logic: a project can replace any of them with its own (Section 24.6.2).

## 27.8 Optimization levels

| Flag | Effect |
|---|---|
| `-O0` | No optimization, fast compile; the default for `sigc FILE` |
| `-O1` | Basic optimizations (constant folding, dead code elimination) |
| `-O2` | Full optimization (inlining, loop optimizations) |

`SIGMA.toml`'s `[build] optimize` also accepts `"Os"`, which is `-O1` until
the backend has a size-specific level. Defaults: a build target's `mode` is
`debug` (`-O0 -g`); `mode["release"]` is `-O2` (Section 24.4).

## 27.9 Post-mortem debugging

A program that dies from a signal leaves a core dump where the system is
configured to write one. With `-g`, a debugger maps the dump's addresses
to functions and source lines:

```bash
gdb ./main core
```

## 27.10 Error and warning codes

| Code | Scenario |
|---|---|
| R001 | Index out of bounds |
| R002 | Null pointer dereference |
| R008 | Misaligned access |
| W028 | Unsafe FFI call without `#[unsafe_ffi]` |
| W037 | Function compiled with `#[unchecked]` (informational, `-Z report-checks`) |

## 27.11 Testing (`std::test`)

Tests are part of the language. Sigma combines Rust's model (tests next to
the code they test, with access to its private items) with Go's (separate
test files that see only a module's exports), and runs both through one
harness in the standard library, `std::test`.

### 27.11.1 Test items

A test item is `@test[...]` with a name and a body, at the top level of
a module:

```sigma
func parse_digit[c: u8] return[i64] { return (c - 48) as i64; }

@test["digits"] {
    test::eq[parse_digit[48], 0];
    test::eq[parse_digit[57], 9];
}
```

In an ordinary build the items are skipped by the parser: they are never
checked or compiled, and the program is byte-for-byte the one without them.

Options follow the name:

```sigma
@test["parses later", skip = "grammar not written yet"] { ... }
@test["rejects 0", should_fail] { test::eq[parse_digit[47], 0]; }
@test["terminates", timeout = 500] { ... }
@test["vector path", targets = [amd64]] { ... }
```

| Option | Effect |
|---|---|
| `skip = "why"` | Reported as `SKIP name (why)` and counted as ignored; the body is still checked but never run |
| `should_fail` (or `= true`) | The test passes only when a check in its body fails; those failures are not printed |
| `timeout = MS` | The test runs in its own process, which is killed after `MS` milliseconds and reported as `timed out` |
| `targets = [a, b]` | Built only for those targets (`amd64`, `arm64`, `rv64`, or the triple names); elsewhere the body is not even compiled and the test is reported as skipped |

The old spelling `test "name" { }` is a P001 error that names the new one.

`sigc --test file.sig` is a test build. Each test item becomes a private
function of its module, so a test can call anything the module can. The
file's own `main` is dropped, and a generated `main` runs every test through
`std::test`. Only the root file's test items run; each module is tested
through its own root.

### 27.11.2 External tests

An external test file, by convention `name_test.sig` beside `name.sig`,
imports the module like any client does and so sees only its exports. In a
test build every function of the root named `test_xxx[]` (no parameters) is a
test called `xxx`:

```sigma
use[shapes];

func test_setup[] { ... }        // before the first test, when defined
func test_teardown[] { ... }     // after the last test, when defined

func test_area[] { test::eq[shapes::area[2, 3], 6]; }
```

Calling a `private` function of the module from such a file is C040, as from
any other module.

### 27.11.3 Checks, subtests, tables and cleanups

| Call | Meaning |
|---|---|
| `test::check[cond, "msg"]` | Fail the running test when `cond` is false |
| `test::eq[got, want]`, `test::eq_str[got, want]` | Fail with both values when they differ |
| `test::fail["msg"]` | Record a failure |
| `test::skip["why"]` | Report the test as SKIP |
| `test::run["name", f]` | Run `f` as the subtest `parent/name` |
| `test::table["name", n, f]` | Run `f[0]` .. `f[n-1]` as subtests `parent/name/i` |
| `test::cleanup[f]` | Run `f` when the test ends, the last registered first |

A failure does not stop the test or the run (Go's `t.Error`): every
selected test runs, and a failing subtest fails its parent.

### 27.11.4 Benchmarks

A `@bench["name"] { body }` item (it takes the same options), or `func bench_xxx[]` in an external test
file, is a benchmark. Benchmarks run only with `--bench`. The harness calls
the body repeatedly, doubling the count until the run takes `--benchtime`
milliseconds (200 by default), and reports the iterations and the time per
call; when the body calls `test::bytes[n]`, the report adds the throughput.
`--benchtime 0` calls each body once.

### 27.11.5 Running tests

| Argument | Effect |
|---|---|
| `--filter S` | Run only the tests whose name contains `S`; `a/b` also selects subtests |
| `--list` | Print the test and benchmark names, run nothing |
| `-q` | Print only failures and the summary |
| `-j N` | Run up to `N` tests at once, each in its own process |
| `--bench`, `--benchtime MS` | Run the benchmarks (27.11.4) |

A filter with `/` matches one level per part, like Go's `-run`:
`--filter parse/empty` runs the tests whose name contains `parse`, and
inside them only the subtests (and `table` rows) whose name contains
`empty`. Levels past the last part all run, so `--filter parse` runs every
subtest of the tests it selects.

With `-j N` each test runs in a child process of its own. Its output is
held until it ends and printed in registration order, so the report reads
the same as a sequential run. A test that crashes (a runtime error or a
signal) fails alone, with `FAIL name (exit code C)` or
`FAIL name (killed by signal S)`; the others still run. Benchmarks never
run in parallel: each waits for the running tests and runs by itself, and
`test_teardown` runs after the last test has finished.

The summary line is
`test result: ok. P passed; F failed; N filtered out`, and the exit code is
0 when every selected test passed, 1 otherwise. Since a test build is an
ordinary program, `sigc test` runs it like any other case: a fixture with
`// flags: --test` and its expected output.

### 27.11.6 A custom harness

A test root that defines `func test_harness[] return[i64]` replaces the
standard runner (Rust's `harness = false`). The cases are collected instead
of run, and the function decides what runs and what the exit code is:

| Call | Meaning |
|---|---|
| `test::count[]` | The number of collected tests and benchmarks |
| `test::name[i]`, `test::is_bench[i]` | Case `i`'s name and kind |
| `test::run_case[i]` | Run case `i` the standard way |
| `test::finish[]` | The standard summary; returns the standard exit code |

`sigc --harness f` names the harness function instead (any function of
the root returning `i64`). A build target asks for the same with its
properties (Section 24.4):

```sigma
use[std::build::plan];

func main[] {
    expr unit = plan::target["unit_tests"];
    unit.source["parser_test.sig"];
    unit.test[true];             // a test build with the standard harness
    expr fuzz = plan::target["fuzz_tests"];
    fuzz.source["parser_test.sig"];
    fuzz.harness["run_fuzz"];       // a test build whose cases go to run_fuzz
    plan::emit[];
}
```

`test` takes `true` or `false`; `harness` names a function, and implies
a test build.

The custom-harness table also includes `test::skip_reason[i]`,
`test::should_fail[i]` and `test::timeout[i]`, which give case `i`'s
`@test` options.

### 27.11.7 Writing a test runner (`std::test::harness`)

Some suites are not unit tests. A fixture suite runs a tool over files and
compares what it prints, the job a `run_all_tests.py` or a shell script
would do. `std::test::harness` lets such a runner be an ordinary Sigma
program that calls library functions, with no configuration language. Its cases run through `std::test`, so a runner gets
one process per case with `-j N`, `--filter a/b`, `--list`, `-q`, the
summary line, the exit code, and the usual checks (`test::eq`,
`test::run`, `test::cleanup`, ...):

```sigma
use[std::test];
use[std::test::harness];
use[std::process::cmd];

func check[p: str] {                          // one case per fixture file
    mut c = cmd::new[];
    c.arg["build/sigc"]; c.arg["fmt"]; c.arg["--stdin"];
    expr r = harness::run_input[c, harness::read[p]];
    test::eq[r.code, 0];
    harness::golden[harness::with_ext[p, ".out"], r.out];
}

func main[] return[i64] {
    harness::begin[];
    harness::each[harness::files["tests/fmt", ".in"], check];
    return harness::finish[];
}
```

| Call | Meaning |
|---|---|
| `harness::begin[]` / `finish[]` | Read the arguments; print the summary and give the exit code |
| `harness::each[paths, f]` | One case per path, named by it: `f[path]` |
| `harness::case["name", f]` | A case that is not a file: `f["name"]` |
| `harness::set_timeout[ms]` | Later cases run in their own process and are killed after `ms` |
| `harness::files[dir, ext]` | The files under `dir` ending in `ext`, sorted; dot directories are left out |
| `harness::read[p]`, `write[p, s]`, `exists[p]`, `mkdirs[p]` | Whole files; a failure fails the case |
| `harness::directives[text, "// "]` | `// key: value` lines, read with `.get`, `.all`, `.has`, `.int` |
| `harness::run[c]`, `run_input[c, s]` | Run a `cmd::Cmd` to the end; `.code`, `.out`, `.err` captured (`.why` when it did not start) |
| `harness::eq_text[what, got, want]` | Text equality; on a difference the first differing line of each |
| `harness::golden[p, got]` | `got` must equal file `p`; with `--bless` (or `SIGMA_BLESS=1`) `p` is rewritten |
| `harness::unescape[s]` | `\n \t \r \0 \\ \" \xHH` decoded, as in `expect-out-raw` |
| `harness::tmpdir[]` | A fresh directory for the running case, removed when it ends |
| `harness::cat[[a, b, ...]]`, `itoa[v]`, `with_ext[p, e]` | Strings for paths and messages |
| `harness::lines[s]`, `sort[v]`, `join_lines[v]`, `count_of[s, n]`, `has_line[s, pfx]` | Output as lists of lines |
| `harness::tool["SIGC", "build/sigc"]` | A program from an environment variable or a default, as an absolute path |

A runner is built and run like any program
(`sigc tests/harness/fmt.sig -o fmt && ./fmt -j 8`); `tests/harness/fmt.sig`
is the formatter's own suite; `tests/harness/` holds the others (`nit.sig`, `cli.sig`), which the Makefile runs with its `HARNESS` macro.

With `-v`, `finish[]` adds a paragraph under the summary line: what passed and
failed, where the failures are, the slowest case, and how many results a cache
had (a case calls `test::from_cache[]` when it found its result there):

```
✗ test ▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰▰ 412/415 passed · 3 failed (0:41)
  412 tests passed, and 3 failed. The failures were a.sig, b.sig and c.sig in
  tests/names. The slowest was tests/names/a.sig at 1.8 s. 290 results came
  from the cache.
```

`std::build::summary` writes it (`tests[...]`, `targets[...]`, `show[...]`), so
a tool of the project's own can say the same.

### 27.11.8 The project's test program (`tests.sig`, `TESTS.toml`)

`sigc test file.sig [args...]` builds that one file as a test build
(27.11.1) and runs it, passing the arguments of 27.11.5.

`sigc test` otherwise runs the project's test program, `tests.sig` in the current
directory (or `test.sig`), the way `sigc --build` runs `build.sig`
(Section 24.3). It is compiled for the host to `.sigma-cache/test/tests.runner`,
and compiled again only when it, a module it imports, or `sigc` changed. It is
run with `--sigc <this sigc>` and the rest of the command line, and its exit
code is that of `sigc test`. Without a test program, `sigc test` runs std's
default driver (`sigma/lib/std/test/driver.sig`), which is the small program
below.

The compiler knows nothing else about testing. What a directory of fixture
files means is a project's own policy, in its own harness program: this
repository's `tests.sig` routes a directory argument to
`tests/harness/fixtures.sig` (the `expect-*` files, one case per file and
target) or `tests/harness/project.sig` (the `test.txt` cases).

`harness::begin[]` reads `TESTS.toml` beside it (or `--config FILE`), and
`harness::suites[]` turns each `[suite.NAME]` table into one case, so the
smallest `tests.sig` is:

```sigma
use[std::test::harness];

func main[] return[i64] {
    harness::begin[];
    harness::suites[];
    return harness::finish[];
}
```

```toml
[run]
jobs = 1            # suites at once; 0 = every CPU (-j wins)
timeout = 0         # ms per suite, 0 = none
quiet = false       # as -q
suite_jobs = 0      # the -j each suite gets; 0 = every CPU

[suite.unit]
harness = "tests/harness/fixtures.sig"    # compiled, then run with -q -j N
args = ["tests/unit", "tests/lib"]        # the directories it walks
[suite.fmt]
harness = "tests/harness/fmt.sig"         # compiled, then run with -q -j N
[suite.tui]
cmd = ["sh", "tests/tui.sh"]              # any command; exit 0 passes
cmds = [["sh", "a.sh"], ["sh", "b.sh"]]   # several, in order, to the first failure
timeout = 60000                           # this suite only
args = ["--fast"]                         # appended to each of its commands
skip = "needs a terminal"                 # reported as SKIP, not run
```

A suite runs `harness`, then `cmd` and `cmds`; a failing step stops the ones after it. A failing suite shows the last 40 lines of its output. `sigc test --filter
unit`, `--list` and `-j 3` work as for any harness. A `-j N` given on the
command line is also a CPU limit: the run, and every compiler and program it
starts, stays on `N` CPUs. The suites and their tests draw from one pool of
`N` slots (`SIGMA_JOBSERVER`, or the pool already set there), so about `N`
tests run at once in all, and a long suite takes the slots others free. A `tests.sig` may do
more than `suites[]`, such as adding cases of its own, and may read
configuration tables of its own with `harness::conf_str`, `conf_int`,
`conf_bool`, `conf_list` and `conf_keys` (dotted keys, as in
`"suite.fmt.harness"`). A command's working directory is set with
`c.cwd[dir]` (`std::process::cmd`).

## 27.12 Formatting (`sigc fmt`)

`sigc fmt` gives Sigma source its one canonical layout. A project can exclude
files and directories that are not ordinary source (test fixtures, generated
inputs or embedded languages), without changing the layout itself.

```
sigc fmt file.sig dir/        format in place (a directory: every .sig under it)
sigc fmt --check dir/         name each file that is not formatted; exit 1
sigc fmt -l dir/              name each file that is not formatted
sigc fmt --diff dir/          show the changes as a unified diff
sigc fmt --stdin              standard input to standard output (also `-`,
                              or no paths): for editors' save hooks
```

A file that does not lex or parse is reported as the compiler reports it and
is left untouched (exit status 2). Every result is checked before it is
written: it must parse, and hold the same tokens (commas aside) and the same
comments as the original. A file is replaced by renaming a finished copy over
it, so an interrupted run never leaves half a file. Walking a directory skips
dot entries, `build`, `bootstrap`, `frozen` and `third_party`, and
generated files: those whose leading comment says the file is generated and
says "do not edit" (its generator owns its layout). Naming such a file formats
it anyway. Project exclusions come from the nearest `SIGMA.toml` above
each input path: from the rules files its `[fmt] rules` names (a path or an
array of paths, relative to the `SIGMA.toml`), else from `fmt.rules` beside
it, then from its own `[fmt.config]` table:

```toml
# fmt.rules
ignore = ["tests/**", "generated/version.sig"]
```

```toml
# SIGMA.toml
[fmt]
rules = "fmt.rules"     # the default when fmt.rules exists; may be an array
```

An entry is relative to the directory containing that `SIGMA.toml`, wherever
the rules file is. An entry
ending in `/**` excludes that directory and everything below it; any other
entry excludes one exact path. Exclusions apply both to directory walks and
to files named directly on the command line. They do not alter the formatter's
style or make malformed source acceptable.

The layout:

- **Indentation** is 4 spaces per level, never tabs. A line that continues
  a statement (the line before ends with a binary operator, or this one
  starts with one) is indented 4 more.
- **Line breaks** stay where the source has them. Lines end in LF, carry no
  trailing whitespace, and the file ends with exactly one newline.
- **Blank lines**: any run of them becomes one, so blank lines can still
  group statements. None follows an opening bracket or precedes a closing
  one, and one always follows a multi-line top-level item.
- **Comments**: four or more consecutive standalone `//` lines become one
  indented `/* ... */` block, with one source line per block line. A blank
  line breaks the run. Three or fewer lines, inline comments, tool directives
  such as `// unsafe:` and `// nit:ignore`, generated-file markers, and lines
  whose text contains `/*` or `*/` stay as line comments.
- **Spacing**: binary operators, `=`, `=>` and `->` have a space on each
  side; prefix operators, `::`, `.`, `@`, `#` and a call's or index's `[`
  have none. A comma, a `;` inside a line and a `:` have a space after them
  and none before. An empty block is `{}`.
- **Lists** in `[ ]` or `( )` with a comma follow their last element. With
  a trailing comma the list gets one element per line; without one it goes
  on one line if that fits in 120 columns, and is split (adding the comma)
  if it does not. A list holding a comment or a multi-line block keeps its
  own lines, and a list inside a condition (`if[...]`, `elif[...]`,
  `limit[...]`) is not split for length: a long condition breaks after its
  `&&` and `||`, where its author breaks it. So the trailing comma is how a list is kept split:

```sigma
func open[
    path: str,
    flags: i64,                // a trailing comma: one per line
] return[i64] {
    return connect[path, flags];   // no trailing comma, and it fits: one line
}
```

- **`use[...]`** item lists are sorted by name. Split, they end with a
  trailing comma before `from`, which the grammar allows:

```sigma
use[alloc, bytes, strings from std::core];
use[
    alloc,
    bytes,
    strings,
    from std::core
];
```

- **Alignment**: consecutive lines with the same indent line up the `=` of
  their statements (`expr`, `const`, `set` and the like), the types of a
  store's fields, and their trailing `//` comments. A blank line, a line of
  another kind or a change of indent starts a new group, so one long name
  does not push a whole file's columns to the right:

```sigma
store arena {
    mut parent:   allocator;
    mut head:     i64; // newest chunk, or 0
    mut last_len: i64;
}
```

- **Untouched**: comment text (only delimiters and layout are canonicalized),
  string literals including multi-line ones, and the bodies of `@asm`,
  `@sigil` and `internc` blocks, which belong to other languages.

`sigc fmt` changes layout only, never the program. Rewrites that change code
are the linter's (Section 27.13): two print statements in a row, for one, are
its `print-pair`.

## 27.13 Linting (`sigc nit`)

`sigc nit` finds code that compiles but is wrong, unsafe with memory, slow,
or more complex than Sigma needs. The compiler carries no linter: `sigc nit`
runs the project's `./nit.sig` if there is one, else std's default,
`std/nit/driver.sig`, a program built on `std::nit` (the driver: files,
jobs, nit rules, `--fix`) and `std::syntax` (27.14). Each file is
checked through parsing, name resolution and type checking, and nothing is
lowered, so a lint sees types as well as syntax. A report is an ordinary Zork
diagnostic with the lint's badge, crisp source position, `= why:` and
`= fix:` rows, and, where the change is mechanical, an edit:

```
[Zork][Nit] warning[N008] nit[redundant-bool]: Both branches return a bool literal: return the condition (or its negation)
```

The command:

```
sigc nit [paths...]           lint the files (a directory: every .sig under it,
                              generated files aside, as sigc fmt walks)
sigc nit --fix                apply every machine-applicable edit, then report
                              what is left (refused on a git work tree with
                              uncommitted changes unless --allow-dirty)
sigc nit --deny-warnings      every lint that warns is an error (for CI)
sigc nit --pedantic           turn the pedantic group on
sigc nit -D idiom -A c-idiom  a group or lint at deny, warn (-W) or allow (-A)
sigc nit -t arm32 --root dir  the target and project root to check for
sigc nit --list               every lint: code, name, group, default level
sigc explain redundant-bool   a lint's card: why it fires, a bad example, the
                              idiomatic Sigma (the code, N008, works too)
```

The exit status is 1 when a lint at deny level fired or a file did not
compile, else 0.

Every lint is in a group, and the group sets its default level:

| Group | Default | Lints for |
|---|---|---|
| `correctness` | deny | code that is wrong, or does nothing useful |
| `mem` | warn | memory and safety: Sigma's explicit memory, C calls and @asm |
| `perf` | warn | low-level performance traps |
| `idiom` | warn | code with a plainer Sigma spelling |
| `pedantic` | off | stricter rules (--pedantic turns them on) |
| `restriction` | off | rules a project opts into, such as an audit |

The lints:

| Code | Lint | Group | Reports |
|---|---|---|---|
| N001 | `identical-operands` | correctness | The same expression on both sides of a comparison, a logical operator, `-`, `^^`, `&` or `/` |
| N002 | `self-assign` | correctness | A place assigned its own value (`set x = x`) |
| N003 | `tautological-compare` | correctness | An unsigned value compared with zero in a way that is always true or always false |
| N004 | `empty-if` | idiom | An `if` with an empty body and no `else` |
| N005 | `constant-condition` | idiom | An `if` or `limit` condition that is a constant (`true`, `1 == 1`) |
| N006 | `print-pair` | idiom | Two `io::out` / `io::print` statements in a row, on one line or on consecutive lines |
| N007 | `bool-compare` | idiom | A comparison with `true` or `false` |
| N008 | `redundant-bool` | idiom | An `if` / `else` whose branches return `true` and `false` |
| N009 | `collapsible-if` | idiom | An `if` whose whole body is another `if`, neither with an `else` |
| N010 | `needless-return` | idiom | A bare `return;` as a function's last statement |
| N011 | `too-many-params` | pedantic | A function with more parameters than the `too-many-params` setting (default 7) |
| N012 | `infinite-loop` | pedantic | A `limit` loop with no condition and no `break`, `return` or `halt` in it |
| N013 | `missing-docs` | pedantic | A public function without a comment above it |
| N014 | `redundant-else` | pedantic | An `else` after an `if` body that always returns, breaks or continues |
| N015 | `undocumented-unsafe` | restriction | A public unsafe function without a `// unsafe: <reason>` line directly above it, or such a line above anything else |
| N016 | `public-unsafe` | restriction | A public unsafe function that the `public-unsafe` setting does not list, or a listed one that is gone |
| N017 | `precedence` | correctness | Arithmetic mixed into a shift or a bitwise operator without parentheses |
| N018 | `const-overflow` | correctness | A shift by the width of its operand's type or more |
| N019 | `ffi-size-mismatch` | correctness | A C function given a buffer and a byte count larger than the buffer |
| N020 | `unreachable-code` | correctness | A statement after a `return`, `break`, `continue`, `halt` or a block that always leaves |
| N021 | `shadowed-pointer` | mem | A binding that hides an outer pointer, slice or address of the same name |
| N022 | `ffi-unchecked-ret` | mem | The result of a C function (sigcc, a C header) thrown away |
| N023 | `unfreed-alloc` | mem | An allocation bound to a local that is never freed, returned, stored or passed on |
| N024 | `null-unguarded` | mem | An address from an allocation used before it is compared with 0 or null |
| N025 | `asm-callee-saved` | mem | An `@asm` body that returns (`ret`) after writing a callee-saved register it did not save |
| N026 | `large-copy-in-loop` | perf | A store or array of more than 64 bytes copied into a new binding inside a loop (`expr y = x;`) |
| N027 | `alloc-in-loop` | perf | A heap allocation that runs on every iteration of a loop |
| N028 | `redundant-cast` | perf | A value converted with `as` to the type it already has |
| N029 | `c-idiom` | idiom | A C library function called where Sigma's standard library has the native construct |
| N030 | `unused-binding` | idiom | A local binding that is never read |
| N031 | `unused-import` | idiom | A `use` name that nothing in the module refers to |
| N032 | `magic-number` | pedantic | An integer literal other than -1, 0, 1 and 2 inside a function body |
| N033 | `cyclomatic-complexity` | pedantic | A function with more decision points than the `cyclomatic-complexity` setting (default 25) |
| N034 | `guard-clause` | idiom | An `else` branch that always exits while the `if` branch can continue |
| N035 | `needless-unsafe` | idiom | An `@unsafe { }` block in which nothing needs unsafe |
| N036 | `raw-offset` | restriction | A field read through `deref[bitcast[p +% OFFSET, rawptr], T]` with a constant offset |
| N037 | `deep-nesting` | pedantic | Blocks nested deeper in a function than the `max-nesting` setting (default 5) |

Some of these need care to stay quiet on good code. `identical-operands`
leaves floating-point operands alone (`x != x` finds a NaN) and comparisons
of two literals (`constant-condition` reports those). `collapsible-if` and
`empty-if` leave an `elif` alone: it is one link of a chain. `unfreed-alloc`
counts a pointer as handed on when it is returned, stored, passed to any
call (a `free` among them) or deferred; owned results (`own T`, `T!E`) are
the compiler's to track (Chapter 31). `null-unguarded` looks at the
statements after the allocation in its block: a test of the pointer in an
`if` or `guard` condition before any arithmetic or `deref` on it is the
guard. `asm-callee-saved` reads an `@asm` body's lines: a write to rbx, rbp,
r12-r15, x19-x29 or s1-s11 needs a `push`, `stp`, `str` or `sd` of the
register in the body.

### 27.13.1 Configuration

Levels and settings are the project's nit rules, found from the
`SIGMA.toml` nearest the file (Section 24.2): first the rules files its
`[nit] rules` names (a path or an array of paths, relative to the
`SIGMA.toml`), else `nit.rules` beside it, in order; then the `[nit]` and
`[nit.config]` tables of the `SIGMA.toml` itself, so an inline setting wins.
Within each, a group's level comes first, then a lint's own, so a lint's
line wins over its group's. Each level is `"allow"`, `"warn"` or `"deny"`.
Then the command line applies: `--pedantic`, then `-A`, `-W` and `-D` in
the order given, then `--deny-warnings`.

A rules file holds the levels at its top and the settings under `[config]`:

```toml
# nit.rules
pedantic = "warn"
print-pair = "deny"
magic-number = "allow"

[config]
too-many-params = 9
cyclomatic-complexity = 30
max-nesting = 4
public-unsafe = ["lib/std/fs/file read_raw"]
```

```toml
# SIGMA.toml
[nit]
rules = ["nit.rules", "../shared/strict.rules"]
```

This repository keeps its policy in the root `nit.rules`; all maintained
source trees inherit it. Nested `SIGMA.toml` files under `tests/` are
fixtures for tests of independent project roots, not additional repository
policy.

`max-nesting` is how deep blocks may nest inside a function body before
`deep-nesting` reports (the body itself is level 0). `public-unsafe` lists the public unsafe functions a project accepts, each as
its file's path from the `SIGMA.toml` directory without `.sig`, a space and
the function's name; an entry whose function is gone from its file is
reported too. A key that names no lint, group or setting, a level other
than the three, or a rules file that does not exist is D047.

### 27.13.2 Turning a lint off in the source

A comment directly above a line turns lints off for that line, naming lints
or groups and saying why:

```sigma
// nit:ignore[magic-number] the GBA's display is 240 pixels wide
expr width = 240;
```

`@nit allow[...]` before a function turns lints off for all of it:

```sigma
// the main loop: one frame per vertical blank, until the power goes
@nit allow[infinite-loop, "the console has no exit"]
func run[] {
    limit {
        frame[];
    };
}
```

### 27.13.3 Fixes

Where the change is mechanical the report carries an edit, and `sigc nit
--fix` applies them, file by file, the same way `sigc --fix` applies
Zork's: `bool-compare` (`x == false` becomes `!x`), `redundant-bool` (the
`if` becomes `return cond;`), `self-assign` and `needless-return` (the
statement goes), `print-pair` (the two calls become one `io::print`),
`precedence` (the parentheses are added), `redundant-cast` (the `as` goes) and
`unused-import` (the name, or the whole `use`, goes). Run `sigc fmt`
afterwards: a fix keeps the text around it as it was.

## 27.14 The frontend as a library (`std::syntax`)

`std::syntax` gives a program the compiler's frontend: it parses and checks
a file the way `sigc` would and hands over the result as a read-only tree.
`sigc nit` is written on it, and a project's own checks, generators and
analysis tools can be too. A program that uses it links the frontend, so it
is built with the toolchain tree on its search path, as `sigc nit` builds
its driver (`-L <root> -L <root>/sigma/compiler/core`).

```sigma
use[std::io];
use[std::syntax];

// every function of the file, with its line
func list[p: syntax::Program] return[i64] {
    mut f = p.root[].first[syntax::Role.Items];
    limit[!f.is_none[]] {
        if[f.kind[] == syntax::Kind.Func] {
            io::print[f.name[], " ", f.line[], "\n"];
        };
        set f = f.next[];
    };
    return 0;
}

func main[] return[i64] {
    return syntax::analyze[["main.sig"], list];
}
```

`syntax::analyze[argv, f]` runs the frontend on the file and the options in
`argv` (as `sigc FILE ...` takes them) through type checking, then calls `f`
with the `Program`; its result is the program's exit status.
`syntax::parse[argv, f]` stops after the parse: no imports are read, and
types and declarations are none. `syntax::use_sigc[path]` names the
toolchain when the program does not run from inside one.

`syntax::parse_source[argv, f]` is `parse` for a tool that reformats source:
the tokens are the lexer's, and an f-string stays one token, so the tool never
sees its pieces. The frontend runs once per process, so a tool that also has
to look at its own output uses the text entry points, which may be called
again and again once it has run: `syntax::lex_text[path, text]` lexes text
and `syntax::parses[path, text]` says whether it parses, reporting as the
compiler would. `sigc fmt` is written that way: it formats a file, then
checks that the formatted text parses and holds the same tokens and
comments.

The tree is made of handles:

| Type | What it gives |
|---|---|
| `Program` | `root[]`, `path[]`, `abs_path[]`, `project_dir[]`, `modules[]`, `walk[from, f]`, `report[d]`, `error_count[]` |
| `Node` | `kind[]`, `child[role]`, `list[role]`, `first[role]` / `next[]`, `children[]`, `attrs[]`, `name[]`, `literal[]`, `operator[]`, `call_kind[]`, `flags[]`, `ty[]`, `decl[]`, `span[]`, `stmt_span[]`, `line[]`, `column[]`, `in_root[]`, `generated[]` |
| `Type` | `kind[]`, `bits[]`, `signed[]`, `size[]`, `elem[]`, `len[]`, `name[]`, `decl_node[]` |
| `Decl` | `kind[]`, `node[]`, `name[]`, `ty[]`, `flags[]`, `in_root[]` |
| `Span`, `Token` | byte offsets into the root file's text (`syntax::source[]`), and its tokens (`syntax::tokens[]`) |
| `Diagnostic`, `Edit` | a report with a code, level, span, message and edits that `--fix` applies |

A node's kind is one of the surface forms (`Kind.If`, `Kind.Apply`,
`Kind.Set`, ...), folded so that one form has one kind; its children are
reached by role (`Role.Cond`, `Role.Then`, `Role.Args`, ...). Kinds, roles,
operators and call kinds are enums that only grow: every one has an
`Other` for what a newer compiler makes, so a tool written today keeps
building. The compiler's internal node numbers never reach a program.

A diagnostic goes out through Zork like the compiler's own, with the
badge, source line and edits:

```sigma
use[std::syntax];

func check[p: syntax::Program] return[i64] {
    expr r = p.root[];
    if[r.first[syntax::Role.Items].is_none[]] {
        mut d = syntax::at[r, "X001", "This file declares nothing"];
        set d.level = syntax::Level.Warning;
        p.report[d];
    };
    return 0;
}
```

## 27.15 Explaining and documenting (`sigc explain`, `sigc doc`)

Zork's grammar engine (Section 23.14) does not only explain errors. The
same lexicon, morphology and sentence rules that write a diagnostic's
`= why:` row describe a declaration in English, from what the parser read:

```
sigc explain S009                   a diagnostic code's card
sigc explain S009 --about a.sig:12  that report of that file, at length
sigc explain missing-docs           a lint's card
sigc explain provenance             a language concept, as this book states it
sigc explain --concepts             every concept
sigc explain src/ring.sig           a file: its header comment and declarations
sigc explain src/ring.sig::fill     one declaration (Store::op for an op)
sigc explain std::uuid::v7          a standard library module or declaration
sigc explain 'pure func f[x: i64] return[i64]'
                                    a declaration written inline
```

`--md` writes Markdown instead of terminal text, and `--all` keeps a file's
private declarations. For a declaration the explanation is its signature,
the comment above it as written, and a paragraph:

```sigma
pre[n > 0 && n <= len[out]]
post[result >= 0 && result <= n]
@profile[no_alloc, no_panic]
export func fill[n: i64, out: noescape mut slice[u8], r: inout Ring] return[i64] { ... }
```

```
fill is an exported function that takes n (a signed 64-bit integer), out (a
non-escaping, mutable slice of unsigned 8-bit integers) and r (an in-out Ring
value), and returns a signed 64-bit integer. It only borrows out: no pointer
into it outlives the call. It may change r in place: the caller sees the new
value after the call. It requires that n is positive and at most the length of
out, and it ensures that the result is between 0 and n. It never allocates and
never panics.

See also: noescape, exclusivity, pre, post, profiles (sigc explain NAME)
```

The first sentence is `sigc decl explain`'s (Section 23.22). The rest
come from what is attached to the declaration: parameter modes (`own`,
`noescape`, `inout`), the effect level (Section 17.9.1), `pre` and `post`
clauses, `@profile` entries (Section 17.9.3), and for a store its
invariants and ops. A condition is written in the words `@decl` reads
(`is at least`, `is between A and B`, `is positive`, an adjective for an
`is_X` predicate), so a sentence reads back as the same condition; what
has no English, such as a call to an unknown function, is quoted as code.
Clauses about one subject are coordinated, as SimpleNLG does: "x is
positive and at most 10". The file is only parsed, never checked, so a file
that does not type-check still explains.

A concept's text comes from this book: `tools/zork/genconcepts.sigs` reads
the section each concept names (`tools/zork/concepts.list`) into a
registry the compiler embeds, with the section's opening prose, its first
table and example, and its subsections. Change the book, then regenerate.

`sigc doc` writes documentation pages. Like `sigc fmt` and `sigc nit`
it runs a program: the project's `./doc.sig`, else `std/doc/driver.sig`,
built on `std::doc`:

```
sigc doc [paths...]     the .sig files under each path (default: .)
  -o DIR                    where the pages go (default: build/doc)
  --html                    HTML pages with a stylesheet, instead of Markdown
  --public                  public declarations too, not only exported ones
  --all                     private declarations too
  --title T                 the index page's title
```

By default only exported declarations are documented (Section 20.3). Each
module gets a page (its header comment, a contents list, then per
declaration the signature, comment and Zork's paragraph); an index lists
the modules with the first sentence of each header. The concepts the
paragraphs lean on link to pages of their own, written by
`sigc explain NAME --md`. In a comment, lines indented two or more spaces
are an example and become a code block. The facts come from
`sigc explain --facts FILE...`, one record per line (`file`, `mdoc`,
`item KIND NAME LINE VISIBILITY`, `sig`, `doc`, `say`, `see`, `end`), so a
project's own `doc.sig` can lay out pages its own way.

# Part VI — Implementation

# Chapter 28: The Compilation Pipeline and Compiler Frontend

The Sigma compiler transforms source code into executable machine code
through a series of deterministic phases. This chapter describes the
pipeline from source file to binary, and then the implementation of the self-hosted frontend: the lexer, parser, and
semantic analyzer written in Sigma.

The pipeline also accepts C. The bundled C compiler sigcc (Section
26.4.2) is a second frontend targeting the same sigIL IR: C source lowers
to sigIL and shares the optimizer, register allocator, and backends with
Sigma code.

## 28.1 Pipeline overview

```
 sources (.sig)
     │
     ▼
 sigc driver ── finds SIGMA.toml, resolves use[...] paths, builds the module
     │          graph (cycles condensed), computes each module's cache key,
     │          and starts one compile per changed module, up to -j N at once
     ▼
 sigc --unit (one process per module)
     │  lexing     → 16-byte tokens over the source text
     │  parsing    → AST (112-byte nodes in a bump region), with error recovery
     │  semantics  → types, names, inference, folding, escape, mutability,
     │               exhaustiveness, contracts; generics instantiated
     │  lowering   → sigIL text (memory slots, no phi nodes) and the
     │               module's interface (.sigi)
     ▼
 sigil (the backend, one process per module)
     │  SSA construction, optimization (inlining, GVN, GCM, LICM, range
     │  analysis, e-graph rewriting, SROA, loop vectorization), instruction
     │  selection, register allocation, and a built-in assembler that writes
     │  the ELF object directly
     ▼
 sigld (the linker) ── links the objects in import order with the runtime
     │                 and libsig into a static ELF executable (or a dynamic
     │                 one, or a shared library); --linker=cc uses the C compiler
     ▼
 executable
```

## 28.2 Phase details

### 28.2.1 Project discovery and module resolution

Safety:

- detects duplicate `main` across modules (C023);
- resolves paths relative to the project root (`SIGMA.toml`) or the
  importer's directory;
- reports missing modules with a full search-path listing (D039);
- condenses import cycles into units, rejecting two run-time
  initializations in one (D049), so the unit graph is a DAG.

This phase parses each file once, to find its `use` declarations. From
the DAG it derives the compilation order (topological, dependencies first)
and, for every module, its cache key (Section 18.12.2). Phases 2 to 6 then
run once per module whose key changed, in a process of their own (`sigc
--unit`), with interfaces as the only cross-module input.

Speed:

- module resolution is cached: each module is loaded once per compilation;
- a module whose key is unchanged is not compiled at all, and the modules
  whose imports are done compile in parallel (Section 28.3.1).

### 28.2.2 Lexing

Safety:

- detects unterminated strings, invalid escape sequences, malformed
  numbers and invalid UTF-8 (L002-L017), each at the offending byte;
- source line and column tracking for precise error reporting.

Speed:

- no lookahead: the lexer emits tokens in a single pass;
- character classification uses a 256-byte table (O(1) per character);
- tokens are 16-byte records in one array; a token's text is a view of the
  source, never a copy.

### 28.2.3 Parsing

Safety:

- recursive descent with one-token lookahead, and a Pratt parser for
  expressions;
- detects syntax errors (P001-P040) and recovers: a stack of expected
  closers lets it skip to the next statement or declaration, so several
  errors are reported in one compile;
- AST nodes carry their source spans for precise error reporting;
- nesting depth is limited, so malicious input cannot overflow the stack.

Speed:

- one pass, no backtracking;
- AST nodes are fixed-size 112-byte records in a bump region.

### 28.2.4 Semantic analysis

Safety:

- full type checking (S004-S008, S011, S037-S038);
- escape analysis (S012-S015) catches dangling pointers;
- mutability enforcement (S009);
- exhaustiveness checking for `match` (S041);
- generics monomorphization with bounds checking;
- nothing is checked or skipped silently: what the compiler cannot prove
  becomes a visible runtime check, listed under `-Z report-checks`.

Speed:

- the type graph is a pool of 24/32-byte nodes (O(1) allocation);
- the symbol table is an open-addressing hash table (load factor 0.7, O(1)
  lookups);
- constant folding is fast, with no heap allocations for small constants;
- within a module, functions are checked in call-graph SCC order, callees
  first, so that inferred error sets (Section 23.4.3) are known before
  their callers are checked;
- imported modules are never re-analyzed: their declarations and
  constant values come from their interfaces (Section 18.12), and only
  the bodies an interface carries are checked, on demand.

Semantic analysis is the slowest phase. Optimizations: quick-reject checks
(mutability, arity) before full type unification; memoized type
equivalence; and deferred generics monomorphization, so only instantiated
generics are processed.

### 28.2.5 sigIL lowering

The frontend lowers each function to sigIL text (Chapter 29): locals are
memory slots, control flow is basic blocks and jumps, and there are no phi
nodes. The backend builds SSA form from the slots, so the frontend needs no
dominance computation. Lowering is one pass over the checked AST, linear in
its size.

Symbol names come from the module's canonical path (Section 18.6), with
`::` spelled `.` in sigIL: function `out` of `std::io` is `@std.io.out`,
its globals are `g.std.io.<name>`, and its stores are `@S.std.io.<Name>`.
The names depend only on the path and the declaration, never on the order
in which modules were loaded, so a module compiled alone refers to its
imports' symbols by the same names their own compilations define.

Integer widths arrive at this phase as exact compile-time values: width
expressions are folded with exact arithmetic (Chapter 21) and emitted as
the parameterized `int<N, signed>` sigIL type, so a width such as
`u65536` is an ordinary IR type with no special casing. Its
implementation status and staged lowering are covered in Sections 29.14
and 30.10.

### 28.2.6 Code generation (backend)

Safety:

- null checks only for pointers from outside the type system (`rawptr`,
  foreign code); `T | null` values are proven non-null before use;
- bounds checks for array indexing (on by default; only
  `-C bounds-check=off` removes them, Section 27.5.1);
- the sigIL verifier rejects malformed input before any pass runs
  (Section 29.7).

Speed and quality: sigil, the backend, derives from QBE and adds an
optimizer: SSA construction, inlining (also across modules, from the
`.inl` bodies a module's compile leaves beside its interface), global value
numbering, global code motion, loop-invariant code motion, range analysis
that removes provably redundant checks, e-graph rewriting from a rule
table, scalar replacement of aggregates and loop vectorization. Register
allocation and instruction selection are per target. The backend is
specified in detail in Chapters 29 and 30.

### 28.2.7 Assembling and linking

- sigil's built-in assembler writes the ELF object directly for amd64,
  arm64, rv64 and arm32; no external assembler runs.
- Each object is cached under the module's key (Section 18.12.2).
- Generic instances are emitted with weak linkage in every module that
  uses them, and the linker keeps one copy of each (Section 18.12.3).
- sigld, the linker written in Sigma, links the objects with the runtime
  and libsig: statically with no libc by default; `--dynamic`, `--pie`,
  `--shared` and `--libc` select the other forms, and `--linker=cc` hands
  the link to the C compiler.
- The entry stub, written per program, calls the `mixed` module
  initializers in import order, then the hooks and `main` (Section 18.3).

## 28.3 Parallelism and incremental compilation

### 28.3.1 Parallel compilation (`-j N`)

The compiler supports file-level parallelism:

- each `.sig` file is compiled independently (lexing, parsing, semantic,
  lowering, codegen), against the interfaces of its imports;
- dependencies are resolved first (module graph), then files compile in
  topological order; a module starts as soon as every module it imports
  is done, and the independent ones run at the same time, up to `-j N`
  (the host's CPU count by default);
- `sigc test -j 8` runs up to 8 test cases at a time, each in its own
  process.

The link order does not depend on the scheduling: the objects are linked
in import order whatever order they finished in, and each module's output
depends only on its own inputs.

Cross-module inlining needs no shared process: a module's compile leaves
the bodies worth inlining beside its interface, and its importers' compiles
read them.

### 28.3.2 Purity and parallel compilation

Parallelism is per module: each module's compile is a process of its own,
and modules whose imports are done compile at the same time. Sigma's purity
rules would also allow parallelism within a module, scheduled over a
reference graph of functions; that design is in Appendix D.4.

### 28.3.3 Incremental compilation

- The compiler caches each module's interface, sigIL, and object file
  under the module's key: a SHA-256 over the source bytes, the interface
  hashes of its direct imports, the compiler identity, the target, the
  options, and the other files its compilation read (Section 18.12.2).
- A module whose key is unchanged is not recompiled. File modification
  times are never used: they differ across checkouts and machines, and
  they change when meaning does not.
- Recompilation propagates through interfaces, not files. If a recompiled
  module's interface is byte-identical to the cached one, its importers'
  keys do not change and they are not rebuilt; a comment or a body edit
  stops at the module that contains it.

The cache lives in `.sigma-cache/mod/<arch>/`, beside the target cache of
Section 24.5.

## 28.4 Memory management

The frontend allocates from bump regions: tokens, the AST, the type
database and the sigIL text each grow in regions that are released as a
whole, never object by object. A module's compile is a short process, so
nothing is collected; the driver frees the regions of one phase before the
next when a large module would otherwise hold them all (the formatter and
linter runners do the same between files).

## 28.5 Error handling and recovery

Errors are reported through the Zork protocol (Chapter 23) with full
context: source location, phase, expected and found types. The lexer
reports every lexical error in a file and stops; the parser recovers and
reports every syntax error; semantic analysis reports the errors it finds
and stops before lowering. Warnings are emitted but do not stop
compilation. Zork messages are constructed only when an error occurs.

## 28.6 Build artifacts

| Artifact | Path | Purpose |
|---|---|---|
| Module objects, interfaces, `.inl` bodies | `.sigma-cache/mod/<arch>/` | separate compilation (Section 18.12) |
| Build runners and target outputs | `.sigma-cache/build/`, the build's output paths | `build.sig` (Chapter 24) |
| Executable | the `-o` path | final binary |
| Intermediate sigIL and objects | beside the output with `--keep` | inspection |

## 28.7 The lexer (implementation)

Sections 28.7 to 28.10 describe how the frontend is built. The token and
node records are shown exactly; the other stores in these sections are
simplified models of the records in `sigma/compiler/core/`, named for what
they hold rather than copied field by field.

The lexer is a single-pass scanner that converts a source buffer into a
token stream. It is implemented as a Sigma store with pure functions.

Token structure (16 bytes):

```sigma
store token {
    mut kind: i16;  // T_* or KW_BASE + a keyword's id
    mut rec:  u16;  // its text record, or 0 for a synthesized token
    mut len:  i32;  // the text's length in bytes
    mut id:   i32;  // an identifier's or keyword's symbol, else 0
    mut off:  i32;  // its byte offset in the record's text
}
```

A token's line and column are not stored: the lexer builds a line table
while it scans, and a position is computed from `off` when a diagnostic
needs it.

Lexer algorithm:

1. Maintain a current position (`ptr[u8]`) in the source buffer.
2. Skip whitespace and comments (`//` and `/* */`).
3. Recognize tokens:
   - identifiers and keywords (via a hash table);
   - integer literals (decimal, hex, binary);
   - float literals (decimal with `.`);
   - string literals (with escapes);
   - character literals (`'a'`);
   - operators and punctuation (`+`, `-`, `->`, `::`, and so on).
4. Emit a token and advance.
5. At EOF, emit `T_EOF`.

Each module's file is lexed in its own compile (Section 28.2.1); there is
no global token stream.

Lexical rules. The lexer is where malformed text is caught: a token that
cannot be well formed is reported here, with what is wrong with it, rather
than left to the parser to report as an unexpected token.

- Source files are UTF-8 with LF or CRLF line endings. A byte order mark at
  the very start is skipped; invalid UTF-8 is L014 and a bare carriage return
  is L017 (reported once per file).
- Identifiers follow Unicode UAX #31: an XID_Start character or `_`, then
  XID_Continue characters (`café`, `π`, `名前`). Any other character is L016.
  Invisible and space-like characters (zero-width space, no-break space, a
  byte order mark past the start) and bidirectional controls are L017 in code;
  in comments and strings a bidirectional control is warning W040.
- Numbers: `digits`, `0x`/`0o`/`0b` followed by digits of that radix (L009 when
  there are none, L010 for a digit the radix lacks), a fraction `.digits`, and
  an exponent `e`/`E` with an optional sign and digits (L012 without digits).
  The separator `_` goes between two digits or right after a radix prefix
  (`1_000_000`, `0x_FF`); anywhere else it is L011. Letters running into a
  decimal number are L007 (`2name`; literal suffixes such as `42_u32` are
  reserved), and a second decimal point is L008 (`1.2.3`; `1..5` is a range).
- A character literal holds exactly one Unicode scalar, a byte literal exactly
  one byte; otherwise L013. An escape counts as one.
- Escapes are those of Section 4.4: an unknown one is L005 (`\u{...}` is
  reserved), a malformed `\xNN` is L006, and a backslash at the end of a line
  or of the file is L015 (there is no line continuation). An unterminated
  string is L002, an unterminated block comment L003, and any other invalid
  character L004.
- The raw bodies of `@asm`, `@sigil` and `internc` end at the brace that
  closes them, not counting braces inside their own comments and strings
  (`//`, `/* */` and `"..."` in assembly; `//`, `#` and `"..."` in sigIL; C's
  comments, strings and character constants in `internc`).

Lexing a source reports every lexer error in it, then stops the compiler: the
parser never sees a malformed token stream, so lexer errors are not followed by
parse errors that only result from them. Each error points at the offending
text itself, also inside a string that spans lines. The lexer is O(N) over the source and produces deterministic output.

## 28.8 The parser (implementation)

The parser is a recursive-descent parser with a Pratt parser for
expressions (precedence climbing). It consumes the token stream and
produces an AST.

Parser state:

- the current token;
- a stack of expected closers (for error recovery);
- a bump region for AST nodes (112-byte records, Section 28.9).

Top-level parsing:

1. Parse `mode[...]` if present.
2. Parse `use[...]` declarations (the driver has already resolved their
   paths; they become use nodes).
3. Parse top-level declarations: `store`, `func`, `pred`, `timeline`,
   `const`, `type`, global `expr`, and the `private` / `export` modifiers.
4. Each declaration is added to the module's symbol table.

Statement parsing:

- `set ... = expr;` becomes a `set` statement node;
- `if[...] { ... } elif[...] { ... } else { ... };` becomes an `if` statement node;
- `limit[init][cond][step] { ... }` becomes a `limit` statement node;
- `match x { pattern => expr, ... }` becomes a `match` statement node;
- `return expr;` becomes a `return` statement node;
- `break;` becomes a `break` statement node;
- `halt;` becomes a `halt` statement node;
- `f[args];` becomes an `expr` statement node;
- `expr x = expr;` becomes an `expr_bind` node (local);
- `{ ... }` becomes a `block` node.

Expression parsing (Pratt): prefix handlers cover literals, identifiers,
`addr`, `deref`, and unary `-`, `!`, `~`; infix handlers cover the binary
and comparison operators; postfix handlers cover `[arg]` (function call),
`[idx]` (indexing), and `.field` (member access).

Error recovery: on a parse error, the parser consumes tokens until a
synchronization point (semicolon, closing brace, or top-level delimiter),
then continues, so multiple errors can be reported in one compilation.

## 28.9 AST representation

An AST node is a fixed 112-byte record (`sigma/compiler/core/defs.sig`):

| Offset | Field |
|---|---|
| +0 | kind (`N_*`, declared by the feature that owns the construct) |
| +8 | position (line and column) |
| +16 | source id |
| +24 .. +64 | six kind-specific slots (`a` .. `f`): children, operators, values |
| +72 | next sibling in a list |
| +80 | type, set by semantic analysis |
| +88 | flags |
| +96 | symbol of a declaration, set by semantic analysis |
| +104 | extension record, for the few nodes that need more (declarations' token ranges and contracts, provenance of generated code) |

Nodes come from a bump region and are never freed one by one. Each
language feature (`sigma/compiler/features/<feature>/`) defines its node
kinds and the parse, check and lower functions for them, so one directory
explains one construct end to end.

## 28.10 Semantic analysis (implementation)

The semantic pass is the most complex phase. It performs type inference,
name resolution, constant folding, and safety checks, walking the AST and
producing an annotated AST with resolved types.

### 28.10.1 Type graph

Types are nodes in the type graph (Chapter 2):

```sigma
store TypeNode {
    kind: i32;      // KIND_PRIMITIVE, KIND_UNION, KIND_ARRAY, KIND_FUNC, etc.
    elem: i64;      // pointer to base type (for array: element; for union: left)
    sub: i64;       // additional data (for array: size; for union: right)
    extra: i64;     // for func: params array pointer
}
```

The built-in types (`i64`, `u8`, `f64`, `bool`, `char`, `str`, `void`,
`any`, `null`, `ptr`) are pre-allocated during `sem_type_init[]`.

### 28.10.2 Name resolution

The semantic pass maintains a scope stack; each scope is a hash table
mapping identifiers to symbol records:

```sigma
store Symbol {
    name: cstr;          // identifier string
    ty: ptr[TypeNode] | null;   // resolved type (null if not yet inferred)
    flags: i32;         // is_mutable, is_const, is_global, is_param, is_type
    scope_depth: i32;   // for shadowing detection
}
```

The lookup algorithm follows Chapter 19: search the current block scope
(locals), the function scope (parameters, `expr` bindings), the module
scope (top-level declarations), then imported selective bindings; if not
found, error C020.

### 28.10.3 Type inference

Inference follows Chapter 16, bidirectionally. `sem_infer_type[e,
expected]` returns a `ptr[TypeNode]`: if `expected` is null (no constraint), the
type is inferred from the expression; if provided, assignability is checked
and coercions applied.

### 28.10.4 Constant folding

Pure expressions with CTV operands are folded during semantic analysis
(Chapter 21). The CTV interpreter evaluates arithmetic, comparisons, and
logical ops on CTVs with arbitrary-precision exact arithmetic; evaluates pure function calls with CTV arguments; expands `sym`
expressions into CTV graphs; and reports P031 on failure (division by zero,
overflow, undefined symbol). Folding happens in place: the AST node's type
is updated to the folded CTV type, and the node is replaced with an
constant node.

The same arithmetic handles compile-time type generation: the canonical
form `int[signed=S, width=N]` accepts any `CTV_Int` for `N`. Range proofs,
overflow checks and packed struct width verification during semantic
analysis also use it.

### 28.10.5 Generics monomorphization

Generic functions and stores are instantiated when used with concrete type
arguments (Chapter 16). The definition is stored as a template with type
parameters; when a generic is called, the concrete type arguments are
collected from the call site, the AST is cloned with the parameters
substituted, the clone is type-checked with bounds checking, and the
instantiation is added to the module's symbol table. Instantiations are
cached by the list of type arguments, so repeated use within a module
reuses the clone.

Instances of a generic declared in another module are built from the body
stored in that module's interface, in the defining module's scope. Each
instance's symbol name is derived only from the defining module's path,
the generic's name, and the canonical spelling of its type arguments, never
from the order in which instances were requested, so every module that
instantiates `c::box[i64]` produces the same symbol. Instances are emitted
with weak linkage (Section 29.3) and the linker keeps one. There is no
cache of instances shared between modules: sharing one would make modules
depend on each other's compilation, and the import graph is meant to be
the only dependency.

### 28.10.6 Escape analysis

The semantic pass tracks pointer provenance and ownership (Chapter 5).
Each AST node that produces a pointer-bearing value carries a provenance
tag (`PROVENANCE_STACK`, `PROVENANCE_STATIC`, `PROVENANCE_HEAP`,
`PROVENANCE_BORROW`, `PROVENANCE_UNKNOWN`). Scoped tags also carry a root,
which is a local or parameter of the current function. `sem_provenance[e]`
returns the pair.

Three analyses run per function, each a single forward dataflow pass:

- **Escape:** S012 (return, outside the single-source rule), S013 (store
  into a global), S014 (store through `deref`, outside same-root region
  stores), S015 (argument to a parameter that is neither `noescape` nor
  `inout`).
- **Ownership and invalidation:** moved bindings (S017), duplicated or
  illegally moved owned values (S020), and bindings rooted at an
  invalidated root (S018). Call sites are also checked for `inout`
  exclusivity (S019).
- **Initialization:** definite assignment for non-zero-valid bindings
  (S023).

None of them looks into another function's body. Each consults only
signatures: parameter modes and effect levels.

### 28.10.7 Closure semantic checks

The semantic pass performs closure-specific checks:

- **Capture resolution**: every captured identifier must exist in the
  immediately enclosing lexical environment. Missing captures trigger S063.
- **Environment layout**: the compiler constructs the closure environment
  layout deterministically from capture entries in source order.
- **Lifetime/escape classification**: borrow-capturing closures that escape
  the defining scope are rejected (S064).
- **Closure type checking**: `func` and `closure` types are never
  interchangeable. Non-zero-capture closure to `func` conversion is
  rejected (S066). Closure in FFI context without adapter is rejected
  (S067).

### 28.10.8 Mutability and exhaustiveness checks

`set` on an immutable target triggers S009 (Chapter 15); the check uses
the l-value's mutability flag from the symbol table or field declaration.
`match` statements must be exhaustive (Chapter 10): the pass collects all
variants of the discriminant's domain — union tags, enum variants, boolean
states, or integer ranges for finite types — and verifies the pattern set
covers them, with `_` wildcards and range arithmetic included in the
coverage computation. Gaps report S041 naming exactly what is missing.

## 28.11 Frontend performance

- Region allocation: no per-node deallocation; the bump allocator is O(1).
- Compact records: 16-byte tokens, 112-byte nodes, text as views of the
  source.
- Constant folding: compile-time values are small tagged records; folding
  is O(1) for fixed-width arithmetic.
- Separate compilation: an unchanged module costs a cache lookup, and an
  edit that keeps a module's interface stops at that module (Section
  28.3.3).
- Parallelism across modules, up to `-j N`.

The frontend is written in Sigma, which ensures the compiler is written in
the language it compiles, benefits from Sigma's safety features, and is
easier to maintain and extend. The bootstrap path that made this possible
is Chapter 32.

## 28.12 Frontend error codes

| Code | Phase | Description |
|---|---|---|
| L002-L006 | Lexer | Lexical errors (unterminated string, invalid escape, etc.) |
| P001-P036 | Parser | Syntax errors |
| S004-S015, S037-S044, S056-S062 | Semantic | Type errors, escape violations, mutability, etc. |
| C020 | Semantic | Undefined identifier |
| D039 | Module resolution | Module not found |

# Chapter 29: sigIL: The Intermediate Language

sigIL (Sigma Intermediate Language) is the compiler's internal IR: a
strictly typed, SSA-based language that sits between the Sigma AST and the
architecture-specific backends. sigIL is derived from QBE. It keeps
QBE's SSA form and block structure, and adds stronger type safety,
explicit memory semantics, and Sigma-specific features: fat pointers,
bounds checks, Unicode types, and tagged unions.

sigIL is target-independent. Every operation is explicitly typed; memory
is accessed through typed pointers; and the IR can be validated for dominance, type consistency, and
block termination before code generation.

## 29.1 The sigIL type system

All values in sigIL have a concrete type. Types are structural, except for
named types.

### 29.1.1 Primitive types

| sigIL | Width | Description |
|---|---|---|
| `i1` | 1 bit | Boolean (0/1) |
| `int<N, signed>` | N bits | Parameterized integer (N is a positive integer, signed is 0 or 1) |
| `i8` | 8 bits | Signed byte (alias for `int<8, 1>`) |
| `u8` | 8 bits | Unsigned byte (alias for `int<8, 0>`) |
| `i16` | 16 bits | Signed half-word |
| `u16` | 16 bits | Unsigned half-word |
| `i32` | 32 bits | Signed word |
| `u32` | 32 bits | Unsigned word |
| `i64` | 64 bits | Signed long |
| `u64` | 64 bits | Unsigned long |
| `i128` | 128 bits | Signed quad-word |
| `u128` | 128 bits | Unsigned quad-word |
| `f32` | 32 bits | Single-precision float (IEEE 754) |
| `f64` | 64 bits | Double-precision float |
| `f128` | 128 bits | IEEE 754 binary128, only as a field of an aggregate (below) |
| `char` | 32 bits | Unicode scalar (identical to `u32` but distinct for type checking) |

`f128` is never a value: no instruction computes with it, and it is
neither a parameter nor a result on its own. It is a field type, so that an
aggregate holding it travels the way the C ABI passes `long double`: an
aggregate of `f128` fields alone goes in SIMD registers on arm64 (one `q`
register each, as a homogeneous aggregate) and in a register pair on rv64
(variadic: an aligned pair). It stands for a 16-byte C vector too: on amd64
(whose C `long double` is x87, not `f128`) `{ f128 }` goes in one `xmm`
register. sigcc's `long double` is `type @LD = { f128 }`, with libgcc's
binary128 routines (`__addtf3`, `__lttf2`, `__extenddftf2`, ...) for its
arithmetic, comparisons and conversions.

`align N { ... }` is a struct aligned to at least `N` bytes, a power of two
up to 4096, whatever its fields need; its size is its fields'. The C ABIs
look at that alignment when they pass one by value: an even register pair on
arm64, an aligned stack slot.

sigIL supports parameterized integer width types: `int<N, signed>` is a
first-class sigIL type for any positive width `N`, with no maximum. The
sigIL type replaces the current fixed-width enumeration as the canonical
form; the sugar set `i8` … `u128` and every further width — `i7`, `u256`,
`u65535`, `u65536` — are aliases.

Backend lowering strategy per width:
- `N <= 64` (the native band): lower to native integer instructions
  directly; insert mask/sign-extend as needed for sub-native widths.
- `N > 64` (the limb band): an array of `ceil(N/64)` native-width limbs
  in memory, passed by pointer at call sites; each operation is a call to
  a limb helper routine (Section 30.10). Native carry chains for small
  limb counts are an optional optimization, not a requirement.

The three bands have no upper limit. A width at or
below the native word compiles to the same instructions a fixed-width
compiler would emit; a width above it compiles to the same plan with more
limbs, with no width past `128` at which an integer stops being legal.
`u65536` is as valid a sigIL width as `u256`, carried as an exact
`int<N, signed>` and lowered by the rule of Section 30.10.

### 29.1.2 Pointer types

```
ptr(T)   // typed pointer, where T is any type (including void)
```

- `ptr(void)` is an opaque pointer: a raw address with no metadata.
- `ptr(T)` is always a thin pointer: one address.
- A fat pointer (a `str`, a slice, or any other view that carries a
  length) is not a separate pointer kind. It is the by-value aggregate
  `{ ptr(T), i64 }`: the address and the element count, copied, passed,
  and returned like any other two-field aggregate. Bounds are checked by
  the frontend comparing an index against that length before the access
  (R001); `chk bounds` on the address part guards only against null and
  wraparound.

### 29.1.3 Aggregate types

| Kind | Syntax | Notes |
|---|---|---|
| Array | `[T x N]` | Fixed-size array; `N` must be a compile-time constant |
| Struct | `{ T1, T2, ... }` | Anonymous structural type; fields accessed by index |
| Named type | `type @name = T` | Type alias (transparent) |

### 29.1.3a Vector and mask types

| Kind | Syntax | Notes |
|---|---|---|
| Vector | `vec<T, N>` | `N` lanes of scalar type `T`; `N` is any positive compile-time constant |
| Mask | `mask<N>` | `N` boolean lanes; the result of a vector comparison |

`vec<T, N>` is a machine-shaped value type, independent of any target's
register width. Section 29.15 defines its lanes, layout, and
instructions. It is distinct from Sigma's mathematical `vector[T, D]`
(Section 2.2.3), which the frontend lowers *to* `vec<T, N>` where that
is profitable. Sigma's machine vector `simd[T, N]` and `mask[N]`
(Section 2.2.3a) lower to `vec<T, N>` and `mask<N>` directly.

### 29.1.4 Function types

```
func <ret_type> @name(<param_type> %param, ...)
```

Function types are implicit; they are defined by the function declaration
itself. Function pointers are represented as `ptr(func)`.

## 29.2 Values and constants

### 29.2.1 Temporaries (`%name`)

SSA temporaries are defined exactly once and used any number of times:

```sigil
%x = add i64 %a, %b
%cond = ceq i64 %x, 0
```

### 29.2.2 Constants

All constants are typed:

| Example | Type |
|---|---|
| `42` | `i64` |
| `255` | `u8` |
| `3.14` | `f64` |
| `1` | `i1` |
| `65` | `char` |

A literal takes the type of the operand position it fills; there is no
separate literal type. Integer literals are decimal, hexadecimal (`0x`),
or binary (`0b`), with `_` separators allowed; sigIL has no octal form
(the Sigma frontend rewrites `0o` literals before emitting sigIL). `i1`
is unsigned: its values are 0 and 1.

### 29.2.3 Globals (`@name`)

Global symbols for functions, data, and named types:

```sigil
@main    // function
@hello   // data
@Point   // type
```

### 29.2.4 Block labels (`@block:`)

Basic block labels terminate with a colon:

```sigil
@entry:
@loop:
@exit:
```

## 29.3 Program structure

A sigIL program consists of top-level definitions:

```
// Type aliases
type @Name = <type>;

// Data definitions (static storage)
data @name = { <init>, ... };

// Function definitions
func <ret_type> @name(<param_type> %param, ...) {
    <blocks>
}
```

Prefix a definition with `pub` to make the symbol globally visible, for
linking with C or other modules:

```sigil
pub func i64 @main() { ... }
```

Prefix it with `weak` instead to make the symbol globally visible with weak
linkage: several objects may define it, and the linker keeps one
definition. The Sigma frontend emits every generic instance this way
(Section 28.10.5), since each module that uses an instance defines it.
Definitions of one weak symbol must be identical; the linker does not
check that, and the frontend guarantees it by deriving the name from
everything that determines the body.

```sigil
weak func i64 @c.box.get.i64(ptr(@S.c.box.i64) %b) { ... }
```

A symbol that is called or addressed but defined in no definition of the
program is external: sigIL needs no declaration for it, and the linker
resolves it against the other objects. This is how a module calls the
functions of the modules it imports.

### 29.3.1 Source positions

A frontend can say where each statement came from, so that sigil's reports
and `-g` line info point at the source, not at the sigIL. `file` declares a
source file at the top level, before its first use; `loc` marks the
statements that follow it in a function body:

```sigil
file 1 "src/main.sig"

pub func i64 @main() {
@entry:
    loc 1 12 5
    %t1 = copy i64 40
    loc 1 13 5
    %t2 = add i64 %t1, 2
    ret i64 %t2
}
```

- `file <id> "<path>"`: `id` is 1 to 4095. The path allows the escapes
  `\\` and `\"` only. Declaring the same id again with the same path does
  nothing; with another path it is an error.
- `loc <file> <line> <column>`: the line is 1 or more, the column 0 or
  more (0: not known). It is not an instruction and may appear anywhere in
  a body. It holds until the next `loc` or the end of the function, and
  does not carry into the next function.

A report made while a body is read (C086, S0xx, a C0xx found by the
parser) points at the current `loc`. A report made later, by an
optimization or an emitter (C0xx, E035), only knows the function and points
at its first `loc`. Either way a note keeps the sigIL position. With `-g`,
each `.loc` names the source file; code before a function's first `loc`
keeps the sigIL's own line. Every error in these directives is C086.

sigc writes one `loc` per source line, with the column of the first
expression it lowers on that line, and one `file` per source file of the
module.

The table behind these directives is the first part of sigil written in
Sigma (`sigma/sigil/srcpos/srcpos.sig`, freestanding, called from C). sigc
needs a sigil to build, so `build/sigil` is built twice: stage 0 links C
stand-ins that accept the directives and record nothing, and once
`build/sigc` exists, stage 1 links the Sigma module, compiled by sigc and
stage 0.

## 29.4 Instructions

### 29.4.1 Terminators (end every block)

| Instruction | Description |
|---|---|
| `ret <type> %val` | Return a value from the function |
| `ret void` | Return from a void function |
| `jmp @target` | Unconditional branch |
| `jnz %cond, @t, @f` | Branch if `%cond` (`i1`) is true to `@t`, else `@f` |
| `switch %idx, @d, @t0, @t1, ...` | Jump table: to `@tK` if `%idx` (`i64`, unsigned) equals `K`, else to `@d` |
| `halt` | Unreachable: a deliberate trap (`ud2`, `brk #0`, `ebreak`) |

`switch` is the multi-way branch behind dense `match` (Section 10.18). Its
index is an `i64` read as unsigned, so one comparison covers both ends of
the table: an index of at least the number of targets, including any
negative value, goes to the default `@d`. Targets may repeat, and may
repeat the default. Every edge of a `switch` is its own block as far as phi
nodes and register moves are concerned: sigil gives each listed target a
private jump-only block, so a phi in a target names that block's
predecessor like any other and nothing special happens on a `switch` edge.
The index is consumed: the back end clobbers a private copy of it while
computing the jump target. A table has at most 4095 targets besides the
default.

sigIL `halt` marks code that must never run. It is not Sigma's `halt`
statement (Section 10.6), which ends the program with exit status 1: the
frontend lowers that statement to a call of the runtime's exit path,
followed by a sigIL `halt` that is never reached.

### 29.4.2 Arithmetic

All operations produce a value of the same type as the operands:

```
%r = add <type> %a, %b
%r = sub <type> %a, %b
%r = mul <type> %a, %b
%r = div <type> %a, %b   // signed division
%r = udiv <type> %a, %b  // unsigned division
%r = rem <type> %a, %b   // signed remainder
%r = urem <type> %a, %b  // unsigned remainder
%r = sqrt <f32|f64> %a   // square root, correctly rounded
```

Two words may follow the operation name. They allow a faster form and
require nothing:

```
%r = add nsw i32 %a, %b       // also sub, mul
%r = mul contract f64 %a, %b  // also f32
```

- `nsw` ("no signed wrap") says the mathematical result fits `i32`; if it
  does not, the result is undefined. sigil uses it to compute array indexes
  in 64 bits. sigcc writes it for C's signed `int` arithmetic, except under
  `-fwrapv`. Sigma's own operators never do: they are checked or wrap.
- `contract` says the product need not be rounded before one add or
  subtract uses it, so the pair may become a fused multiply-add. sigcc
  writes it for a product and a sum in one C expression, as
  `#pragma STDC FP_CONTRACT` and `-ffp-contract=` allow.

`sqrt` is not available on arm32, which has no FPU here.

### 29.4.3 Bitwise

```
%r = and <type> %a, %b
%r = or  <type> %a, %b
%r = xor <type> %a, %b
%r = shl <type> %a, %b   // shift left
%r = shr <type> %a, %b   // logical shift right (zero-fill)
%r = sar <type> %a, %b   // arithmetic shift right (sign-extend)
%r = not <type> %a       // bitwise NOT
```

### 29.4.4 Comparisons (all produce `i1`)

```
ceq  <type> %a, %b   // equal
cne  <type> %a, %b   // not equal
cslt <type> %a, %b   // signed less than
csle <type> %a, %b   // signed less or equal
csgt <type> %a, %b   // signed greater than
csge <type> %a, %b   // signed greater or equal
cult <type> %a, %b   // unsigned less than
cule <type> %a, %b   // unsigned less or equal
cugt <type> %a, %b   // unsigned greater than
cuge <type> %a, %b   // unsigned greater or equal
```

### 29.4.5 Memory

```
%val = load <type>, ptr(<type>) %ptr
store <type> %val, ptr(<type>) %ptr

%ptr = alloca <type>, i64 %count   // allocate count * sizeof(type) bytes on stack
%ptr = alloca <type>               // allocate 1 element
```

Load and store semantics: the pointer element type must match the access
type. Loading `ptr(T)` yields one address; a view's length is a separate
field of its `{ ptr(T), i64 }` aggregate (Section 29.1.2).

### 29.4.6 Pointer operations

```
%ptr = addr @global                 // address of a global
%ptr2 = offset ptr(u8) %base, i64 %bytes  // byte offset (only on u8 pointers)
%fptr = field ptr({ i32, i64 }) %struct, i32 0  // struct field pointer
%eptr = elem ptr([i32 x 10]) %arr, i64 %idx     // array element pointer
%ptr2 = bitcast ptr(T) %ptr, ptr(U)            // cast pointer type
```

#### Alias groups

```
%tagged = prov ptr(T) %ptr, <group>    // group is an integer literal >= 1
```

`prov` yields `%ptr` unchanged and tags it with an alias group. The producer
vouches that memory reached through a pointer tagged with one group is never
reached through a pointer tagged with a different group. The optimizer then
treats two accesses through differently tagged pointers as disjoint, whatever
their offsets (including dynamic ones), so a store through one does not
invalidate a value known through the other and redundant-load elimination and
store-to-load forwarding can see across them. Adding an integer to a tagged
pointer keeps the tag; a pointer derived any other way (a load, a call, `bitcast`
through an integer) is untagged. Untagged pointers, and pointers of the same
group, are never assumed disjoint, so omitting `prov` is always safe and a wrong
tag is undefined behaviour. Calls and syscalls still clobber tagged memory.
Tags exist only for the memory passes and are erased before code generation.

The Sigma frontend emits tags for one source only: a call of a `noalias`
function. `noalias func make[] return[ptr[T]]` declares that every call returns
a fresh object that no other pointer reaches; each call site gets a group of its
own. The modifier applies to functions whose result is a bare `ptr` or `rawptr`, or
a `ptr!E` / `rawptr!E` result whose Ok pointer is tagged where it is unwrapped:
bound by a `match` arm, produced by `?`, or recovered with `catch`, in each case
when the scrutinee is a direct call of the `noalias` function, or an immutable
local bound directly to such a call (every unwrap of that local shares one
group, since they are the same object). `noalias` also applies to `op`
declarations (`noalias op create[...]`). It is ignored on any other return type. The compiler does not check the promise: marking a
function that can return an existing object is undefined behaviour. `own` alone
does not imply `noalias`, since an `own` result may be a static cell.

### 29.4.7 Conversions

```
%r = zext i8 %val to i32          // zero-extend
%r = sext i8 %val to i32          // sign-extend
%r = trunc i64 %val to i32        // truncate
%r = fptosi f64 %val to i32       // f64 → i32
%r = fptoui f64 %val to i32       // f64 → u32
%r = sitofp i32 %val to f64       // i32 → f64
%r = uitofp u32 %val to f64       // u32 → f64
%r = fext f32 %val to f64         // f32 → f64
%r = ftrunc f64 %val to f32       // f64 → f32
```

Every conversion applies at every integer width, the limb band included:
`zext`/`sext`/`trunc` resize limb arrays, and `fptosi`/`fptoui`/`sitofp`/
`uitofp` convert between floats and integers of any width (truncating
toward zero into the integer, rounding to nearest into the float).

### 29.4.8 Phi nodes

```
%r = phi @block1 %val1, @block2 %val2, ...
```

Phi nodes merge values from multiple predecessor blocks. There must be
exactly one entry per predecessor.

### 29.4.9 Calls

```
%result = call <ret_type> @function(<type> %arg1, ...)
call void @function(<type> %arg1, ...)   // no return value
```

Indirect calls: `call <ret_type> ptr(func) %fp(<type> %arg1, ...)`.

### 29.4.10 Safety checks (Sigma extensions)

```
chk null ptr(T) %ptr              // R002 if %ptr is null
chk bounds ptr(T) %ptr, i64 %len  // R001 if %ptr is null or wraps (see 29.1.2)
chk align ptr(T) %ptr, i64 %align // R008 if %ptr is not aligned
chk union ptr(@U) %u, i64 %tag    // R003 if the union's tag is not %tag
chk range T %v, T %lo, T %hi      // R013 if %v is outside [%lo, %hi]
```

`chk union` guards a checked union cast (Section 12.6); `chk range` guards
a checked narrowing conversion (Section 7.3).

The frontend inserts these checks; the backend lowers them to the
appropriate trap instructions (Chapter 30).

## 29.5 Data definitions

`data` blocks define static storage (`.rodata`, `.data`, `.bss`):

```sigil
data @message = { b "Hello", b 0 }
data @nums = { i32 1, i32 2, i32 3 }
data @mixed = { i64 0xff, f64 3.14, skip 32 }
data @zeroed = { skip 1024 }   // BSS (zero-initialized)
```

Initializers:

- `b "string"` — a byte string; the null terminator must be written
  explicitly, as in `b "Hello", b 0`;
- `i8`, `i16`, `i32`, `i64`, `f32`, `f64`, `char`;
- `skip <N>` — zero-filled bytes (BSS);
- `addr @global` — the address of a global symbol.

Data is exported (a global symbol) unless it is marked otherwise. These
modifiers may come before `data`, in any order:

- `static` keeps the symbol local to the object, like C's `static`.
- `thread` makes the data thread-local: each thread gets its own copy
  (`.tdata`, or `.tbss` for `skip`-only data).
- `common` makes `skip`-only data a common symbol, which the linker merges
  with the same name's commons and definition in other objects (C's
  tentative definitions under `-fcommon`). It goes with neither `static`
  nor `thread`.

`thread @name` on its own declares a thread-local that another object
defines. A module must declare each thread-local before it uses it.

```sigil
static data @counter = { i64 0 }
thread data @errno_slot = { i32 0 }
thread static data @scratch = { skip 64 }
thread @shared_tls          // defined in another object
```

Three lines say more about a symbol, data or function. They come before its
definition and its uses:

- `weak @name` makes it weak: another object's definition replaces this
  one, and if no object defines it, its address is 0.
- `section @name "section"` puts its definition in that section. Pointers
  in `.init_array` and `.fini_array` are called before and after `main`.
  With a priority, as in `.init_array.00200`, lower numbers go first, and
  the plain name is last.
- `align @name N` aligns its definition to `N` bytes, a power of two up to
  65536. Data is aligned to 8 without it.

```sigil
weak @maybe                 // perhaps defined in another object
section @boot "my_boot"
align @boot 64
static data @boot = { i64 1 }
```

`sigil --pic` writes position-independent code for executables, and
`sigil --pic=shared` writes it for shared libraries:

- **Data and functions not defined (so far) in the module:** their
  addresses come from the GOT, and calls use PLT relocations.
- **Such thread-locals:** initial-exec TLS (the thread-pointer offset is
  read from the GOT).
- **Thread-locals the module defines:** local-exec TLS.
- **Without `--pic`:** every thread-local uses local-exec TLS. This is
  valid in any executable, including static PIEs.
- **`--pic=shared`:** every thread-local uses general-dynamic TLS. A
  shared library may be loaded after the program starts, so only this
  model is valid there. Each access calls a local stub,
  `__sigil_tlsgd.<name>`, which passes the variable's GOT pair to
  `__tls_get_addr`.

`sigc --pie` builds a Sigma program as a static PIE, started by the C
library's `rcrt1.o`. With `--no-libc` it links no C library: sigil's
`_start` calls `__sigma_tls_init`, which takes the load bias from AT_PHDR
and the PT_PHDR header, applies the dynamic section's RELATIVE relocations
before anything reads a pointer from data, and maps the main thread's TLS
from the biased template; std's threads are then raw clones. `sigc --shared`
builds a shared library: no `main` is needed, and every `export func` is
in the library's dynamic symbol table.

## 29.6 Differences from QBE

| Feature | QBE | sigIL |
|---|---|---|
| Type suffixes | `w`, `l`, `s`, `d`, `b`, `h` | Explicit `i32`, `i64`, `f32`, `f64`, `i8`, `i16`, `u8`, `u16`, `i128`, `u128`, `char` |
| Pointer types | R slots (memory refs) | `ptr(T)` explicit; no metadata |
| Fat pointers | not supported | `{ ptr(T), i64 }` aggregates for views (addr + len) |
| Safety checks | none | `chk null`, `chk bounds`, `chk align`, `chk union`, `chk range` |
| Struct syntax | `type :name = { ... }` | `{ T1, T2 }` anonymous + `type @Name = T` |
| Function syntax | `function $name(args) { ... }` | `func <ret> @name(params) { ... }` |
| Data section | `data $name = { ... }` | `data @name = { ... }` |
| Unicode | no `char` type; `b "..."` are raw bytes | `char` type, UTF-8 strings |
| Terminators | implicit fall-through allowed | required; every block ends with a terminator |
| Variadic calls | supported | not in sigIL; sigc calls C variadics with integer and pointer arguments (Section 26.4) |
| Named types | type aliases | `type @Name = T` (transparent) |

## 29.7 The SSA verifier

sigIL is designed to be verified before code generation. The verifier
checks:

1. dominance: every temporary is defined before it is used, in the
   dominance tree;
2. type consistency: operands match the expected type of each instruction;
3. block termination: every block ends with exactly one terminator;
4. phi completeness: phi nodes have entries for all predecessor blocks;
5. memory safety: loads and stores use typed pointers, with no
   type-mismatched access.

Verifier errors map to Zork diagnostics (S070-S079, Section 29.13).

## 29.8 Example translations

Sigma source:

```sigma
func add[a: i64, b: i64] return[i64] {
    return a + b;
}
```

sigIL:

```sigil
pub func i64 @add(i64 %a, i64 %b) {
@entry:
    %r = add i64 %a, %b
    ret i64 %r
}
```

Sigma with a bounds check:

```sigma
func safe_at[arr: array[i64, 10], idx: i64] return[i64] {
    if[idx < 0 || idx >= 10] { halt; };
    return arr[idx];
}
```

sigIL:

```sigil
pub func i64 @safe_at(ptr([i64 x 10]) %arr, i64 %idx) {
@entry:
    %neg = cslt i64 %idx, 0
    %ge = csge i64 %idx, 10
    %bad = or i1 %neg, %ge
    jnz %bad, @fail, @ok
@fail:
    halt
@ok:
    %elem_ptr = elem ptr([i64 x 10]) %arr, i64 %idx
    %val = load i64, ptr(i64) %elem_ptr
    ret i64 %val
}
```

## 29.9 Closure lowering

Closures lower to sigIL using the existing environment-call capability.
The IR syntax permits an `env` parameter as the first parameter and an
`env` argument at call sites:

```
// Closure call: code pointer + environment pointer
%result = call i64 ptr(func) %code(env ptr(void) %env, i64 %arg1)

// the callee takes the environment as its first parameter
func i64 @clo.1(env ptr(void) %env, i64 %x) { ... }
```

The argument list is parenthesized exactly as for any other call; `env`
marks the environment argument and parameter.

The environment pointer is an implementation-level hidden parameter for
closure calls, while the source language remains explicit at the capture
declaration/type level. The env register is architecture-specific: x9 on
AArch64, t5 on RISC-V, and classified per SysV on x86-64.

Zero-capture closures that are explicitly converted to `func` lower to a
normal indirect call without the env parameter.

## 29.10 Portable low-level operations

sigIL is also usable directly as a portable systems IR. Beyond plain arithmetic and memory ops, sigIL provides named
low-level operations that express what a program needs, not how a given
machine does it:

```
%r = syscall write %fd, %buf, %len   // syscall by name; backend picks
                                     // numbers, registers, instruction
%old = atomic compare_exchange %p, %e, %d   // cmpxchg / ldxr-stxr / amo
barrier memory                       // architecture memory fence
trap                                 // deliberate fault
```

`syscall <name> <args>` is the portable form: the name (`read`, `write`,
`exit_group`, ...) is resolved to the target's number and register
convention. A numbered form, `syscall i64 <number>, <type> <arg>, ...`,
exists for calls with no portable name; it binds the program to one
target's numbering.

Each backend lowers these to its target's exact sequences: syscall numbers
and register conventions per OS and architecture, `cmpxchg` on x86-64,
load/store-exclusive loops on AArch64, AMO instructions on RISC-V, and the
appropriate fence or barrier instruction for memory ordering.

The boundary is narrow. sigIL stays close to machine
concepts — registers, memory, calling conventions, atomics, traps,
syscalls — and does not grow into an abstraction of every instruction on
every CPU. The test for adding an operation: is it something kernels,
drivers, or runtime authors need everywhere, expressed identically
everywhere? If it only makes sense on one machine, write `@asm`.

Boot, syscalls, interrupts, context switching, page-table operations and
atomic primitives are part of the portable sigIL layer, so code using them
lowers to every supported backend (x86-64, AArch64 and RISC-V) from one
source.

## 29.11 The escape ladder

Low-level code in Sigma has four levels of control, from safest to most
raw:

```text
normal Sigma code            safe, checked, portable
        │
mathematical/system abstractions   stdlib types with fixed semantics
        │
@sigil (portable sigIL)      low-level operations, still cross-platform
        │
@asm (raw assembly)          absolute control, one target, break glass
```

Raw assembly remains available for special CPU instructions,
undocumented hardware behavior, startup code, and hand-tuned
routines. Low-level code should be written in portable `@sigil` where
possible, with `@asm` reserved for what `@sigil` cannot express.

## 29.12 Backend integration

The sigIL IR is consumed by sigil's target backends (x86-64, AArch64,
RISC-V and ARMv4T). After the shared middle end, each backend selects
instructions, allocates registers and emits GNU assembler syntax, which
sigil's built-in assembler turns into an ELF object (Chapter 30).

The key abstraction: the backend never sees the Sigma AST, only sigIL.
This keeps the compiler modular; porting to a new architecture requires
only a new instruction selector, register description and emitter.

## 29.13 Error codes

| Code | Scenario |
|---|---|
| S070 | sigIL dominance violation (use before def) |
| S071 | sigIL type mismatch |
| S072 | sigIL block missing terminator |
| S073 | sigIL phi node incomplete (missing predecessor) |
| S074 | sigIL load/store type mismatch |
| S075 | sigIL chk on a non-pointer |
| S076 | sigIL temporary used but never defined |
| S077 | sigIL block label defined twice in one function |
| S078 | sigIL `ret` does not match the function's declared return type |
| S079 | sigIL top-level name (function, data, type, const) defined twice |

## 29.14 Arbitrary-width integers: layout and status

The parameterized `int<N, signed>` type of Section 29.1.1 has no width
ceiling, and every width is implemented on all three backends.

**Representation.** One width-carrying integer kind; `i7`, `u256`,
`u65535`, and `u65536` are ordinary spellings of it, the sugar names are
aliases, and type equality compares the canonical `(signed, width)` pair.

**Layout.**

| Width | Size | Alignment |
|---|---|---|
| `N <= 64` | `ceil(N/8)` bytes, packed | the largest power of two dividing the size (1, 2, 4, or 8) |
| `64 < N <= 128` | two 8-byte limbs | 16 |
| `N > 128` | `ceil(N/64)` 8-byte limbs | 8 |

An `i24` is three bytes aligned to 1 and an `i48` six bytes aligned to 2,
so arrays and stores of them are packed with no padding. Values of sizes
3, 5, 6, and 7 are loaded and stored in 4-, 2-, and 1-byte pieces. Widths
above 64 bits always occupy whole limbs, because the limb operations read
and write eight bytes at a time; `.data` emits them as `ceil(N/64)` limbs
in target-endian order.

**Native band.** Widths `N <= 64` use native instructions, with exact
masking or sign-extension enforcing precisely `N` bits.

**Limb band.** Every operation on `N > 64` — arithmetic, comparisons,
shifts, bitwise operators, division, conversions to and from narrower
integers and floats — is a call to a limb helper routine that sigil emits
once per compilation unit (Section 30.10). Calls pass and return limb
values by pointer.

**Computed widths.** Widths arrive from the frontend as exact compile-time
values (Chapter 21), so `int<signed, W>` for a computed `W` lowers like
any other width, and range proofs are discharged before code generation.

The SSA verifier's type-consistency checks (S070 family) compare the
canonical `(signed, width)` form throughout, so mixed-width misuse is
diagnosed identically at every width.

## 29.15 Vector types and operations

sigIL vectors are fixed-length SSA values of `N` lanes. The type system
says nothing about the target: `vec<f32, 7>` and `vec<i32, 64>` are as
legal as `vec<f32, 4>`. **The number of lanes is not the vectorization
width.** The backend decomposes a vector into the target's native
registers (two 256-bit operations for `vec<i32, 16>` on AVX2, one on
AVX-512, four 128-bit ones on NEON, one per lane on a target without
SIMD) and may pad a partial register with lanes that are never
observed. Explicit vector code emitted by the frontend and code produced
by sigil's own vectorizers use the same types and instructions.

### 29.15.1 Types

```
vec<T, N>    // T: i8 u8 i16 u16 i32 u32 i64 u64 f32 f64;  N >= 1
mask<N>      // N boolean lanes
```

- Lane types are the scalar integers of width 8, 16, 32, and 64, and the
  two floating point types. Other widths, `char`, and pointers are not
  lane types; the frontend converts them first.
- Two vector types are equal when their lane types and lane counts are
  equal; `mask<N>` and `mask<M>` are equal when `N = M`. Aliases are
  transparent as usual.
- The implementation limit is 4096 lanes (a resource limit like
  `SIGIL_MAX_INT_BITS`, not a language ceiling).

**Layout.** In memory, `vec<T, N>` is `N` values of `T` with no padding:
lane `i` is at byte offset `i * sizeof(T)`, the size is
`N * sizeof(T)`, and the alignment is that of `T`. A `ptr(vec<f32, 4>)`
may therefore point anywhere into an `[f32 x M]` (after a `bitcast` of
the element pointer), and vector loads and stores need only lane
alignment. sigil may over-align the vector slots it allocates itself.

**Masks** have no memory layout: they cannot be loaded, stored, or
placed in aggregates. This leaves the backend free to hold them as
vectors of all-ones lanes (SSE, NEON), as predicate registers (AVX-512,
SVE, RVV), or as anything else. A mask's lanes are produced by
comparisons and combined with mask operations; it is consumed by
`select`, `any`, and `all`.

**Values.** Vectors and masks are values, like integers: an SSA
temporary of vector type is never an address, and `phi`, function
parameters, and `ret` carry them by value.

### 29.15.2 Lane-wise operations

Every lane-wise operation applies the scalar operation of Section 29.4
to each lane independently, with the scalar's semantics for the lane
type:

```sigil
%c = add vec<i32, 8> %a, %b        // c[i] = a[i] + b[i]
%n = neg vec<f32, 4> %a
%m = cslt vec<i16, 16> %a, %b      // m : mask<16>
```

| Instructions | Lane types | Result |
|---|---|---|
| `add sub mul` | all | `vec<T, N>` |
| `div` | all (signed division for integers, IEEE for floats) | `vec<T, N>` |
| `udiv rem urem` | integer | `vec<T, N>` |
| `and or xor shl shr sar` | integer | `vec<T, N>` |
| `neg` | all | `vec<T, N>` |
| `not` | integer | `vec<T, N>` |
| `ceq cne cslt csle csgt csge` | all | `mask<N>` |
| `cult cule cugt cuge` | integer | `mask<N>` |

- Integer lanes wrap modulo `2^w` (`w` the lane width).
- A shift's count is the corresponding lane of the second operand,
  taken modulo `w`. (This is the one rule that differs from scalar
  shifts of narrow types; it costs at most one `and` on every target.)
- A zero divisor lane behaves as the scalar `div` does.
- Float comparisons are ordered: a lane with a NaN operand compares
  false, except under `cne`.

Both operands always have the operation's vector type. A scalar operand
is first broadcast with `splat`.

### 29.15.3 Construction and lane access

```sigil
%v = splat vec<f32, 4> %x              // every lane = %x : f32
%e = extract vec<f32, 4> %v, 2         // lane 2, an f32
%w = insert vec<f32, 4> %v, %x, 0      // %v with lane 0 replaced by %x
%s = shuffle vec<f32, 4> %a, %b, [0, 4, 1, 5]   // vec<f32, 4>
```

- Lane indices of `extract` and `insert` are integer constants below
  `N`; any other index is a compile-time error.
- `shuffle` concatenates its operands into a `2N`-lane sequence (`%a`'s
  lanes first) and picks one lane per index. Indices are constants below
  `2N`; the result has one lane per index (`vec<T, M>`, `M` the number
  of indices), so a shuffle can narrow, widen, or reorder a vector.
  Shuffles whose indices depend on runtime data are a separate
  instruction (reserved: `swizzle`).

### 29.15.4 Masks and selection

```sigil
%m  = cugt vec<u8, 16> %a, %b
%m2 = and mask<16> %m, %k
%r  = select vec<u8, 16> %m2, %a, %b   // r[i] = m2[i] ? a[i] : b[i]
%y  = any mask<16> %m2                 // i1: some lane set
%z  = all mask<16> %m2                 // i1: every lane set
```

`and`, `or`, `xor`, and `not` apply to masks lane-wise. `select` takes
a `mask<N>` and two operands of its vector type.

### 29.15.5 Memory

```sigil
%v = load vec<i32, 8>, ptr(vec<i32, 8>) %p
store vec<i32, 8> %v, ptr(vec<i32, 8>) %p
```

The pointer must be exactly `ptr(vec<T, N>)` (S074). The access reads or
writes the `N * sizeof(T)` bytes of the layout above and needs only lane
alignment. `volatile` is not accepted on vector accesses.

### 29.15.6 Calls

Vector parameters and return values are passed by value. Between sigIL
functions the convention is sigil's own; interoperating with C's
`__m128`/`float32x4_t` (registers per the platform ABI) is reserved for
a later revision.

### 29.15.7 Reserved

Planned and not yet part of sigIL: reductions (`reduce.add`, `min`,
`max`, ...), lane conversions and bitcasts between vector types,
`swizzle`, gathers and scatters, masked loads and stores, saturating and
widening arithmetic, `fma`, and length-agnostic (scalable) vectors.

### 29.15.8 Status

All four backends accept every instruction above. The reference
lowering works lane by lane through memory and fixes the semantics of
Sections 29.15.2–29.15.5 on every target; native lowering replaces it
per instruction without changing them.

| Target | Native today |
|---|---|
| x86-64 (System V, Apple) | 16-byte vectors and their masks in xmm registers (SSE2): `load`, `store`, copies, `phi`; `add` and `sub` on every lane type; `mul` on `i16`/`u16`, `f32`, `f64`; float `div`; `and`, `or`, `xor`, `not`; shifts of 16/32/64-bit lanes by a `splat` count (`sar` not on 64-bit lanes); every compare except on 64-bit integer lanes; mask `and`/`or`/`xor`/`not`, `select`, `any`, `all`; `splat`; `extract`; `insert`; `shuffle` of 32/64-bit lanes whose result halves each come from one operand |
| x86-64 with `--avx2` | as above, with vectors and masks whose size is a multiple of 32 bytes in ymm registers (VEX three-operand forms); `mul` on 32-bit integer lanes and compares on 64-bit integer lanes at every size (SSE4, present on any AVX2 machine); shifts by per-lane counts on 32/64-bit lanes (`sar` on 32-bit lanes) |
| AArch64 (Linux, Apple) | the x86-64 set in v registers (NEON), plus `mul` on 32-bit integer lanes, compares on 64-bit integer lanes, and shifts by per-lane counts at every lane width; a vector never stays in a register across a call (AAPCS64 preserves only the low 64 bits of v8-v15) |
| x86-64 (Windows), RISC-V 64, ARMv4T | reference lowering |

A vector or mask whose size is a multiple of 16 bytes runs natively
one 16-byte register at a time (two for `vec<f32, 8>`, four for
`vec<i32, 16>`); its compares and selects convert between the chunks'
masks and the mask's own layout. Other sizes, and `shuffle` of wide
vectors, use the reference lowering. A value that some instruction reads or writes lane by lane
stays in memory; the rest live in registers.

# Chapter 30: Architecture-Specific Backends

The backend is the final stage of the Sigma compiler pipeline. It consumes
validated, SSA-form sigIL and produces native assembly for the target
architecture. The supported targets are x86-64, AArch64, and RISC-V 64
(LP64D). This chapter
describes the shared backend pipeline and then walks through each backend:
register maps, instruction selection, addressing modes, stack frame
layouts, and syscall emission.

## 30.1 Backend pipeline

The backend is sigil, a separate program that reads sigIL text and writes
an object file. It derives from QBE and is written in C, with its first
parts in Sigma (source positions); replacing it with a backend written in
Sigma is planned (Section 32.7). Its passes, in order:

```
 sigIL text
     │  parse, verify (Section 29.7)
     ▼
 SSA construction from memory slots
     │
     ▼
 optimization: inlining, SROA, GVN, GCM, LICM, range analysis,
     │         e-graph rewriting, loop vectorization (at -O1 and -O2)
     ▼
 ABI lowering: calls, arguments and returns per the target's convention
     │
     ▼
 instruction selection (per target), with addressing modes
     │
     ▼
 spilling: which values live in registers at each point
     │
     ▼
 register assignment, with parallel moves at block edges
     │
     ▼
 emission: GNU assembler syntax, DWARF directives with -g
     │
     ▼
 built-in assembler ──> ELF object (.o)
```

Every backend implements the same interface: a target description
(registers, calling convention, stack alignment), instruction selection,
and an emitter. The assembler is part of sigil, so no external assembler
runs: `sigc` calls sigil with `--object`. `sigc -S` stops before sigil
and shows its input, and sigil run on that input without `--object`
prints the assembly text instead (`sigil -t arm64 prog.sigil`).

## 30.2 Supported targets

The table distinguishes complete hosted targets from backend ABI work. A
backend that can classify arguments or emit assembly for an ABI does not
alone constitute a supported platform; the frontend, runtime, standard
library and link path must also be usable and tested.

| Target | Triple | ABI | Status |
|---|---|---|---|
| x86-64 Linux | x86_64-linux-gnu | System V AMD64 | supported; primary hosted target |
| AArch64 Linux | aarch64-linux-gnu | AAPCS64 | supported hosted target |
| RISC-V 64 Linux | riscv64-linux-gnu | LP64D | in progress; covered by hosted CI suites |
| ARMv4T / Game Boy Advance | arm-none-eabi (freestanding ROM) | AAPCS32 / platform-specific entry | separate freestanding target; ROM build tested |
| macOS x86-64 | x86_64-apple-darwin | System V (Darwin) | backend ABI work; not a supported hosted target |
| macOS AArch64 | aarch64-apple-darwin | AAPCS64 (Apple) | backend ABI work; not a supported hosted target |
| Windows x86-64 | x86_64-windows-msvc | Microsoft x64 | planned |

sigil's built-in assembler produces the ELF object for every Linux and
freestanding target; macOS objects (Mach-O) and Windows are not produced
yet.

The release CI runs the hosted frontend, standard-library and C-interop suites
for Linux amd64, arm64 and rv64. The backend fixture gates additionally cover
arm32. GBA ROM linking is a separate build gate; emulator tests are optional
and require mGBA tooling.

Selection: use `-t arm64` or `--target aarch64-linux-gnu`, or set the
target in `SIGMA.toml`:

```toml
[sigma]
target = "aarch64-linux-gnu"
```

## 30.3 Stage 1: lowering

### 30.3.1 `alloca` lowering

Stack allocations are folded into the function's frame layout:

```sigil
%ptr = alloca i64, i64 5   // allocate 5 * 8 = 40 bytes
```

Lowering: add 40 bytes to the frame size; the address is `rbp - offset`
(or `x29 - offset` on AArch64); and the `alloca` instruction is replaced
with a pseudo-op that yields the frame-relative address. Dynamic `alloca`
is not supported (it requires stack adjustment at runtime) and is
rejected during lowering (C084).

### 30.3.2 `chk` lowering

Safety checks lower to conditional branches to a panic routine:

```sigil
chk null ptr(i64) %p
```

x86-64:

```asm
test rax, rax
jz __panic_null
```

AArch64:

```asm
cbz x0, __panic_null
```

The runtime provides `__panic_null`, `__panic_bounds`, and `__panic_align`,
linked into every binary (Chapter 31).

## 30.4 Stage 2: register allocation

### 30.4.1 Physical register sets

| Architecture | General-purpose registers | Caller-saved | Callee-saved |
|---|---|---|---|
| x86-64 | 16 (rax, rbx, rcx, rdx, rsi, rdi, rbp, rsp, r8-r15) | rax, rcx, rdx, rsi, rdi, r8-r11 | rbx, rbp, r12-r15 |
| AArch64 | 31 (x0-x30) | x0-x15 | x19-x28 |
| RISC-V 64 | 32 (x0-x31) | x0-x15, x17 | x18-x27 |

Allocatable registers exclude the stack pointer (rsp, x31, x2), the frame
pointer (rbp, x29, x8), and the zero register (x0 on RISC-V).

### 30.4.2 Algorithm

Allocation runs in two passes over SSA form, as in QBE:

1. **Spilling** decides, block by block, which values stay in registers.
   When more values are live than registers exist, it keeps the ones used
   soonest and most often (uses inside loops weigh more) and spills the
   others, inserting a store after the definition and a reload before the
   next use (a Belady-style rule).
2. **Assignment** gives each value a physical register, following hints so
   that a value lands where its use wants it (an argument register, a
   return register, the destination of a copy). Where blocks meet, it
   inserts parallel moves so each successor finds its values where it
   expects them; phi nodes are resolved the same way.

Both passes are linear in the size of the function apart from the
liveness computation they share.

### 30.4.3 Spill slot layout

Spill slots are allocated in the function's stack frame, at negative
offsets from the frame pointer. Each spilled temporary gets an 8-byte slot
(16 bytes for fat pointers, `i128`, and `f64` pairs). Spills are allocated
contiguously after the callee-saved registers.

Spill and reload insertion: when a register is spilled, the backend
allocates a stack slot, emits a store at the definition, and emits a load
at each use. If a value is reloaded immediately after a spill within the
same basic block, the backend may keep it in a register when one is
available.

### 30.4.4 Phi node lowering

Phi nodes are not directly executable; they lower to parallel copies at
the end of predecessor blocks:

```sigil
%r = phi @block1 %v1, @block2 %v2
```

In `@block1`, after the branch, emit `mov %r, %v1`; in `@block2`, emit
`mov %r, %v2`. When multiple phi nodes exist, the moves must be resolved
without overwriting sources that are also destinations; the backend uses a
temporary register or a stack slot to break cycles.

### 30.4.5 Constant materialization

Constants are emitted as immediate operands when possible, otherwise loaded
from the constant pool:

| Architecture | Immediate range | Fallback |
|---|---|---|
| x86-64 | 32-bit signed (extended to 64) | `mov rax, imm64` (10 bytes) |
| AArch64 | 16-bit (with movk sequences) | `movz` + `movk` (up to 4 instructions) |
| RISC-V | 12-bit signed | `lui` + `addi` for 32-bit; multiple instructions for 64-bit |

The emitter chooses the shortest sequence for the constant.

## 30.5 Stage 3: prologue and epilogue

### 30.5.1 Frame layout (x86-64)

```
                 ┌────────────────────┐  ← rsp (on entry)
                 │  return address    │
                 ├────────────────────┤
                 │  saved rbp         │  ← rbp (after prologue)
                 ├────────────────────┤
                 │  callee-saved regs │  (rbx, r12..r15)
                 ├────────────────────┤
                 │  spill slots       │
                 ├────────────────────┤
                 │  locals / alloca   │
                 ├────────────────────┤
                 │  phi staging       │
                 └────────────────────┘  ← rsp (after sub)
```

Prologue:

```asm
push rbp
mov rbp, rsp
sub rsp, <frame_size>
push rbx            // save callee-saved
push r12
...
```

Epilogue:

```asm
pop r12
pop rbx
mov rsp, rbp
pop rbp
ret
```

### 30.5.2 Frame layout (AArch64)

```
                 ┌────────────────────┐  ← sp (on entry)
                 │  return address    │  (x30)
                 ├────────────────────┤
                 │  saved fp (x29)    │  ← fp
                 ├────────────────────┤
                 │  callee-saved regs │  (x19..x28)
                 ├────────────────────┤
                 │  spill slots       │
                 ├────────────────────┤
                 │  locals / alloca   │
                 └────────────────────┘  ← sp (after sub)
```

Prologue:

```asm
stp x29, x30, [sp, #-16]!
mov x29, sp
sub sp, sp, <frame_size>
stp x19, x20, [sp, #...]   // save callee-saved
```

Epilogue:

```asm
ldp x19, x20, [sp, #...]
mov sp, x29
ldp x29, x30, [sp], #16
ret
```

### 30.5.3 Frame layout (RISC-V)

```
                 ┌────────────────────┐  ← sp (on entry)
                 │  return address (RA)│
                 ├────────────────────┤
                 │  saved FP (s0)      │  ← FP (after prologue)
                 ├────────────────────┤
                 │  callee-saved regs  │  (s1..s11)
                 ├────────────────────┤
                 │  spill slots        │
                 ├────────────────────┤
                 │  locals / alloca    │
                 └────────────────────┘  ← sp (after sub)
```

Prologue:

```asm
addi sp, sp, -<frame_size>
sd ra, 0(sp)
sd s0, 8(sp)     // save old FP
addi s0, sp, <frame_size>
// save other callee-saved
```

Epilogue:

```asm
ld ra, 0(sp)
ld s0, 8(sp)
addi sp, sp, <frame_size>
ret
```

### 30.5.4 `_start` and runtime initialization

The backend also emits the program entry point (`_start` on Linux):

```asm
_start:
    mov rdi, [rsp]          // argc
    lea rsi, [rsp+8]        // argv
    call main
    mov rdi, rax            // exit code = main's return value
    mov rax, 60             // exit syscall
    syscall
```

There is no libc: `_start` calls `main` directly and then invokes `exit`,
with `main`'s result when `main` returns `i64` and with `0` when it
returns nothing (Section 18.4); the example shows the `i64` form.
The full runtime entry protocol is Chapter 31.

## 30.6 Stage 4: assembly emission

| Target | Assembler | Syntax | Directives |
|---|---|---|---|
| x86-64 | built-in | GNU (AT&T) | `.text`, `.globl main` |
| AArch64 | built-in | GNU | `.text`, `.globl main` |
| RISC-V | built-in | GNU | `.text`, `.globl main` |
| ARMv4T | built-in | GNU | `.text`, `.globl main` |

Every target is emitted in GNU assembler syntax (AT&T operand order on
x86-64), and the built-in assembler turns it into the object without a
text file in between. The instruction tables of Sections 30.7 to 30.9 show
x86-64 in Intel syntax, which is easier to read; the instructions are the
same.

DWARF debug information: when `-g` is passed, the backend emits
`.debug_info` (the compilation unit, functions and global data),
`.debug_line` (source location mapping), `.debug_abbrev`, and unwind
information. GDB and LLDB can set breakpoints on Sigma functions and lines
and show backtraces; local variables and types are not described yet
(Section 27.2).

## 30.7 The x86-64 backend

### 30.7.1 Register map

| Register | Role | Type |
|---|---|---|
| rax | return value, syscall number | caller-saved |
| rbx | general purpose | callee-saved |
| rcx | 4th arg (syscall), general | caller-saved |
| rdx | 3rd arg, syscall arg3, general | caller-saved |
| rsi | 2nd arg, syscall arg2 | caller-saved |
| rdi | 1st arg, syscall arg1 | caller-saved |
| rbp | frame pointer | callee-saved |
| rsp | stack pointer | dedicated |
| r8-r11 | 5th-6th args, syscall args4-5 | caller-saved |
| r12-r15 | general purpose | callee-saved |
| xmm0-xmm7 | FP args, FP return | caller-saved |
| xmm8-xmm15 | FP temps | caller-saved |

Allocatable registers: all GPRs except `rsp`, `rbp`, and
`rax` (reserved for returns). `rbx` and `r12-r15` are callee-saved, so the
allocator must save and restore them if used.

### 30.7.2 Instruction selection

| sigIL | x86-64 (Intel syntax) |
|---|---|
| `add i64 %a, %b` | `add rax, rbx` (operands in regs) |
| `sub i64 %a, %b` | `sub rax, rbx` |
| `mul i64 %a, %b` | `imul rax, rbx` |
| `div i64 %a, %b` | `mov rax, %a; cqo; idiv %b` (needs rax/rdx) |
| `rem i64 %a, %b` | `mov rax, %a; cqo; idiv %b; mov rax, rdx` |
| `and i64 %a, %b` | `and rax, rbx` |
| `or i64 %a, %b` | `or rax, rbx` |
| `xor i64 %a, %b` | `xor rax, rbx` |
| `shl i64 %a, %b` | `shl rax, cl` (count must be in cl) |
| `shr i64 %a, %b` | `shr rax, cl` |
| `sar i64 %a, %b` | `sar rax, cl` |
| `load i64, ptr(i64) %p` | `mov rax, [rbx]` |
| `store i64 %v, ptr(i64) %p` | `mov [rbx], rax` |
| `load f64, ptr(f64) %p` | `movsd xmm0, [rbx]` |
| `store f64 %v, ptr(f64) %p` | `movsd [rbx], xmm0` |
| `ceq i64 %a, %b` | `cmp rax, rbx; sete al; movzx rax, al` |
| `cslt i64 %a, %b` | `cmp rax, rbx; setl al; movzx rax, al` |
| `call @func` | `call func` |
| `call ptr(func) %fp` | `call rax` |
| `jmp @target` | `jmp target` |
| `jnz %cond, @t, @f` | `test al, al; jnz t; jmp f` |
| `switch %i, @d, @t0, ...` | `cmp i, N; jae d;` then a `lea`/`movslq`/`add`/`jmp *` through a table of 32-bit offsets (a second register is saved around it with `push`/`pop`) |
| `offset ptr(u8) %base, i64 %bytes` | `lea rax, [rbx + rcx]` |
| `elem ptr([T x N]) %arr, i64 %idx` | `lea rax, [rbx + rcx*stride]` |

### 30.7.3 Addressing modes

x86-64 supports complex addressing:

```
[base + index * scale + disp]
```

where `scale` is 1, 2, 4, or 8. The backend uses this to collapse `elem`
and `offset` into a single instruction when possible.

### 30.7.4 Syscall emission

Syscalls use the `syscall` instruction. The syscall number goes in `rax`,
arguments in `rdi`, `rsi`, `rdx`, `r10`, `r8`, `r9`. Note that `rcx` and
`r11` are clobbered by the kernel. The backend emits:

```asm
mov rax, <syscall_number>
mov rdi, arg1
mov rsi, arg2
mov rdx, arg3
mov r10, arg4
mov r8,  arg5
mov r9,  arg6
syscall
```

## 30.8 The AArch64 backend

### 30.8.1 Register map

| Register | Role | Type |
|---|---|---|
| x0-x7 | arguments, return (x0) | caller-saved |
| x8 | indirect result, syscall number | caller-saved |
| x9-x15 | temporaries | caller-saved |
| x16-x17 | IP0, IP1 (caller-saved) | caller-saved |
| x18 | platform register (not used) | caller-saved |
| x19-x28 | callee-saved | callee-saved |
| x29 | frame pointer (FP) | callee-saved |
| x30 | link register (LR) | callee-saved (implicitly) |
| sp | stack pointer | dedicated |
| v0-v7 | FP args/return | caller-saved |
| v8-v15 | FP callee-saved | callee-saved |
| v16-v31 | FP temps | caller-saved |

Allocatable: `x0-x7` are reserved for arguments and returns; allocation
uses `x9-x15` and `x19-x28` (callee-saved, saved in the prologue). The
syscall number goes in `x8`.

### 30.8.2 Instruction selection

| sigIL | AArch64 (GNU as) |
|---|---|
| `add i64 %a, %b` | `add x0, x1, x2` |
| `sub i64 %a, %b` | `sub x0, x1, x2` |
| `mul i64 %a, %b` | `mul x0, x1, x2` |
| `div i64 %a, %b` | `sdiv x0, x1, x2` |
| `rem i64 %a, %b` | `sdiv x0, x1, x2; msub x0, x0, x2, x1` (remainder) |
| `and i64 %a, %b` | `and x0, x1, x2` |
| `or i64 %a, %b` | `orr x0, x1, x2` |
| `xor i64 %a, %b` | `eor x0, x1, x2` |
| `shl i64 %a, %b` | `lsl x0, x1, x2` (count in x2) |
| `shr i64 %a, %b` | `lsr x0, x1, x2` |
| `sar i64 %a, %b` | `asr x0, x1, x2` |
| `load i64, ptr(i64) %p` | `ldr x0, [x1]` |
| `store i64 %v, ptr(i64) %p` | `str x0, [x1]` |
| `load f64, ptr(f64) %p` | `ldr d0, [x1]` |
| `store f64 %v, ptr(f64) %p` | `str d0, [x1]` |
| `ceq i64 %a, %b` | `cmp x1, x2; cset x0, eq` |
| `cslt i64 %a, %b` | `cmp x1, x2; cset x0, lt` |
| `call @func` | `bl func` |
| `call ptr(func) %fp` | `blr x16` (use x16 as scratch) |
| `jmp @target` | `b target` |
| `jnz %cond, @t, @f` | `cbz w0, f; b t` |
| `switch %i, @d, @t0, ...` | `cmp x, #N; b.hs d; adr x16, tbl; ldrsw x17, [x16, x, lsl #2]; add x16, x16, x17; br x16` |
| `offset ptr(u8) %base, i64 %bytes` | `add x0, x1, x2` |
| `elem ptr([T x N]) %arr, i64 %idx` | `add x0, x1, x2, lsl #3` (if stride = 8) |

### 30.8.3 Addressing modes

AArch64 supports base plus offset, scaled by element size:

```
[base, #offset]
```

or with a scaled register:

```
[base, xN, lsl #scale]
```

The backend uses `lsl` for `elem` with power-of-two strides.

### 30.8.4 Syscall emission

Syscalls use `svc #0`. The number goes in `x8`, arguments in `x0-x5`:

```asm
mov x8, <syscall_number>
mov x0, arg1
mov x1, arg2
mov x2, arg3
mov x3, arg4
mov x4, arg5
mov x5, arg6
svc #0
```

## 30.9 The RISC-V 64 backend

### 30.9.1 Register map

| Register | Role | Type |
|---|---|---|
| x0 | zero | dedicated |
| x1 | return address (RA) | callee-saved (implicitly) |
| x2 | stack pointer (SP) | dedicated |
| x3 | GP (not used) | callee-saved |
| x4 | TP (not used) | callee-saved |
| x5-x7 | temporaries | caller-saved |
| x8 | frame pointer (FP) | callee-saved |
| x9 | callee-saved | callee-saved |
| x10-x11 | arguments, return | caller-saved |
| x12-x17 | arguments | caller-saved |
| x18-x27 | callee-saved | callee-saved |
| x28-x31 | temporaries | caller-saved |
| f0-f7 | FP args/return | caller-saved |
| f8-f15 | FP temps | caller-saved |
| f16-f17 | FP args | caller-saved |
| f18-f27 | FP callee-saved | callee-saved |
| f28-f31 | FP temps | caller-saved |

Allocatable: `x5-x7` and `x9-x17` (caller-saved) plus `x18-x27`
(callee-saved). The syscall number goes in `a7` (x17), so `x17` is reserved
for the syscall number.

### 30.9.2 Instruction selection

| sigIL | RISC-V (GNU as) |
|---|---|
| `add i64 %a, %b` | `add a0, a1, a2` |
| `sub i64 %a, %b` | `sub a0, a1, a2` |
| `mul i64 %a, %b` | `mul a0, a1, a2` |
| `div i64 %a, %b` | `div a0, a1, a2` |
| `rem i64 %a, %b` | `rem a0, a1, a2` |
| `and i64 %a, %b` | `and a0, a1, a2` |
| `or i64 %a, %b` | `or a0, a1, a2` |
| `xor i64 %a, %b` | `xor a0, a1, a2` |
| `shl i64 %a, %b` | `sll a0, a1, a2` |
| `shr i64 %a, %b` | `srl a0, a1, a2` |
| `sar i64 %a, %b` | `sra a0, a1, a2` |
| `load i64, ptr(i64) %p` | `ld a0, 0(a1)` |
| `store i64 %v, ptr(i64) %p` | `sd a0, 0(a1)` |
| `load f64, ptr(f64) %p` | `fld fa0, 0(a1)` |
| `store f64 %v, ptr(f64) %p` | `fsd fa0, 0(a1)` |
| `ceq i64 %a, %b` | `sub a0, a1, a2; seqz a0, a0` |
| `cslt i64 %a, %b` | `slt a0, a1, a2` |
| `call @func` | `call func` |
| `call ptr(func) %fp` | `jalr ra, a0` (or the `call a0` pseudo) |
| `jmp @target` | `j target` |
| `jnz %cond, @t, @f` | `bnez a0, t; j f` |
| `switch %i, @d, @t0, ...` | `li t6, N; bltu i, t6, 1f; j d; 1: lla t6, tbl; slli i, i, 2; add i, i, t6; lw i, 0(i); add i, i, t6; jr i` |
| `offset ptr(u8) %base, i64 %bytes` | `add a0, a1, a2` |
| `elem ptr([T x N]) %arr, i64 %idx` | `slli a0, a2, 3; add a0, a1, a0` (if stride = 8) |

### 30.9.3 Addressing modes

RISC-V supports base plus offset only, with no scaled index. The backend
emits separate `add` and `slli` instructions for complex addressing.

### 30.9.4 Syscall emission

Syscalls use `ecall`. The number goes in `a7`, arguments in `a0-a5`:

```asm
li a7, <syscall_number>
mv a0, arg1
mv a1, arg2
mv a2, arg3
mv a3, arg4
mv a4, arg5
mv a5, arg6
ecall
```

## 30.10 Non-native integer width lowering

For integer widths wider than the target's native register (64 bits on
x86-64/AArch64/RISC-V), the backend emits multi-limb sequences:

| Width range | Strategy |
|---|---|
| `N <= 64` | Native integer instructions; mask/extend for sub-native widths |
| `N > 64` | Array of `ceil(N/64)` native-width limbs in memory; each operation a call to a limb helper; pass-by-pointer at call sites |

The compiler handles limb layout transparently. The source language
remains unaware; the programmer writes `u[1000]` and the backend emits
the correct multi-limb operations.

The limb helpers are sigIL routines that sigil compiles once into any unit
that uses the limb band: addition and subtraction propagate a carry or
borrow limb by limb, multiplication is schoolbook, division is
shift-and-subtract, comparisons process limbs from most-significant to
least-significant, shifts move whole limbs and carry the remaining bits
across, and conversions resize limb arrays or move between limbs and
floats. Native carry chains (`adc`/`sbb`, `adds`/`adcs`) for two-limb
values are a permitted optimization, not a requirement.

Constants of arbitrary width are embedded in `.data` as limb arrays.
Constant data emission stores limbs in target-endian order.

There is no ceiling on `N` in the IR: this is one graded rule for every
width. Widths at or below the native word compile to the same instructions
a fixed-width compiler would emit; beyond that the same rule emits
`ceil(N/64)` limbs, so `u65536` needs a 1024-limb array on a 64-bit target
precisely as `u[129]` needs three. The efficient narrow path is identical
to a fixed-width language, and the wide path is unbounded by
construction — never truncated to some maximum primitive.

**Implementation status.** Both bands are complete on all three backends:
every operation at every width, verified by the shared fixture suite under
QEMU (Section 30.14). The layout rules are in Section 29.14.

## 30.11 Syscall and `@sigil` lowering

`@sigil` blocks (Chapter 25) are lowered directly to syscall instructions.
The body names the operation; the backend supplies the number and the
register convention (Section 29.10):

```sigil
%fd = arg fd
%buf = arg buf
%len = arg len
%result = syscall write %fd, %buf, %len
```

x86-64 emission:

```asm
mov rax, 1          ; SYS_write
mov rdi, [rbp-8]    ; fd
mov rsi, [rbp-16]   ; buf
mov rdx, [rbp-24]   ; len
syscall
```

AArch64 emission:

```asm
mov x8, #64         ; SYS_write (AArch64 syscall number)
ldr x0, [x29, #-8]  ; fd
ldr x1, [x29, #-16] ; buf
ldr x2, [x29, #-24] ; len
svc #0
```

RISC-V emission:

```asm
li a7, 64           ; SYS_write (RISC-V syscall number)
ld a0, -8(s0)       ; fd
ld a1, -16(s0)      ; buf
ld a2, -24(s0)      ; len
ecall
```

## 30.12 Cross-compilation

Every `sigc` is a cross-compiler: `-t` picks the target, and the built-in
assembler and `sigld` need nothing from the host toolchain.

```bash
sigc main.sig -t arm64 -o main_arm64   # AArch64 Linux, from any host
qemu-aarch64 ./main_arm64              # run it under QEMU user mode
```

`-t` takes `amd64`, `arm64` or `rv64`; the full triple (`--target
aarch64-linux-gnu`) and the `target` of `SIGMA.toml` work too. The arm32
target is reached through a build program's freestanding targets
(Section 24.7).

## 30.13 Optimizations

The middle end (Section 30.1) does the work that matters: inlining,
redundancy elimination, code motion, range analysis and vectorization run
on sigIL before any target is involved. After instruction selection, each
target folds what its instructions can express in one: addressing modes
with a scaled index and an offset, shifted operands on AArch64
(`add x0, x1, x2, lsl #3`), fused compare-and-branch, `lui` / `addi` pairs
for RISC-V constants, and zeroing with `xor` on x86-64.

## 30.14 Testing and validation

Each backend is tested through the `sigc test` suites, which compile and
run thousands of Sigma programs on every target. sigil's own gates
(`tools/tasks/sigil.sigs`, the `sigil` suite) run its sigIL fixtures on
amd64, arm64, rv64 and arm32 and compare the results across targets.

CI pipeline:

- x86-64: native Linux.
- AArch64: QEMU user mode.
- RISC-V: QEMU user mode.

## 30.15 Error codes

| Code | Scenario |
|---|---|
| C080 | Unsupported sigIL op for the target architecture |
| C081 | Register allocation failed (too many live temporaries) |
| C082 | Frame size exceeds the architecture limit (e.g. > 2GB on x86-64) |
| C083 | Unaligned load/store (when the architecture requires alignment, e.g. AArch64) |
| C084 | Dynamic `alloca` not supported |
| C085 | Unknown syscall number |
| C086 | Malformed sigIL: the backend cannot read its input |
| E035 | Internal error: a check inside sigil failed (a bug in sigil). The report names the function, keeps a copy of the input and gives the command that reproduces it |

The backend reports through Zork (Chapter 23) like the rest of the
toolchain: run by `sigc`, each report reaches `sigc`'s Zork as a structured
record (code, location, `where`, `why`, `fix`, ...) and is printed with the
others, grouped, counted and summarized; run on its own, `sigil` prints
Zork's format itself.

# Chapter 31: The Runtime Library

The Sigma runtime provides the minimal infrastructure needed to execute
any Sigma program. It is distinct from the Standard Library (Chapter 25): the runtime
handles entry, panics, allocation primitives, and syscall stubs, while the
stdlib builds higher-level abstractions on top.

The runtime is written in portable sigIL (Chapter 29): `runtime/sigma_rt.sigil`,
plus `runtime/thread_raw.sigil` or `runtime/thread_libc.sigil` for thread
start. It names system calls instead of numbering them (Section 29.10), so
one source serves x86-64, AArch64 and RISC-V, and it is compiled by sigil
next to each program. It has no dependency on libc; it uses only the
kernel's system call interface. The Game Boy Advance target has its own
startup and runtime (`runtime/gba/`).

## 31.1 Runtime components

| Component | Purpose |
|---|---|
| `_start` | Program entry point, emitted by sigil: records `argc` / `argv`, sets up thread-local storage, calls `main`, then exits |
| Panic handlers | `__panic_*` and `__sigma_panic*`: report a failed safety check through Zork and exit with its code |
| Output helpers | `__sigma_out_*`: the per-type printers behind `io::print` (integers, floats, bool, char, strings, pointers) |
| Arguments | `__sigma_args_set`, `__sigma_argc`, `__sigma_argv`: the process arguments for `std::process::args` |
| Allocation helpers | `__sigma_alloc` / `__sigma_free`: zeroed, 16-aligned blocks for closure environments and thread stacks |
| Error traces | `__sigma_trace_*`, `__sigma_ctx_*`: the return traces and context of `T!E` values (Section 23.5.1) |
| Thread-local storage | `__sigma_tls_*`: each thread's TLS block |
| Small primitives | `__sigma_memcpy`, `__sigma_memzero`, string comparison, integer power with overflow checks |

### 31.1.1 Closure environment management

The runtime provides support for closure environments:

- **Environment allocation**: when a closure with captures is created, the
  runtime allocates an environment block sized to hold the captured values
  (`__sigma_alloc`). A closure literal passed straight to a `noescape`
  parameter cannot outlive the call, so its environment is a slot in the
  caller's frame instead and nothing is allocated.
- **Environment lifetime**: a closure with only copied/static captures has
  a straightforward lifetime. A closure that borrows stack state must not
  outlive the borrowing scope; the compiler enforces this statically.
- **Environment deallocation**: frame environments end with the frame. A
  heap environment that escapes (a returned or stored closure) is freed by
  its owner. A closure is owned when it is declared `own closure[...]` (a
  binding, parameter, field or return type, Section 5.10): an owned closure
  comes only from a closure literal, another owned closure (moved) or a
  function returning one (S020 otherwise), it moves rather than copies, and
  `drop[c]` gives its environment back to the runtime heap and moves `c`:
  calling it or dropping it again afterwards is S017. `drop` takes an owned
  binding, an own result, or the old value `swap` takes out of an own field:

  ```sigma
  func adder[k: i64] return[own closure[i64] return[i64]] {
      return closure[value[k]][x: i64] return[i64] { return x + k; };
  }
  expr f = adder[40];
  expr y = f[2];               // 42
  drop[f];                     // the environment is freed; f is moved
  drop[swap[b.on_press, adder[1]]];   // replace a stored closure, free the old one
  ```

  An owned closure that is never dropped leaks, as an owned block does
  (Section 5.10). A closure that is not owned is never freed by compiled
  code; code that knows its value is dead may return the environment with
  `__sigma_free` (std::platform::concurrency::interface::env_free), as the
  `std::io` concurrency wrappers do for every launched closure. Give a
  callback parameter `noescape` whenever the callee does not keep it.

## 31.2 Program entry: `_start`

sigil writes the entry point when it is given `-e main` (as `sigc` does for
a program): an ELF `_start` that reads `argc` and `argv` from the stack the
kernel set up and calls the program's entry function. That function, which
the frontend writes for each program, records the arguments
(`__sigma_args_set`), initializes the main thread's TLS block, runs the
module initializers in import order (Section 18.3), calls `main`, and
exits.

- The ABI guarantees that `argc` is at `[rsp]` (x86-64) or `[sp]`
  (AArch64, RISC-V) on entry, followed by the null-terminated `argv` array
  and the environment.
- If `main` returns `i64`, that value is the exit code; if `main` has no
  return type, the program exits with `0` (Section 18.4).
- With `--libc`, the C library's startup code runs first and calls `main`
  instead.

`--runtime none` leaves the runtime out entirely, and `--entry SYMBOL`
names another entry function, for freestanding programs and kernels
(Section 24.7).

## 31.3 Panic handlers

When a runtime safety check fails, the program jumps to a panic handler,
which prints a diagnostic message via Zork (Chapter 23) and exits:

| Panic handler | Triggered by | Zork code |
|---|---|---|
| `__panic_null` | `chk null` | R002 |
| `__panic_bounds` | `chk bounds` | R001 |
| `__panic_align` | `chk align` | R008 |
| `__panic_union` | an `as` cast on a union whose tag does not match (Section 12.6) | R003 |
| `__sigma_panic_overflow` | arithmetic overflow (checked) | R010 |
| `__panic_range` | an `as` cast of a value that does not fit the target type | R013 |
| `__sigma_panic_contract` | a contract that fails at run time (Chapter 17) | R011 |

Each handler writes a Zork report to stderr (file descriptor 2) and exits
with the code's number, so tests can tell which check fired:

```
[Zork][Runtime] error[R001]: Array index out of bounds (index 9, length 4)
  --> main.sig:3:14
```

The location comes from the call site of the check, which the frontend
passes to the handler. With `-g` and the C library, a backtrace follows
(Section 27.3).

Integer division is checked as Chapter 6 specifies: a zero divisor
reports R009 ("Division by zero") through `__sigma_panic_at` with code 9,
and the signed `MIN / -1` and `MIN % -1` report R010 like any other
overflow. No target's division instruction decides the outcome.

Panic handlers are not thread-safe; they print and exit. In
multi-threaded programs, a panic aborts the whole process.

## 31.4 System calls

The runtime makes its few system calls (`write`, `exit`, `mmap`, `futex`)
with sigIL's portable `syscall` operation, which every backend lowers to its
own instruction and register convention:

```sigil
%r = syscall write %fd, %buf, %len
```

Programs and the standard library reach the kernel through
`std::platform::syscall` (Section 25.5.1), not through the runtime.

## 31.5 Allocation helpers

`__sigma_alloc[n]` returns `n` zeroed bytes aligned to 16, and
`__sigma_free[p]` gives them back. They back closure environments and
thread stacks: memory the language itself allocates, without an allocator
in sight. They keep size-class free lists over `mmap`ed chunks; once a
second thread exists, a futex mutex guards them. Ordinary program memory
comes from `std::alloc` and its allocators (Section 25.5.3), not from here.

## 31.6 Linking and compilation

`sigc` passes the runtime's sigIL to sigil with the program, and links the
result into every executable; the object is cached like a module's. There
is no separate runtime library to install or link by hand. Which thread
start is linked depends on the program: `thread_raw.sigil` clones threads
itself, `thread_libc.sigil` uses the C library's threads when the program
links libc.

## 31.7 Interaction with the standard library

The stdlib (Chapter 25) and the runtime are separate: the stdlib makes its
own system calls (Section 25.5.1) and manages its own memory, and uses the
runtime only for what the language needs underneath it, the process
arguments (`std::process::args`), the closure and stack allocator (the
concurrency runtimes, Section 25.5.14), and thread-local storage.

## 31.8 Bootstrapping the runtime

Because the runtime is sigIL text, building it needs only sigil: no Sigma
compiler has to exist first. A runtime written in Sigma, distributed as a
library of its own, is planned (Appendix D.4.2).

## 31.9 Performance considerations

- Syscall wrappers add no work beyond loading the arguments and executing
  the system call instruction.
- Panic handlers are placed in cold code.
- Entry overhead: `_start` is minimal, only argument extraction and the
  `main` call.

The runtime does not initialize `stdin` / `stdout` / `stderr` buffers;
that is handled by the stdlib.

## 31.10 Error codes

| Code | Scenario |
|---|---|
| R001 | Bounds check failure |
| R002 | Null pointer dereference |
| R003 | Union tag mismatch (an `as` cast on a union) |
| R009 | Division by zero |
| R008 | Alignment check failure |
| R010 | Arithmetic overflow (checked) |

# Chapter 32: Bootstrapping and Self-Hosting

Bootstrapping is the process by which a language compiler is written in the
language it compiles. Sigma's chain starts from an assembly seed compiler
and ends with a Sigma compiler, written in Sigma, that rebuilds itself.
This chapter describes the seed, the stages between it and today's
toolchain, the backend that is still written in C, and how each stage is
checked.

## 32.1 The bootstrap goal

The target is a self-hosted Sigma toolchain that:

- is written in Sigma;
- compiles Sigma source to native machine code (x86-64, AArch64, RISC-V);
- supports the full Sigma language as defined in this specification;
- passes the entire test suite.

The frontend (`sigc`) and the linker (`sigld`) meet this goal today. The
backend (`sigil`) is derived from QBE and written in C, with its first
parts in Sigma; replacing it is the remaining phase (Appendix D.4.3).

## 32.2 Bootstrap phases

`make` runs the whole chain on a fresh checkout, from nothing but a C
compiler and NASM:

```
 Phase 0  bootstrap/legacy        the seed: x86-64 NASM and C
             │ builds
             ▼
          bootstrap/frozen        a minimal Sigma compiler, frozen in the
             │                    seed's dialect: build/sigc0
             │ builds
             ▼
 Phase 1  sigma/compiler          the Sigma compiler, in current Sigma:
             │                    build/sigc, which then rebuilds itself
             │
 Phase 2  sigma/sigcc, sigil      the C compiler (C to sigIL) and the backend;
             │                    sigil is built by the host C compiler,
             │                    then by sigcc, then again with its Sigma
             │                    parts compiled by build/sigc
             │
          sigma/sigld             the linker, in Sigma; from here on every
                                  link uses it
```

| Phase | What | Status |
|---|---|---|
| 0 | The seed compiler | Frozen; reproduces itself byte for byte |
| 1 | The frontend written in Sigma | Done: `build/sigc` |
| 2 | The sigIL backend (QBE-derived) | In use: `build/sigil`, built by Sigma's own C compiler |
| 3 | Self-hosting the frontend | Done: `build/sigc` rebuilds itself through `build.sig` |
| 4 | Native backends written in Sigma | Planned (Appendix D.4.3) |

## 32.3 Phase 0: the seed compiler

The seed `sigc` is the compiler every later phase depends on. Its source is
five Sigma modules, `bootstrap/seed/main.sig`, `lexer.sig`, `parser.sig`,
`semantic.sig`, and `codegen.sig`. Each is a single top-level `@asm` op
whose body is the module's original hand-written x86-64 NASM, carried
verbatim. Three small C modules complete it: the Zork error reporter
(`zork_error_handlers.c`), the `SIGMA.toml` reader (`toml.c`), and the
`sigc test` driver (`test_mode.c`). Together that is about 30,000 lines of
NASM and 3,800 lines of C.

**Building the seed.** `bootstrap/legacy/build.sh`, run from `bootstrap/`, compiles each module with the seed
itself in module-object mode, then assembles and links:

```bash
./build/sigc sigma/lexer.sig -o sigma/lexer.s --object   # emit the module
nasm -O1 -f elf64 -g -I sigma/ sigma/lexer.s -o build/objects/lexer.o
# ... the same for main, parser, semantic, codegen; gcc for the C modules
x86_64-linux-gnu-ld build/objects/main.o build/objects/lexer.o ... -o build/sigc
```

The emitted `.s` is written to the literal path `sigma/<module>.s` and
deleted after assembly: nasm records that path in the object's FILE symbol
and DWARF data, so the path is part of the binary.

**Starting from nothing.** On a fresh checkout there is no `bootstrap/legacy/build/sigc` to
run. `bootstrap/legacy/tools/sig_seed.py` reproduces `--object` emission for these
`@asm`-only modules, producing text identical to what `sigc` would emit, so
the first build needs no compiler. The second build then uses that `sigc`.

**The fixed point.** Rebuilding the seed with itself yields a byte-identical
`bootstrap/legacy/build/sigc`. `bootstrap/legacy/tools/bootstrap_check.sh` records reference hashes
(`init`), checks the live build against them (`status`), and checks a
candidate module object against the reference binary (`verify`).

**The seed is frozen.** It is changed only when a bootstrap fix
requires it. It implements an earlier dialect of Sigma, with bracketed
declaration names (`declare func[name(a[i64])]`), `op set[...]`, and
result-field returns, not the syntax this specification defines. The seed
is the starting point of the bootstrap, not a reference for the language.

**The minimum host snapshot.** The repository also pins a flat frontend at
`bootstrap/frozen/production/`. This is stage 0 of the current build:
the assembly seed compiles these seed-dialect modules into `build/sigc0`, and
that compiler builds the modular frontend in `sigma/compiler/`. The frozen
snapshot is therefore the minimum host compiler for stage 1, not an unused
historical copy. When stage 1 starts using a language feature the snapshot
does not understand, update the snapshot first and prove it still builds the
modular frontend. The November 5, 2026 bump adds `continue` and `guard`.
`tests/harness/examples.sig` (min-host) exercises their parsing, semantic checks,
compile-time evaluation, loop updates, and generated code; `make test`
runs this gate before the normal integration suites.

To compile a program with the seed:

```bash
./build/sigc program.sig -o program.s
nasm -f elf64 program.s -o program.o
x86_64-linux-gnu-ld program.o -o program
```

## 32.4 Phase 1: the Sigma frontend in Sigma

The compiler lives in `sigma/compiler/`, organized by feature (Section
28.9):

```
sigma/compiler/
├── core/              # records, runtime helpers, utilities
├── infrastructure/    # lexer, parser, types, semantic driver, sigIL emission
├── features/          # one directory per language feature
├── meta/              # meta-types and the typeof ladder
├── driver/            # CLI, project/build driver and test runner
└── MODULES            # exact compiler module order for the build
```

On a tree with no `build/sigc`, `tools/compiler-tools/sigc0.sh` builds it in
two stages. Stage 0 compiles `bootstrap/frozen/production/`, a snapshot of
the compiler written in the seed's dialect, with the seed into
`build/sigc0`. Stage 1 compiles `sigma/compiler/` with `build/sigc0` into
`build/sigc`.

Once `build/sigc` exists, the repository's `build.sig` rebuilds it
(`build/sigc --build sigc`): the compiler compiles itself, cached by
content like any other target.

```bash
./build/sigc -S program.sig -o program.sigil    # stop at sigIL
./build/sigc program.sig -o program             # sigIL, then sigil and the link
```

## 32.5 Phase 2: the sigIL backend

sigil (`sigma/sigil`) is QBE with a sigIL parser, the optimizer and targets
of Chapters 29 and 30, and a built-in assembler. It is built in stages:

1. The host C compiler builds it.
2. sigcc (`sigma/sigcc`, Sigma's C compiler, which emits sigIL) compiles
   the same C sources, with that first sigil as its backend; the result is
   `build/sigil`. The host C compiler only links it.
3. Parts of sigil are written in Sigma (`sigma/sigil/srcpos`). Before a
   `build/sigc` exists, C stand-ins are linked; once it exists, sigil is
   rebuilt with the Sigma parts compiled by `build/sigc`.

`sigc` drives sigil and sigld as child processes, so one command compiles
and links:

```bash
./build/sigc prog.sig -t amd64 -o prog
```

## 32.6 Phase 3: self-hosting the frontend

The frontend is self-hosting: `build/sigc` compiles `sigma/compiler/` into
the next `build/sigc`, and the seed is needed only to start the chain on a
fresh checkout. The frozen stage-0 snapshot stays in the tree so that start
remains reproducible.

## 32.7 Phase 4: native Sigma backends

Replacing sigil with backends written in Sigma is planned; the design is in
Appendix D.4.3. sigil's Sigma parts (Phase 2, step 3) are the first steps.

## 32.8 Build process and tooling

```bash
make                    # the whole chain: seed, sigcc, sigil, sigc, sigld
make install PREFIX=... # the toolchain, with libsig prebuilt
build/sigc run tools/tasks/bootstrap.sigs        # the seed's own test suite
(cd bootstrap/legacy && tools/bootstrap_check.sh status)   # the seed still matches its reference
```

Everything after the bootstrap, every test, lint and format step, is a
SigScript under `tools/tasks/`, run with `build/sigc run`.

## 32.9 Verification and trust

- The seed is the trusted base: roughly 30K lines of NASM and 3.8K lines of
  C, small enough to audit, and it reproduces itself byte for byte (Section
  32.3).
- Every later stage is checked by the test suites, which run the same
  programs through the compiler on every target.
- sigil is built both by the host C compiler and by sigcc; comparing the
  two builds' output checks sigcc against an independent compiler.

A double-compilation check of the frontend (compiling the compiler with
itself twice and comparing the binaries) is planned to run as a gate.

## 32.10 After the bootstrap

The frontend is self-hosted: new language features are written in Sigma
and compiled by the compiler they extend, and new platforms are reached by
cross-compiling from an existing one. The seed is used only as the
reproducible starting point of the chain.

### 32.10.1 Arbitrary-precision arithmetic in the compiler

The self-hosted compiler implements arbitrary-precision integer arithmetic
in Sigma (`sigma/compiler/core/bigint.sig` and `mpn.sig`). It runs inside
the compiler process. It operates exclusively during compile-time analysis for:

- Arbitrary-precision integer and rational arithmetic for CTE constant
  folding.
- Exact evaluation of compile-time integer expressions used as type widths.
- Discharge of numeric range proofs for refinement contracts.
- Validation of packed struct bit-offset sums.
- Compile-time overflow detection for CTVs.

This arithmetic is not a runtime library. Programs use it only through CTE,
`@comptime` blocks, and the `@` intrinsics.

# Appendix A: Error and Warning Codes

Diagnostics are namespaced by phase: `P` (parser), `S` (semantic),
`C` (codegen), `D` (driver / module splicer), `L` (lexer), `R` (runtime),
`K` (linker, `sigld`), `N` (lint, `sigc nit`), `E` (fatal internal), and
`W` (warning); `H` is reserved for the planned package manager. This appendix consolidates every code defined in the
chapters of this book, plus those carried over from the assembly
implementation.

## A.1 Lexer codes (L)

| Code | Description |
|---|---|
| L001 | Lexer buffer overflow; source file too large |
| L002 | Unterminated string literal |
| L003 | Unterminated block comment |
| L004 | Invalid character in source |
| L005 | Unknown escape sequence |
| L006 | Malformed `\xNN` hex escape |
| L007 | Malformed number: letters run into its digits (`2name`, `12abc`); identifiers cannot start with a digit and literal suffixes are reserved |
| L008 | Malformed float literal: a second decimal point (`1.2.3`) |
| L009 | Radix prefix with no digits (`0x`, `0b`, `0o`, `0x_`) |
| L010 | Digit the literal's radix does not have (`0b102`, `0o89`, `0x1g`) |
| L011 | Misplaced digit separator: `_` goes between two digits or right after a radix prefix (`42_`, `4__2`, `1._5`, `1.5_e2`, `1e_2`) |
| L012 | Exponent with no digits (`1e`, `1e+`, `1.5e-`) |
| L013 | Character literal that is not one character (`''`, `'ab'`), or byte literal that is not one byte (`b''`, `b'ab'`, `b'Ā'`) |
| L014 | Invalid UTF-8 in source (stray continuation byte, truncated or overlong sequence, surrogate, beyond U+10FFFF) |
| L015 | Incomplete escape: a backslash at the end of a line (Sigma has no line continuation) or of the file |
| L016 | Character that cannot be part of an identifier (not XID_Start / XID_Continue, Unicode UAX #31) |
| L017 | Invisible or space-like character (zero-width space, no-break space, byte order mark past the start), bidirectional control outside comments and strings, or a bare carriage return line ending |
| L018 | Malformed interpolated string: a `{` with no `}`, a single `}`, an empty `{}`, or a format spec, not yet supported (Section 4.6.1) |

## A.2 Parser codes (P)

| Code | Description |
|---|---|
| P001 | Syntax error (general parse failure) |
| P002 | Unexpected end of file |
| P003 | Unclosed delimiter (missing bracket/brace/paren) |
| P031 | Compile-time evaluation failure in a constant expression: undefined name, division by zero, overflow, or a dimension that is not a compile-time constant |
| P036 | Reserved keyword used as an identifier |
| P037 | A syntax extension's form does not match its pattern (a literal token is missing, or a procedural form's parse function does not find a token or leaves tokens unread), or its word is already a keyword (Section 22.17) |
| P038 | The compile-time keyword written without its `@`: `comptime func`, `comptime { }` or `comptime on[...]` instead of `@comptime ...` (Section 22.1) |
| P039 | A `@decl` sentence that sigdecl's grammar cannot read: not a declaration, definition or condition, or a word outside its word list (Section 23.22) |
| P040 | The unsafe keyword written without its `@`: `unsafe { }`, `unsafe func` or `unsafe op` instead of `@unsafe ...` (Section 5.15) |

## A.3 Semantic codes (S)

| Code | Description |
|---|---|
| S004 | Binary/bitwise expression type mismatch (operands not assignable) |
| S005 | Binding initializer not assignable to the declared type (including a literal out of the type's range) |
| S006 | Type mismatch in a constrained context: return type, deref of `void`, ambiguous `null` assignment, `void` as a union variant, or an implicit conversion that requires `as` |
| S007 | Call argument type mismatch |
| S008 | Call argument count mismatch |
| S009 | Cannot mutate an immutable binding |
| S010 | `break` or `continue` used outside a loop |
| S011 | Assignment type mismatch: the value is not assignable to the target place (variables, store fields, field initializers, store op bodies) |
| S012 | Scoped pointer escape: return (outside the single-source rule or the `from` clause, Section 5.9.1), or a `from` clause naming no such parameter |
| S013 | Scoped pointer escape: store into a global |
| S014 | Scoped pointer escape: store through a deref (outside a same-root region store) |
| S015 | Scoped pointer escape: argument to a parameter that is neither `noescape` nor `inout` |
| S016 | Empty match statement (no cases, no default) |
| S017 | Use of a binding after its owned value was moved or freed |
| S018 | Use of a pointer after its root was invalidated (moved, freed, `take`/`swap` through it, or lent `inout`) |
| S019 | Exclusivity violation: an `inout` argument shares its root with another argument, is rooted at a `noescape` parameter, or `take`/`swap`/free goes through a `noescape` parameter |
| S020 | Illegal duplication or move of an owned value: copying an `own`, moving out of memory without `take`/`swap`, borrowing through an `own` in static storage, an `own closure` from a closure that has other holders, or `drop` of a closure that is not owned |
| S021 | Thread entry is not `isolated`, or captures a non-sendable value |
| S022 | A `store[region]` op releases memory through a `self` that is neither `inout` nor `own` |
| S023 | Read of a binding or field that is neither definitely initialized nor zero-valid |
| S037 | Typed `expr` bind type mismatch (e.g. `func` signature) |
| S038 | Cannot call a non-function field (e.g. `p.x[args]` where `x` is not a func) |
| S039 | Integer width exceeds available compiler resources (the compiler stops cleanly; widths are never rounded down) |
| S040 | *(retired: accessing a union payload without `match` or `as` is S004, and a mismatched `as` is S044)* |
| S041 | Non-exhaustive `match` (missing variants) |
| S042 | Duplicate variant arm in `match` |
| S043 | Integer nullable offset overflow |
| S044 | `as` cast on a union where the target variant is not in the union |
| S045 | Impure expression in a place index (side effects in a subscript) |
| S046 | Ambiguous `null` literal (no context, no explicit type) |
| S047 | Ambiguous function return type (multiple returns or missing return) |
| S048 | Recursive generic instantiation (infinite expansion) |
| S049 | Generic function used as a value without instantiation |
| S050 | Type parameter bound violation (e.g. calling `+` on `T: word`) |
| S051 | `main` defined in a functional module |
| S052 | Non-constant value in a CTE context (e.g. a `const` init depends on a runtime variable) |
| S053 | CTE recursion or operation limit exceeded |
| S054 | Impure function called in a CTE context |
| S055 | *(retired: an out-of-range `as` during folding is P031)* |
| S056 | Self-reference in a field initializer |
| S057 | Missing `return` / `halt` in a non-void function |
| S058 | `match` discriminant is `any` or `sym` (must be concrete) |
| S059 | Mismatched C ABI signature in a foreign declaration |
| S060 | `@comptime` function depends on a runtime value |
| S061 | Infinite recursion in `@comptime` evaluation |
| S062 | `@ast` block is malformed, or a generator returns something that is not code |
| S063 | Implicit capture without explicit capture list |
| S064 | Illegal borrow escape (borrow-capturing closure escapes defining scope) |
| S065 | Capture of invalid binding (name not in enclosing lexical scope) |
| S066 | Forbidden func/closure conversion (non-zero-capture closure to func) |
| S067 | Closure used in FFI context without explicit adapter |
| S068 | Non-ABI-compatible width in a `foreign` function (non-standard integer width) |
| S069 | Zero-width integer type (width must be positive) |

### A.3.1 sigIL verifier codes (S070-S079)

| Code | Description |
|---|---|
| S070 | sigIL dominance violation (use before def) |
| S071 | sigIL type mismatch |
| S072 | sigIL block missing terminator |
| S073 | sigIL phi node incomplete (missing predecessor) |
| S074 | sigIL load/store type mismatch |
| S075 | sigIL `chk` on a non-pointer |
| S076 | sigIL temporary used but never defined |
| S077 | sigIL block label defined twice in one function |
| S078 | sigIL `ret` does not match the function's declared return type |
| S079 | sigIL top-level name (function, data, type, const) defined twice |

### A.3.2 Contract codes (S080-S085)

| Code | Description |
|---|---|
| S080 | Contract condition is not a pure expression (it may call only functions annotated `pure`) |
| S081 | Provable contract violation at call site or in comptime evaluation |
| S082 | `old[]` used outside a postcondition |
| S083 | Invariant violated by construction (provable) |
| S084 | Unverifiable invariant without runtime check under `-Z deny-unchecked` |
| S085 | Loop invariant fails on entry (comptime-executed loop) |

### A.3.2a Meta-type codes (S086)

| Code | Scenario |
|---|---|
| S086 | A meta-type used where a concrete type is required (it cannot be instantiated, Section 1.2) |

### A.3.2b Refinement codes (S087)

| Code | Description |
|---|---|
| S087 | A value provably violates the refinement of the slot it is bound to (Section 2.3.3) |

### A.3.2c Control-flow codes (S088)

| Code | Description |
|---|---|
| S088 | `guard` failure block does not terminate on every path |

### A.3.3 Error handling codes (S090-S092, S096-S097, S099-S100)

| Code | Description |
|---|---|
| S090 | Invalid `?` propagation (function does not return a compatible Result/Option error type) |
| S091 | `option::unwrap` on a possibly-null Option without proof or an inserted runtime check |
| S092 | Unhandled `Err` produced during comptime evaluation |
| S096 | `catch` applied to a non-`Result`/non-`Option` type |
| S097 | Uncaught error variant in selective `catch` cannot propagate into the enclosing function's return type |
| S099 | Inferred error set is empty (the function has no error paths; use `return[T]` instead of `return[T!_]`) |
| S100 | Inferred error set is not assignable to the explicitly declared error type in `T!E` |

### A.3.4 Slice and range codes (S093)

| Code | Description |
|---|---|
| S093 | Invalid slice range provable at compile time: end below start − 1 (`a..a-1` is the empty slice), or a constant range outside a fixed-size array |

### A.3.5 Type structure and dependency codes (S094, S101-S102)

| Code | Description |
|---|---|
| S094 | Recursive store without indirection (a size cannot be computed) |
| S101 | Type alias refers to itself, directly or through other aliases (a recursive type must be a store) |
| S102 | Constant depends on its own value, directly or through other constants |

### A.3.6 Cast codes (S095)

| Code | Description |
|---|---|
| S095 | `as[truncate]` applied to a conversion that is not a truncation (float-to-integer, integer-to-float, complex conversion) |

### A.3.7 Zork declaration codes (S103-S104)

| Code | Description |
|---|---|
| S103 | Malformed `@zork` declaration or raise: an unknown form, a missing argument, a code that is not capital letters then digits, or a severity its `@zork code[...]` does not declare (Section 23.21) |
| S104 | `@zork[...]` raises a code no `@zork code[...]` declares, or a code is declared twice with different titles (Section 23.21) |

### A.3.8 `onerror` codes (S105)

| Code | Description |
|---|---|
| S105 | `onerror` in a function that does not return `T!E`, or an `onerror` body that would leave the scope itself (`return`, `?`, or `break`/`continue` out of the body) (Section 23.7.3) |

### A.3.9 Generator codes (S106, S109, S110)

| Code | Description |
|---|---|
| S106 | A `@placeholder` function that no `on[checked]` or `on[done]` listener defined (Section 22.16) |
| S109 | A generator's code is the wrong category for where it is spliced: an expression where declarations go, or declarations where an expression goes (Section 22.15) |
| S110 | `@comptime on[...]` names an event that is not `store`, `func`, `done` or `checked` (Section 22.16) |
| S111 | `make_store` / `make_enum` written without their `@` (Section 22.5.1) |
| S112 | A `@decl` spec and the declaration it describes disagree (Section 23.22) |
| S113 | A `@decl` block describes a function the module never defines (Section 23.22) |
| S114 | A SigScript (`.sigs`) file has top-level statements and also declares `func main`: its statements are the entry point (docs/internals/sigscript-syntax.md §2.2) |
| S115 | A SigScript module imports, directly or through a user module, a std module whose capability the script's `caps[...]` does not grant (docs/internals/sigscript-syntax.md §2.5) |
| S116 | `@unsafe`, `foreign`, `@asm` or `@sigil` in a SigScript file without the `unsafe` / `ffi` capability (§2.5) |
| S117 | `caps[...]` names a capability that does not exist (§2.5) |
| S124 | `return` used outside a function: module-level code (an initializer's block or `match` arm) has nothing to return from (Section 10.4) |

### A.3.10 Resource profile codes (S118-S123)

| Code | Description |
|---|---|
| S118 | `@profile[...]` names something that is not a profile, `public[...]` names no parameter of the function or appears in a named profile, or a named profile includes itself (Section 17.9.3) |
| S119 | A profiled function calls a function that does not promise its profile, or calls through a function value (Section 17.9.3) |
| S120 | A `no_alloc` function makes a closure whose environment goes on the heap (Section 17.9.3) |
| S121 | A `no_panic` function holds a trap path: `panic`, a runtime-checked contract, checked arithmetic, a possibly-zero divisor, an unproven index, a slice, or `as` on a union (Section 17.9.3) |
| S122 | A `no_recursion` or `bounded_stack` function calls itself or closes a call cycle (Section 17.9.3) |
| S123 | A `constant_time` function branches, loops, matches, indexes, divides or does checked arithmetic on a secret (Section 17.9.3) |

### A.3.11 Effect and handler codes (S125-S129)

| Code | Description |
|---|---|
| S125 | A function does more than its `effect[...]` clause declares (Section 17.9.4) |
| S126 | An effect with operations is used where no handler can be: it reaches `main`, or the use is a function value, a closure that may outlive the handler, or an operation that is not called (Section 17.9.5) |
| S127 | A handler's arms do not fit its effect: an operation without an arm or with two, wrong parameters, a path without `resume`, a `return` out of the arm, or a captured value moved (Section 17.9.5) |
| S128 | `resume` outside a handler's arm, in a closure inside one, or in a `defer` (Section 17.9.5) |
| S129 | An effect whose handler may abort is used where an abort cannot pass: in a function that does not declare it, in a closure, or in a `defer` (Section 17.9.5) |

## A.4 Codegen codes (C)

| Code | Description |
|---|---|
| C016 | Internal: null statement in a function body |
| C017 | Undeclared namespace |
| C018 | Unresolved operation |
| C020 | Undefined variable / unsupported built-in constant |
| C021 | *(retired: a program without `main` is a valid no-op)* |
| C022 | *(retired: a module without functions is valid)* |
| C023 | Duplicate function / duplicate `main` |
| C024 | *(retired: duplicate names are D024)* |
| C025 | Member access: bad base |
| C026 | Member access: too many arguments |
| C027 | Member access: array indexing error |
| C028 | Member access: variable is not a store |
| C029 | Member access: unknown field name |
| C031 | *(retired: compile-time division by zero is P031)* |
| C032-C035 | *(retired: diagnostics of the seed compiler's built-in variadic `io` forms; `io` is ordinary library code, Section 15.7)* |
| C036 | Store field / store global var is not public |
| C040 | Module member is not public |
| C041 | Failed to open the output file for writing |
| C042 | Import not allowed between these module modes |
| C043 | Cycle in the execution graph (contradictory ordering) |
| C044 | Execution hook restates an edge already in the timeline |
| C045 | `functional` root module without exactly one `timeline` |
| C046 | *(retired: an initialization cycle between modules is D049)* |
| C047 | Top-level executable statement in a `classic` or `functional` module |
| C048 | More than one `timeline` in a program |
| C051 | Unknown type (type lookup failed) |
| C060 | Undefined foreign symbol (link-time error) |
| C061 | Attempting to re-export a private symbol |
| C062 | Duplicate export name (two re-exports, or a re-export and a declaration, with the same name) |
| C063 | Module member accessed with `.`; write `module::member` (fix-it) |
| C064 | `::` after something that is not a module; use `.` (fix-it) |
| C065 | A glob use whose source is a module, not an enum or error set |
| C066 | Code of an imported module has an effect that its `with` does not grant (Section 18.5.8) |
| C067 | An import without `with` in a module that declares `defaults[capabilities]`, or a `with` on an import of variants (Section 18.5.8) |
| C080 | Unsupported sigIL op for the target architecture |
| C081 | Register allocation failed (too many live temporaries) |
| C082 | Frame size exceeds the architecture limit |
| C083 | Unaligned load/store (on strict-alignment targets) |
| C084 | Dynamic `alloca` not supported |
| C085 | Unknown syscall number |
| C086 | Malformed sigIL: the backend cannot read its input |
| C087 | Error in C compiled by sigcc (`internc`, or the C a header module compiles) |

## A.5 Driver / module splicer codes (D)

| Code | Description |
|---|---|
| D001 | *(retired: module path depth is no longer limited)* |
| D024 | Duplicate namespace declaration |
| D039 | Module or embedded file not found (`use`, `@embedFile`; lists the search paths tried) |
| D040 | C header not found, or failed to preprocess/parse under `use header` |
| D041 | Failed to load or write the file |
| D042 | Source registry exhausted (too many spliced module files) |
| D043 | Invalid build file (`build.sig`): unknown property or action, bad value, missing source, or a `build`/`link` declaration outside a build file |
| D044 | Unknown or duplicate build target |
| D045 | Build graph cycle |
| D046 | Unsupported build or target configuration (`os`, `compiler`, `backend`, `linker`, `SIGMA.toml` target) |
| D047 | Invalid `SIGMA.toml` (syntax, or a setting of the wrong kind) |
| D048 | A build target failed to compile or link, or one of its steps failed |
| D049 | Initialization cycle: two modules on an import cycle both initialize at run time |
| D050 | A build step succeeded without writing one of its declared outputs |
| D051 | Unknown toolchain-context query, or a tool that cannot answer one |
| D052 | Per-file build setting conflict (two sources set one key differently), or an unknown or malformed per-file setting (Section 24.12) |
| D053 | A backend tool cannot do its job: an unknown option or target, an input or output it cannot open, or a program it runs (the assembler, the compiler proper) that cannot start or fails (Section 30.15) |
| D054 | The compiler itself crashed (killed by a signal) while compiling a module: an internal error. The module's map is kept and the message gives the command that reproduces it (Section 24.5) |
| D055 | Unknown setting in a `SIGMA.toml` table the toolchain owns, or in a table one letter from it (warning): it has no effect (Section 24.2) |

## A.6 Runtime codes (R)

| Code | Description |
|---|---|
| R001 | Bounds check failure |
| R002 | Null pointer dereference |
| R003 | Union tag mismatch (an `as` cast on a union) |
| R004 | Segmentation fault / memory access violation (reserved: a planned crash handler, Appendix D.2) |
| R005 | Use-after-free (reserved: planned debug malloc, Appendix D.2; for `@unsafe` and foreign code, Section 5.10) |
| R006 | Double free (reserved: planned debug malloc, Appendix D.2; for `@unsafe` and foreign code, Section 5.10) |
| R007 | Buffer overflow (reserved: planned debug malloc, Appendix D.2) |
| R008 | Alignment check failure |
| R009 | Division by zero: integer `/` or `%` with a zero divisor (the signed `MIN / -1` is R010) |
| R010 | Arithmetic overflow (checked) |
| R011 | Contract violated at runtime (pre/post/invariant check failed) |
| R012 | Explicit `panic[...]` reached |
| R013 | Cast range check failed (`as` on a value that does not fit the target type) |

## A.7 Warnings (W)

| Code | Description |
|---|---|
| W001 | Limit loop without a condition (unbounded) |
| W002 | Halt with a message argument is deprecated |
| W003 | Duplicate value in a match case arm |
| W004 | *(retired: `::` is the module separator, Section 18.5.1)* |
| W005 | *(retired: `qword[]` is gone; the compiler reads `deref[p]` or `deref[p, i64]`, and the old spelling is C020)* |
| W006 | Float literal truncated to `f32` (single precision) |
| W007 | *(retired: `bool` never converts to an integer implicitly; use `as`)* |
| W008 | `'t'` bound to `u8` is deprecated; use `b't'` for raw bytes |
| W009 | Backtick strings in `@asm` are deprecated |
| W010 | *(retired: untyped `var` fields were removed; see Chapter 14)* |
| W011 | *(retired: sign changes are never implicit)* |
| W012 | Array decay loses length |
| W013 | Self-reference in assignment (LHS and RHS share a variable) |
| W014 | Pointer comparison ignores metadata |
| W015 | Explicit typed dereference (`deref[ptr, T]`) |
| W016 | *(retired: a non-`bool` condition is error S004)* |
| W017 | *(retired: sign changes are never implicit)* |
| W018 | *(retired: `i64` to `f64` requires `as`)* |
| W019 | Complex to scalar discards the imaginary part |
| W020 | Float narrowing overflow to infinity |
| W021 | *(retired: untyped `var` slots were removed)* |
| W022 | *(retired: a program without `main` is a valid no-op)* |
| W023 | Shadowing an outer declaration |
| W025 | Argument side effects overlap with other arguments |
| W026 | Expression statement with no side effects (value discarded) |
| W027 | Unreachable code after `return` / `halt` |
| W028 | Unsafe FFI call without `#[unsafe_ffi]` |
| W029 | `debug::assert` disabled in release (reserved: planned `std::debug`, Appendix D.2) |
| W030 | Public symbol without `export` or doc comment |
| W031 | Runtime contract check inserted (informational, `-Z report-checks`) |
| W032 | Contract disabled by `@unsafe contract_off` |
| W033 | *(retired: `rawslice[T]` is `ptr[T]`, so no length is retained and the compiler does not warn)* |
| W034 | A function-like macro, or the C a header defines, could not be compiled for import (`use "x.h"`) |
| W035 | Catch-all `catch[value]` swallows an error without inspecting it (informational) |
| W036 | Inferred error set (`T!_`) used in a `public` function; an explicit errset is recommended for API stability |
| W037 | Function compiled with `#[unchecked]`: its unproven bounds checks are removed (informational, `-Z report-checks`) |
| W038 | Owned place overwritten while it may still hold a block (the old block leaks) |
| W039 | Match arm after a catch-all pattern (unreachable), or an ALL-CAPS binding pattern that names no constant (a misspelled constant binds) |
| W040 | Bidirectional control character in a comment or string (it can make the code read differently from what it is) |
| W041 | Warning from sigcc about C compiled for a Sigma program |
| W042 | Call to a function marked `@zork deprecated[...]` (the declaration's message is the fix) |

W024, which once proposed deprecating `var` fields, is retired along with
`var` itself: every store field names its type (Chapter 14).

## A.8 Haul codes (H)

The H codes are reserved for Haul, the planned package manager
(Appendix D.1). No current tool reports them.

| Code | Description |
|---|---|
| H001 | Version conflict (unresolved) |
| H002 | Registry unavailable / network error |
| H003 | Package not found in registry |
| H004 | Invalid `HAUL.toml` syntax |
| H005 | Lock file out of date (run `haul update` or `haul lock`) |
| H006 | Authentication failure (publishing) |
| H007 | Circular dependency detected |

## A.9 Lint codes (N)

`sigc nit`, the linter (Section 27.13), reports these, each with its lint's
badge (`warning[N008] nit[redundant-bool]`). Its level (allow, warn, deny)
comes from the lint's group, the project's nit rules (`nit.rules`, or the
`[nit]` table of `SIGMA.toml`, Section 24.2), and the command line; at deny level the report is an error. `sigc explain` takes a
lint's name or code.

| Code | Description |
|---|---|
| N001 | The same expression on both sides of a comparison, a logical operator, `-`, `^^`, `&` or `/` |
| N002 | A place assigned its own value (`set x = x`) |
| N003 | An unsigned value compared with zero in a way that is always true or always false |
| N004 | An `if` with an empty body and no `else` |
| N005 | An `if` or `limit` condition that is a constant (`true`, `1 == 1`) |
| N006 | Two `io::out` / `io::print` statements in a row, on one line or on consecutive lines |
| N007 | A comparison with `true` or `false` |
| N008 | An `if` / `else` whose branches return `true` and `false` |
| N009 | An `if` whose whole body is another `if`, neither with an `else` |
| N010 | A bare `return;` as a function's last statement |
| N011 | A function with more parameters than `[nit.config] too-many-params` (default 7) |
| N012 | A `limit` loop with no condition and no `break`, `return` or `halt` in it |
| N013 | A public function without a comment above it |
| N014 | An `else` after an `if` body that always returns, breaks or continues |
| N015 | A public unsafe function without a `// unsafe: <reason>` line directly above it, or such a line above anything else |
| N016 | A public unsafe function that `[nit.config] public-unsafe` does not list, or a listed one that is gone |
| N017 | Arithmetic mixed into a shift or a bitwise operator without parentheses |
| N018 | A shift by the width of its operand's type or more |
| N019 | A C function given a buffer and a byte count larger than the buffer |
| N020 | A statement after a `return`, `break`, `continue`, `halt` or a block that always leaves |
| N021 | A binding that hides an outer pointer, slice or address of the same name |
| N022 | The result of a C function (sigcc, a C header) thrown away |
| N023 | An allocation bound to a local that is never freed, returned, stored or passed on |
| N024 | An address from an allocation used before it is compared with 0 or null |
| N025 | An `@asm` body that returns (`ret`) after writing a callee-saved register it did not save |
| N026 | A store or array of more than 64 bytes copied into a new binding inside a loop (`expr y = x;`) |
| N027 | A heap allocation that runs on every iteration of a loop |
| N028 | A value converted with `as` to the type it already has |
| N029 | A C library function called where Sigma's standard library has the native construct |
| N030 | A local binding that is never read |
| N031 | A `use` name that nothing in the module refers to |
| N032 | An integer literal other than -1, 0, 1 and 2 inside a function body |
| N033 | A function with more decision points than `[nit.config] cyclomatic-complexity` (default 25) |
| N034 | An `else` branch that always exits while the `if` branch can continue |
| N035 | An `@unsafe { }` block in which nothing needs unsafe |
| N036 | A field read through `deref[bitcast[p +% OFFSET, rawptr], T]` with a constant offset |
| N037 | Blocks nested deeper in a function than `[nit.config] max-nesting` (default 5) |

## A.10 Fatal internal codes

| Code | Description |
|---|---|
| E034 | Type inference failed (an `unknown` type remained unresolved) |
| E035 | Internal error in the sigIL backend: a check inside sigil failed. The report names the function, keeps a copy of the input and gives the command that reproduces it (Section 30.15) |

## A.11 Linker codes (K)

`sigld`, the Sigma linker (`sigma/sigld`, written in Sigma), links ELF
objects and archives for amd64, arm64, rv64 and arm32 into static
executables, static PIEs and flat images. Its diagnostics use the same Zork protocol as the
compiler (banner `[Zork][Link]`, Chapter 23). Codes K900 and up are the notes
`sigld -v` prints about incremental relinking.

| Code | Description |
|---|---|
| K001 | Duplicate symbol: two strong definitions of one global |
| K002 | Undefined symbol (a strong reference that no input or archive member defines) |
| K005 | Unsupported relocation type for the target |
| K006 | Relocation out of range (the value does not fit the instruction or data field) |
| K007 | RISC-V PCREL_LO12 relocation without a matching PCREL_HI20 |
| K009 | ARM-to-Thumb branch needs an interworking veneer (ARMv4T has no BLX) |
| K010 | Cannot open, read or find an input file or `-l` library |
| K011 | Not a relocatable ELF object or archive, or an unsupported machine or byte order |
| K012 | Malformed object: a table or section lies beyond the end of the file |
| K013 | Machine mismatch between inputs |
| K014 | *(retired)* Thread-local storage is not supported (sigld links TLS now) |
| K015 | GOT reference to a local symbol |
| K016 | *(warning)* Entry symbol not found; the entry defaults to the start of `.text` |
| K017 | Bad command line: unknown option, missing argument, malformed `--section-start` |
| K020 | Too many program headers |
| K021 | Cannot create, size, map or rename the output file |
| K022 | Internal: more dynamic relocations than `.rela.dyn` reserved (static PIE) |
| K030 | Cannot open the linker script |
| K031 | Linker script syntax error or unsupported command |
| K032 | Linker script expression names an undefined symbol |
| K033 | Output section overflows its memory region |
| K099 | Out of memory |
| K900 | *(note)* `--gc-sections` summary: bytes removed |
| K901 | *(note)* Incremental relinking fell back to a full link, and why |
| K902 | *(note)* Incremental relink: changed inputs, moved globals, inputs relocated again |
| K903 | *(note)* ARM long-branch veneer added |

# Appendix B: Reserved Words

The following words are reserved by the language. They cannot be used as
identifiers, store names, or type aliases. The list covers the keywords of
the assembly implementation and the design of the production compiler.

## B.1 Declarations and bindings

```
func      store     expr      op        const     mut
type      foreign   export    public    private   pure
readonly  unsafe    effect    errset    noescape  inout
own       isolated
```

`handle`, `with`, `resume` and `abort` (Section 17.9.5) are not reserved.

## B.2 Statements and control flow

```
if        elif      else      guard     limit     match
break     continue  return    halt      set       over
```

## B.3 Types and type constructors

```
func      closure   union     null      void
matrix    tensor    complex
```

The other built-in type names (`int`, `float`, `byte`, `bit`,
`bool`, `char`, `str`, `cstr`, `ptr`, `array`, `any`,
`rawptr`, `voidptr`, `sym`, `slice`, `rawslice`, `raw`, `tuple`, and the
meta-types `num`, `word`, `logical`, `container`, `callable`, `aggregate`,
`structype`, `optype`, `variable`) are not keywords, just as `i64` and `u8`
are not. In a type position they name the type. Elsewhere they are ordinary
names: `expr raw = ...`, a field `word`, a function `size[array]`. A value of
that name does not change the type (`expr str = 3; expr s: str = "x";`).
No store, alias or error set may take one of them as its name (P001).

## B.4 Literals and operators

```
true      false     null      infty     addr      deref
and       or        nor       xor       not       as
```

## B.5 Modules and visibility

```
use       public    private   export
```

## B.6 Contextual words

The following words have a meaning only inside one construct, and are
ordinary names everywhere else, as `test` and `bench` are (Section 27.11):

| Word | Its construct |
|---|---|
| `to`, `step`, `reverse` | the range of `over[...]` (Section 10.8.1) |
| `from` | `use[x from m]` (Section 18.5) and `return[T from a]` (Section 5.9.1) |
| `comptime` | the `@comptime` block, function, or `on[...]` form (Chapter 22) |
| `mode` | the `mode[...]` item (Section 18.3) |
| `base` | the `base[...]` statement (planned: Appendix D.5.5) |
| `take`, `swap` | `take[place]`, `swap[a, b]` (Section 5.10) |
| `wrt` | `grad[f wrt x]` (Section 21.4) |
| `derive`, `defaults` | the `derive[...]` and `defaults[...]` items |
| `timeline` | the `timeline { }` item |
| `pred`, `predicate`, `constraint`, `interface` | their declarations |

So `expr to = 4;`, a field named `mode`, and `over[i = 0 to to step step]`
are all valid. `of`, `size` and `range` are not reserved at all.

## B.7 Notes

- `::` separates module paths and module members (`std::io`,
  `io::out`); `.` accesses members of values and types (fields, ops,
  statics, variants). The left side of `::` is always a module
  (Section 18.5.1).
- The built-in type names (B.3) are reserved as names of types only: a
  value, field or function may use one, a store, alias or error set may not.
- `main` is a reserved entry-point name. It is declared like any other
  function, `func main[] { ... }` (Section 18.4).
- `set` is a statement keyword (Section 8.1.1); no op or function may be
  named `set`.
- `unknown` is not reserved: it is an internal type-inference sentinel
  that never appears in source (Section 4.8.2), so the word is free for
  user code.

# Appendix C: Glossary

**Aggregate.** A store type, in the `aggregate` meta-family. See
`structype` and `optype`.

**Assignability.** The subtype relation `A <= B`: a value of type `A` may
be used where a value of type `B` is expected, possibly with implicit
coercion.

**Contract.** A compile-time verifiable constraint attached to a function,
store, or loop: `pre[condition]`, `post[condition]`, `inv[condition]`
(Chapter 17). Proven contracts generate no code; unprovable ones generate
explicit runtime checks; only `@unsafe contract_off` trusts the programmer.

**CTV (compile-time value).** A value known to the compiler during semantic
analysis: immutable, locationless, and never emitted to memory unless
materialized.

**CTE (compile-time execution).** The evaluation of pure Sigma code by the
compiler during semantic analysis, producing CTVs.

**Fat pointer.** A value carrying an address plus a length, such as `str`
or `slice[T]`. Sigma's pointers (`ptr[T]`, `rawptr[T]`) are thin; a
length comes from a view or from a contract, not from the pointer.

**Pointer meta-type.** The `pointer` family: `ptr[T]` (the safe pointer),
`rawptr[T]` (a C-style address-only pointer), and `voidptr` (opaque). A
pointer may hold null; the `T | null` type makes nullability explicit.

**Raw pointer.** A `rawptr[T]`: a C-model address-only pointer with no
length metadata. Bounds and termination come from a slice or a contract,
not from the pointer type.

**Haul.** The planned Sigma package manager, a post-1.0 feature (Appendix D.1).

**L-value / place.** An expression that denotes a memory location: a target
of assignment, an operand of `addr`, or a subject of mutation.

**Meta-type.** A classification grouping concrete types that share a family
of operations, such as `num`, `word`, `container`, `callable`, or `union`.

**Materialization.** The process of lowering a CTV into runtime
instructions or storage.

**Monomorphization.** The generation of a concrete instance of a generic
function or store for a specific set of type arguments, erasing generics
before codegen.

**Op.** A store-bound operation; the impure, side-effect-oriented member of
the `callable` family. `set` is the only mutation mechanism.

**Optype.** A store that declares operations, classified under `aggregate`
and `callable`.

**Place.** See l-value.

**Predicate.** A pure boolean function (`pred`), also the basis of
refinement types.

**Refinement type.** A compile-time contract over a base type, such as
`prime[i32]` or `ascii[str]`, enforced by static proof or a runtime guard
without changing the memory layout.

**RTV (runtime value).** A value resident in memory or registers during
execution, addressable and materialized.

**sigIL.** Sigma Intermediate Language: the typed, SSA-based IR between the
Sigma AST and the architecture backends.

**Store.** A user-defined aggregate type bundling fields and optional
operations, declared with `store name { ... }`.

**Structype.** A store with only fields and no operations; passive data
under `aggregate`.

**Arbitrary-width integer.** An integer type of any positive bit width,
with no upper ceiling: `u65535`, `u65536`, and `u[2^1000]` are ordinary
types. Represented as `int[signed, width]` or `i[N]`/`u[N]`. The compiler
handles exact arithmetic at compile
time for any size; runtime representation uses native registers for
narrow widths and multi-limb structures for wide ones (Section 2.2.5).

**Array meta-type.** The meta-type containing `array[T, D...]`
(homogeneous, plain ND storage) and `tuple[T1, T2, ...]`. Distinct from
the `mathematical` meta-type: `vector`, `matrix`, and `tensor` carry
mathematical invariants (operations, transformation rules) as zero-cost
wrappers over array layout.

**Tuple.** A safe immutable array of types in the `array` meta-family:
heterogeneous, fixed-size, indexable, with its value and element types
calculated entirely at compile time. Immutable by default; `mut` permits
changing individual slots but never the shape.

**Container meta-type.** The `container` family: `array[T, D...]`, the
programmer-facing indexed collection with no implied semantics beyond
storage and indexing.

**Closure.** An environment-bearing callable value, distinct from thin
function pointers. A closure captures variables from its lexical scope in
an explicit capture list; the runtime representation is a fat `{ code, env }`
pair.

**CTV_Int.** A compile-time integer value of arbitrary precision. Always exact and unbounded; materializes to
`int[signed, width]` (for any width, including `u65535` and beyond) at
runtime.

**Packed integer.** An integer field in a packed struct or bitfield that
occupies exactly N bits with no padding; a standalone width integer
occupies `ceil(N/8)` bytes with a power-of-two alignment (Section 29.14).

**Refinement-typed integer.** An integer carrying a refinement contract as
a first-class type attribute, such as `prime[u8]` or `positive[i32]`.

**Store constraint.** The bracket slot in `store[constraint] Name { ... }`
that tells semantic analysis what contents are allowed, enabling enums,
bitfields, and specialized store categories.

**Variable meta-type.** The meta-type for bindings and storage (`expr`,
`mut`, `const`), whose category is determined at compile time
via the `typeof` ladder.

**libsig.** The Sigma standard library (Chapter 25). Written in Sigma,
communicating directly with the operating system through asm and sigIL at
syscall boundaries. No libc dependency except through explicit C FFI.

**sigcc.** Sigma's own small C compiler: a chibicc-derived frontend
emitting sigIL (`sigma/sigcc`). It compiles `internc` blocks and the C a
header defines, and `sigcc --emit-decls` is how `use "x.h"` reads a header
(Chapter 26); libraries built by GCC or Clang stay external C.

**Zork.** Sigma's diagnostic system; produces phase-namespaced,
deterministic error and warning messages.

**Owned pointer.** An `own ptr[T]` (or owned view, `own str` /
`own slice[T]`): the unique owner of a heap block.
It is affine (moved, never copied), released by `mem::free`, and borrowed
implicitly when used as a plain pointer (Section 5.10).

**Root.** The local binding or parameter whose lifetime bounds a scoped
pointer. Every scoped pointer in safe code has exactly one root in the
current function (Section 5.8).

**Scoped pointer.** A pointer with `PROVENANCE_STACK` or
`PROVENANCE_BORROW`: valid only while its root is, and subject to the
escape invariants S012-S015 and to invalidation (Section 5.11).

**Invalidation event.** A move, free, `take`/`swap`, `inout` loan, or
rebinding of a root, after which every pointer rooted there is dead
(S018).

**Region.** A `store[region]` whose memory is released only as a whole,
such as `mem::arena`. Pointers into a region may point at each other
(Section 5.12).

**Isolated.** The effect level of code that may run on another thread: it
touches no mutable globals (Sections 5.13, 17.9.1).

**Zero-valid.** A type for which the all-zero bit pattern is a valid value;
only such types are implicitly zero-initialized (Section 5.14).

# Appendix D: Planned Features

This appendix collects planned designs that are **not implemented** in the current toolchain. Nothing here is accepted by
`sigc` today unless the main chapters say so. Each section names the chapter
the feature belongs to.

## D.1 Haul: the package manager (Chapter 24)

Chapter 24 describes what ships: `build.sig` programs, tasks, libraries and
the build cache. Haul is the planned package manager above that layer. It
is a post-1.0 feature: no `haul` command, `HAUL.toml`, `HAUL.lock`,
registry or package fetching exists yet. The design so far:

### D.1.1 Overview

Haul operates on projects that contain either a `SIGMA.toml` or a
`HAUL.toml` (or both). Its primary tasks:

- dependency resolution: fetching libraries from registries;
- version conflict resolution: ensuring all dependencies are compatible;
- build orchestration: invoking the compiler with the correct flags and
  module paths;
- publishing: packaging and uploading libraries to registries;
- locking: pinning exact versions for reproducible builds.

Registry model: Haul supports multiple registries. The default is the
Official Sigma Registry, managed by the Sigma project; community registries
can be added through configuration.

### D.1.2 `HAUL.toml` and `SIGMA.toml`

Haul respects both configuration files, with the following precedence:

1. `SIGMA.toml` defines the project root, compiler flags, and global mode.
   It may also contain a `[haul]` table with dependency information.
2. `HAUL.toml` contains dependency declarations, registry URLs, and build
   settings.

Nested Haul contexts:

- If a subdirectory contains a `HAUL.toml`, it is treated as a separate
  package.
- Each package resolves its own dependencies relative to its `HAUL.toml`.
- All dependencies from all nested `HAUL.toml` files are aggregated by the
  top-level Haul invocation, and conflicts are resolved globally.

Example `HAUL.toml`:

```toml
[package]
name = "myapp"
version = "0.1.0"
authors = ["Alice <alice@example.com>"]
edition = "1.0"

[dependencies]
"std.math" = "1.2.0"
"std.io" = { version = "0.8.0", registry = "community" }
"foo/bar" = { git = "https://github.com/foo/bar", branch = "main" }

[build]
mode = "mixed"
optimize = "O2"
```

Dependency sources:

- Registry: `"lib.name" = "version"` fetches from the default or named
  registry.
- Git: `{ git = "url", branch = "branch" }`.
- Local path: `{ path = "../my-lib" }`, for development.


### D.1.3 Haul and `build.sig`

Haul sits above the build file layer. The two compose cleanly:

```
project/
├── HAUL.toml
├── build.sig
└── src/
```

| Concern | Handled by |
|---|---|
| Dependencies, versions, registries | Haul |
| Downloads and package caching | Haul |
| Publishing and locking | Haul |
| Compilation and linking | `build.sig` |
| Target generation, artifacts | `build.sig` |

`haul build` uses the project's `build.sig` when one is present, feeding
it the resolved dependency paths; otherwise Haul derives compiler flags
from the TOML configuration directly (Section D.1.6). Both directions work
alone: `sigc --build` needs no Haul installation, and pure-TOML projects
need no `build.sig`.

### D.1.4 Commands

| Command | Description |
|---|---|
| `haul init` | Creates a new `HAUL.toml` (or `SIGMA.toml` with `[haul]`) in the current directory |
| `haul add <dep> [version]` | Adds a dependency; without a version, fetches the latest compatible version |
| `haul remove <dep>` | Removes a dependency |
| `haul update` | Updates all dependencies to the latest compatible versions (respecting `HAUL.lock`) |
| `haul build` | Compiles the project and all dependencies (invoking the compiler with the correct flags) |
| `haul run [args]` | Builds (if necessary) and runs the executable with arguments |
| `haul publish` | Packages and uploads the library to the configured registry |
| `haul lock` | Generates or updates `HAUL.lock` with exact versions and checksums |

### D.1.5 Version resolution and locking

Haul uses semantic versioning (SemVer 2.0) for version resolution:

- Compatibility: `1.2.3` means `^1.2.3`, allowing `1.x.x` but not `2.0.0`.
- Exact: `=1.2.3` pins exactly that version.
- Wildcard: `*` means latest, discouraged for production.

Resolution algorithm:

1. Collect all direct and transitive dependencies.
2. Compute the compatible version set for each package.
3. Resolve conflicts by picking the latest compatible version (inclusive of
   the current lock file).
4. If a conflict cannot be resolved (for example, lib A needs `foo 1.0`
   and lib B needs `foo 2.0`), Haul halts with a detailed conflict report
   and asks for user input, or accepts `--override` to install the newer
   version.

The lock file (`HAUL.lock`) pins exact versions and source hashes, ensures
reproducible builds across machines, and is committed to version control:

```toml
[locked]
"std.math" = { version = "1.2.3", hash = "sha256:abc...", source = "registry" }
"foo/bar" = { version = "git:main#a1b2c3d", source = "git" }
```

### D.1.6 Build integration

Haul invokes the Sigma compiler with the appropriate flags:

| Flag | Derived from |
|---|---|
| `--mode` | `SIGMA.toml` or `HAUL.toml` `[build].mode` |
| `--optimize` | `[build].optimize` |
| `--target` | `[build].target` (default: host) |
| `--root` | Path to `SIGMA.toml` |
| `--dependency` | Paths to all resolved dependency modules |

Dependency discovery: Haul passes dependency paths to the compiler via
`-L` or `--module-path` flags, so `use[lib]` resolves to the correct
version.

Output: Haul places build artifacts in `build/` (or a configurable
directory) and the final binary in `bin/`, relative to the `HAUL.toml`
root.

### D.1.7 Publishing

`haul publish` packages a library for upload to a registry.

Prerequisites:

- `HAUL.toml` must have `[package]` fields (name, version, authors).
- The package must be valid Sigma code (it must pass compilation).
- The author must have registry credentials (configured via
  `haul login`).

Publishing steps:

1. Run `haul build` to ensure the package compiles.
2. Create a tarball of the source, excluding build artifacts but including
   `HAUL.lock` for reproducibility.
3. Upload the tarball and metadata to the registry.
4. The registry stores the versioned package permanently.

Registry metadata tracks the package name, version, dependencies, source
hash (for integrity), and the minimal Sigma version required (based on
language features used).

### D.1.8 Registry management

Haul can be configured to use multiple registries:

| Registry | Purpose |
|---|---|
| Official | Managed by the Sigma project; contains vetted, stable libraries |
| Community | User-curated registries (optional) |
| Private | In-house registries for proprietary code |

Configuration:

```toml
[registries]
official = "https://haul.example.com"
community = "https://community.haul.example.com"
```

The default is the Official Registry. If a registry is named in a
dependency (`"std.math" = { version = "1.0", registry = "community" }`),
Haul uses that registry.

### D.1.9 Version conflict resolution

When a conflict occurs, Haul:

1. prints a detailed report showing which packages require which versions;
2. halts with a prompt if interactive, or exits with error H001 if not;
3. accepts `--override` to force the newer version, with a warning about
   potential incompatibility.

Example conflict output:

```
[Haul] Version conflict detected:
  - myapp requires std.math 1.2.0
  - libbar (required by myapp) requires std.math 2.0.0
  - libbaz (required by libbar) requires std.math 2.1.0

[Haul] Cannot resolve conflict automatically.
  Options:
    - Update myapp to use std.math 2.x (update myapp's dependencies)
    - Override using --override (will install std.math 2.1.0)
    - Reject (exit)
```

### D.1.10 Build profiles

Haul supports common build profiles:

| Profile | Flags | Purpose |
|---|---|---|
| `debug` | `-O0 -g` | Fast compile, full debug info (the default) |
| `release` | `-O2` | Optimized, no debug symbols |
| `size` | `-Os` | Optimized for code size |
| `profile` | `-O2 -g` | Optimized with symbols (for profiling) |

Select with `haul build --profile release`.

### D.1.11 Workspace support

A workspace is a directory containing multiple packages, each with its own
`HAUL.toml`, sharing a common top-level `HAUL.toml` (or `SIGMA.toml` with
`[haul.workspace]`):

```toml
[haul.workspace]
members = ["lib1", "lib2", "app"]
```

`haul build` in the workspace root builds all members, sharing dependency
resolution.

### D.1.12 Haul diagnostic codes

The H codes are reserved for Haul. No current tool reports them.

| Code | Scenario |
|---|---|
| H001 | Version conflict (unresolved) |
| H002 | Registry unavailable / network error |
| H003 | Package not found in registry |
| H004 | Invalid `HAUL.toml` syntax |
| H005 | Lock file out of date (run `haul update` or `haul lock`) |
| H006 | Authentication failure (publishing) |
| H007 | Circular dependency detected |


## D.2 Debugging, profiling and tooling (Chapter 27)

Chapter 27 describes the tools that ship. These are designed but not
built; none of the flags, modules or commands below is accepted today.

### D.2.1 Compile-time dumps and timing

| Flag | Description |
|---|---|
| `-Z time-passes` | Prints timing for each compilation phase (lexing, parsing, semantic, codegen, assembly) |
| `-Z dump-ast` | Dumps the AST after semantic analysis |
| `-Z dump-ir` | Dumps the sigIL before code generation |
| `-Z dump-cfg` | Dumps the control flow graph (as DOT) for each function |
| `-Z no-parallel` | Disables parallel compilation |
| `-Z emit-llvm` | Emits LLVM IR instead of sigIL |
| `-Z dump-ctv` | Dumps every compile-time value after constant folding (Section 21.10) |
| `-Z cte-verbose` | Prints every compile-time execution step |
| `-O3`, `-Os` | Vectorization and further optimization; a size-specific level |

Today `--ast`, `-S` and `-j 1` cover part of this (Section 27.1).

### D.2.2 Richer debug information

DWARF types and local variables, and backtraces that name source files and
lines (`main (main.sig:12)`) instead of `function+offset`.

### D.2.3 Runtime debugging (`std::debug`)

The `std/debug` module provides runtime debugging utilities that are
stripped out in release builds (`mode["release"]`, Section 24.4):

```sigma
use[std::debug];

func main[] {
    debug::assert[x > 0];          // panics if false (debug only)
    debug::log["Starting process"]; // prints to stderr (debug only)
    debug::trace["value = ", x];   // trace with multiple args (debug only)
}
```

The compiler treats `debug::assert` as a no-op in release builds; the call
is removed entirely, giving zero overhead in production. When a
runtime panic occurs (bounds check, null deref, union mismatch), the Zork
runtime prints a stack trace if `-g` was used (DWARF unwind).

### D.2.4 Instrumentation (`-pg`)

Pass `-pg` to instrument the binary for gprof (or perf with DWARF):

```bash
sigc main.sig -pg -g
./build/main
gprof ./build/main gmon.out
```

### D.2.5 A standalone benchmark module (`std::bench`)

Benchmarks ship as `std::test` items (Section 27.11.4). A standalone
module with closure bodies and a summary table is planned:

The `std/bench` module provides a micro-benchmarking harness. You can pass
a closure or a function pointer as the benchmark body:

```sigma
use[std::bench];

func bench_add[] return[void] {
    expr x = add[10, 20];
}

func main[] {
    // Using a function pointer:
    bench::run["add_int", addr[bench_add], 1_000_000];

    // Using a closure (captured values are immutable copies):
    expr radix = 10;
    bench::run["add_base", closure[value[radix]][] return[void] {
        add[radix, 20];
    }, 1_000_000];

    bench::summary[];   // prints median, min, max, throughput
}
```

Output:

```
Benchmark    Iterations    Total (ms)    Median (ns)    Throughput (ops/s)
add_int      1,000,000     12.3          12.1           82,644,628
```

The `--bench` flag runs only the benchmark and exits.

### D.2.6 Malloc debugging (`-C debug-malloc`)

The heap allocator can be compiled with canaries and fence posts:

```bash
sigc main.sig -C debug-malloc
```

In safe code, the compiler rejects the double frees and use-after-frees it
finds (S017, S018). `-C debug-malloc` exists for the code the compiler cannot
check: `@unsafe` functions, `@asm`, and foreign libraries. It detects:

- double free;
- use-after-free;
- buffer overflows (write past the allocated size);
- memory leaks (reported on exit).

Output:

```
[Sigma] Memory error: use-after-free at address 0x... (freed at main.sig:12)
```

The runtime codes R005 (use-after-free), R006 (double free) and R007
(buffer overflow) are reserved for it.

### D.2.7 Tracing (`std::trace`, `-C trace`)

The `std/trace` module provides a system call tracer similar to `strace`,
built into the runtime:

```sigma
use[std::trace];

func main[] {
    trace::enable[];            // start tracing syscalls
    io::print["hello"];
    trace::disable[];
    trace::dump[];              // print the trace buffer
}
```

Output:

```
[Trace] sys_write(fd=1, buf=0x..., len=6) -> 6
```

The compile-time flag `-C trace` enables tracing for the entire
program without code changes.

### D.2.8 Crash reports

A signal handler in the runtime that turns a crash into a Zork report
(R004) with a backtrace:

```
[Zork][Runtime] error[R004]: Segmentation fault
 --> (at program counter 0x402012)
  = Attempted to access invalid memory address 0x0.
```

### D.2.9 Editor and documentation tools

| Tool | Purpose |
|---|---|
| `sigc lsp` | Language Server Protocol: diagnostics, completion, hover, go-to-definition, renaming |


## D.3 Standard library extensions (Chapter 25)

### D.3.1 Symbolic math (`std::sym`)

A runtime companion to the compile-time `sym` type (Section 21.4):

```sigma
store symbolic {
    op var[self: symbolic, name: str] return[sym] { ... }
    op add[self: symbolic, a: sym, b: sym] return[sym] { ... }
    op mul[self: symbolic, a: sym, b: sym] return[sym] { ... }
    op grad[self: symbolic, f: sym, x: sym] return[sym] { ... }
    op integrate[self: symbolic, f: sym, x: sym] return[sym] { ... }
    op evaluate[self: symbolic, e: sym, bindings: noescape slice[any]] return[f64] { ... }
}
```

The store is named `symbolic` because `sym` is the reserved type name of
the formulas themselves (Section 21.4, Appendix B). `sym` operations fold
at compile time (Chapter 21); runtime evaluation is available for dynamic
symbolic computation.

### D.3.2 Other planned modules

- `std::unicode`: UTF-16 and UTF-32 conversion, and normalization forms
  beyond the NFC that `std::text::idna` provides.
- `std::graphics`: 2D and 3D rendering through Vulkan or OpenGL bindings.
- Binary data formats (MessagePack, CBOR) in `std::encoding`.
- HTTP connection pooling, HTTP/2, proxies, a cookie jar and multipart
  forms (`std::http`).


## D.4 Compiler internals (Chapter 28)

### D.4.1 Purity as the unit of parallel compilation

Today each module compiles in one process and modules compile in parallel
(Section 28.3). The design below parallelizes inside a module:

Sigma's purity rules (Chapter 21) let the compiler go beyond file-level
parallelism: purity is the unit of parallel compilation. The compiler
builds a reference graph over functions, types, constants, and modules:

- nodes: functions, types, constants, modules;
- edges: dependencies between them;
- independent subgraphs: parallel compilation jobs.

Pure functions have no hidden inputs, so their subgraphs are provably
independent and compile simultaneously across worker threads. Where state
changes at compile time — an explicit `@comptime` block, a mutable `@comptime`
binding — the compiler knows exactly where the barriers are, because
compile-time state change is explicit by design (Section 22.5.1). The
compiler never has to ask "could some hidden compile-time action have
touched this?"; it can reason:

```
pure A ──┐
pure B ──┼──> pure C
pure D ──┘
stateful E   ← barrier: everything after E waits on it
```

A, B, and D compile concurrently; C waits for its inputs; anything
depending on the stateful node waits for the barrier.

Graph maintenance is O(1) per dependency edge: nodes record references as
they resolve during semantic analysis, so scheduling reads a structure the
compiler already builds instead of re-analyzing source.

Because comptime evaluation is deterministic and mostly pure — constant
folding, type construction, arbitrary-precision arithmetic, range proofs, packed
layout validation — results are memoizable: same inputs always produce the
same outputs, so cached comptime results double as incremental-build
artifacts. Explicitly stateful comptime is the special case that invalidates,
not the default that needs invalidation checking.

Scheduling policy: coarse-grained tasks (modules, subgraphs of the type
graph), memoized comptime results shared between workers, and work stealing
across compiler workers. Fine-grained per-function tasks are avoided; thread
overhead would dominate. This is synchronous-and-asynchronous compilation
by configuration: `-j N` controls how much of the graph runs concurrently,
and the default rules make more of the graph concurrent rather than less.

### D.4.2 A runtime written in Sigma (Chapter 31)

Today the runtime is portable sigIL linked with each program. The design
below writes it in Sigma with `@sigil` blocks and packages it as a library
(`libruntime.a` / `libruntime.so`):

#### Syscall stubs

Syscall stubs provide a uniform interface to the kernel. They are
implemented as functions of the `sys` module, using `@sigil` blocks:

```sigma
// runtime/sys.sig
func write[fd: i64, buf: noescape ptr[u8], len: i64] return[i64] = @sigil x86_64 {
    %rax = const i64 1
    %rdi = arg fd
    %rsi = arg buf
    %rdx = arg len
    %result = syscall %rax, %rdi, %rsi, %rdx
    ret i64 %result
};

func read[fd: i64, buf: noescape ptr[u8], len: i64] return[i64] = @sigil x86_64 {
    %rax = const i64 0
    %rdi = arg fd
    %rsi = arg buf
    %rdx = arg len
    %result = syscall %rax, %rdi, %rsi, %rdx
    ret i64 %result
};

// ... open, close, mmap, munmap, exit, etc.
```

The `sys` module selects the correct `@sigil` block based on the target
architecture at compile time.

#### Allocation helpers

The runtime provides low-level memory primitives used by `std/mem`:

- `__malloc[size: i64] return[voidptr]`, allocating via `mmap`;
- `__free[p: voidptr]`, deallocating via `munmap`.

These are implemented in Sigma using the syscall stubs:

```sigma
// runtime/malloc.sig
store malloc {
    // mmap an anonymous page
    op alloc[self: malloc, nbytes: i64] return[voidptr] = @sigil x86_64 {
        %rax = const i64 9          // SYS_mmap
        %rdi = const i64 0          // addr = NULL
        %rsi = arg nbytes
        %rdx = const i64 0x3        // PROT_READ | PROT_WRITE
        %r10 = const i64 0x22       // MAP_ANONYMOUS | MAP_PRIVATE
        %r8  = const i64 -1         // fd = -1
        %r9  = const i64 0          // offset = 0
        %result = syscall %rax, %rdi, %rsi, %rdx, %r10, %r8, %r9
        ret ptr(void) %result
    };
}
```

The runtime's `malloc` is a simple `mmap` wrapper; the stdlib provides a
more sophisticated first-fit allocator on top. The runtime primitives deal
in bare `voidptr` and sit inside the unsafe boundary (Section 5.15).
Ownership begins at `std/mem`, whose `malloc` returns `own voidptr`
(Section 25.5.3).

#### Linking and compilation

The runtime compiles to a static library (`libruntime.a`) or a shared
object (`libruntime.so`). By default it is statically linked into every
Sigma executable:

```bash
# Compile runtime.sig to an object file
sigc runtime.sig --lib -o libruntime.o
ar rcs libruntime.a libruntime.o
```

Linking:

```bash
sigc main.sig -L. -lruntime -o main
```

Static linking (default) embeds the runtime in the executable, with zero
external dependencies. Dynamic linking uses `--shared-runtime` and links
against `libruntime.so`, useful for updates or reducing binary size.

#### Bootstrapping the runtime

During bootstrap, the runtime is written in assembly (NASM / GNU as). Once
the Sigma compiler is self-hosting, the runtime is rewritten in Sigma using
`@sigil` blocks, and the compiled runtime binary is byte-identical to the
assembly version.

Bootstrap path:

1. Assembly `_start`, syscall stubs, and panic handlers.
2. The bootstrap compiler (`sigc`) compiles the Sigma-written runtime.
3. The new runtime is used for all subsequent compilations.


### D.4.3 Native Sigma backends (Chapter 32)


The final step implements the architecture-specific backends (Chapter 30)
in Sigma, so the compiler translates sigIL to assembly without an external
tool:

- `backend_x86_64.sig`, `backend_aarch64.sig`, and `backend_riscv.sig` are
  Sigma stores.
- Each backend consumes a sigIL AST (in memory) and emits text assembly.
- The main driver now includes both the frontend and the native backend,
  producing the executable `sigma-2`.

Compilation:

```bash
./sigma-1 compiler/main.sig -o compiler.sigil         # emit sigIL for the whole compiler
./build/sigil -e main -t amd64_sysv compiler.sigil > compiler.s   # temporary backend
x86_64-linux-gnu-gcc -static -nostdlib compiler.s -o sigma-2      # the full compiler
```

Verification:

1. `sigma-2` must pass the test suite.
2. `sigma-2` compiled with `sigma-2` must produce a binary identical to
   `sigma-2` (self-consistency).
3. The test suite must pass on all supported architectures (x86-64,
   AArch64, RISC-V).

Once verified, `sigil` (and QBE) is no longer needed. The compiler is fully self-hosting
and can be compiled with itself.



## D.5 Language features (Chapters 2, 23, 26)

### D.5.1 The `op[...]` operation type (Section 2.2)

- Arguments: the same as `func`, but producing an operation descriptor, a
  store-bound callable.
- Not first-class: `addr[op]` cannot be taken except through `func`, because
  the backend treats the two identically. Operations lower to function
  types (Chapter 13).

### D.5.2 `dyn` container dimensions (Section 2.5)

A `dyn` size specifier, as in `array[i32, dyn]`, for runtime-determined
lengths: a fat pointer `{ addr: rawptr[i32], len: u64 }` similar to `str`,
backed by heap allocation or a borrowed memory slice.

### D.5.3 Diagnostics in other forms (Chapter 23)

**A natural-language pass.** By default the grammar engine produces structured, deterministic messages.
An optional NLP pass (compiler flag `--zork-nlp`) can:

- improve sentence flow, such as "the variable x" to "variable x";
- add contextual synonyms based on the programmer's region (future);
- provide typo suggestions, such as "Did you mean 'x'?".

NLP can be disabled (`--zork-nlp=off`) for purely deterministic,
grammar-only diagnostics.

**Localization.** The word lexicon and grammar templates can be translated to other
languages. Localization is not planned for V1, but the architecture
supports it.

### D.5.4 C++ FFI (Chapter 26)

Status: not implemented, and not planned for V1. The reasons:

- C++ name mangling is platform-dependent (Itanium, MSVC) and not
  standardized.
- C++ exceptions require unwinding metadata (DWARF, ARM EHABI) that
  Sigma's runtime does not provide.
- C++ templates and overloaded functions introduce complexity that Sigma's
  type system cannot fully represent.

Workaround: expose C++ functions through `extern "C"` wrappers, a small
C++ shim that calls the C++ code and exports a C-compatible API, compiled
separately and linked with the Sigma binary at the C ABI boundary.

### D.5.5 Deferred language constructs (Chapters 6, 10, 22)

`sigc` 0.1 does not accept three constructs that this book specifies:

**`range[T]` values.** A range literal is accepted as a `match` pattern
only; in value position `0..10` is S006 ("This expression is not
supported yet"), and `range[int]` in a type position is C051 (unknown
type). The planned value type holds `start` and `end` as a compile-time
value, for use as a container dimension and in contract conditions
(Section 6.10). `over[...]` bounds are written `a to b` or `a until b`.

**`base[...]` clauses.** A `base` clause is S006 today; write the guard as
an `if` (Section 10.9.4). The planned clause is sugar over that guard, with
the compiler proving that the recursive call decreases toward it.

**Declarations and recursion in `@comptime`.** A `func` declared inside a
`@comptime` block is S006, and a recursive call inside a `@comptime`
function is S060, because the recursive argument is not a compile-time
value. Iterate with `over` in a `@comptime` block instead (Chapter 22).

**Effects and handlers (Sections 17.9.4, 17.9.5, 18.5.8).** Code after
`resume`, resuming more than once, handlers evaluated at compile time, and
handlers that reach across tasks or threads are not planned for V1: each
needs a captured stack, which the design avoids. Grants for a whole
dependency, in `SIGMA.toml`, belong with Haul. Enforcing a grant at run
time is the operating system's part.

```cpp
// wrapper.cpp
extern "C" {
    int cpp_add(int a, int b) {
        return MyClass::add(a, b);  // call C++ code
    }
}
```
