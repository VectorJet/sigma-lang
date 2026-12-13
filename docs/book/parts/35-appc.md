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
