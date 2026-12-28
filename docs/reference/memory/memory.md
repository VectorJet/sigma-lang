# Memory

Arrays own inline storage. A slice is a pointer and a length that views
storage owned elsewhere. A pointer is one address. Provenance connects a
pointer to the storage it came from, so the compiler can reject a pointer
that outlives its owner.

## Syntax

```text
slice     := array-or-slice "[" [ expr ] ":" [ expr ] "]" | array "[" expr "until" expr "]"
address   := "addr" "[" place "]" | "&" place
deref     := "deref" "[" ptr "]" | "deref" "[" ptr "," type "]"
ptr-type  := "ptr" "[" T "]" | "*" type | "rawptr" "[" T "]" | "voidptr"
```

## Rules

- `xs[:]` views all of `xs`; `xs[a until b]` views `a .. b-1`; `xs[..b]`
  and `xs[a..]` are the open forms.
- Slicing never allocates. The slice keeps the array's address and the
  chosen length.
- Slice indexing is bounds-checked (R001). Pointer indexing is not.
- `addr[x]` and `&x` produce a `ptr[T]`. `deref[p]` reads or writes exactly
  `sizeof(T)` bytes.
- A pointer may point at stack storage, a field, or a heap block. The
  compiler tracks its provenance; returning a pointer to a local is S012.
- A parameter of slice type is `noescape` unless it says `inout`: the callee
  may read it and may not keep it after the call.
- `own ptr[T]` marks the unique owner of a heap block. `rawptr[T]` is the C
  model and needs `@unsafe` to dereference.

## Example

```sigma run title="Arrays, slices and pointers"
use[std::io];

func main[] {
    mut xs: array[i64, 4] = [1, 2, 3, 4];
    expr s: slice[i64] = xs[1 until 3];
    expr p = addr[xs[0]];
    io::print[len[s], " ", s[0] + s[1], " ", deref[p], "\n"];
}
```

```text expect=0
2 5 1
```

> **Lowering.** `slice[T]` is `{ ptr(T), i64 }`, copied by value. A bounds
> check is `chk bounds` before the load. `addr` is `alloca` plus an address;
> `deref` is a `load`/`store` at the pointee type. Provenance is a
> compile-time fact and leaves no runtime metadata.

## Provenance and escapes

Every pointer and slice has a root: the storage it came from. The checker
follows the root and rejects a pointer that could outlive it.

- S012: a pointer or slice to a local is returned from the function.
- S013: a pointer is stored somewhere that outlives its root.
- S014: a pointer into one region is stored through a pointer into another.
- S018: a view is used after its owner was lent `inout` and could have
  reallocated or moved.

A parameter is `noescape` by default for pointer and slice types. The callee
may read and write through it, but may not keep it after the call. Write
`noescape` to state the default. An `inout` parameter lends its storage to
the callee and invalidates views of it. An `own` parameter takes the block
and the caller may not use it again.

## Allocation

- A local array is stack storage. It dies at the end of its scope.
- A global array is static storage. It lives for the process.
- A heap block comes from `std::alloc` and has an owner: `own ptr[T]` or
  `own slice[T]`. Passing it moves it; there is no reference count and no GC.
- A region store owns a whole block. Its allocations die together when the
  region is reset or released. See [Regions](regions.md).
- Slices never allocate. Strings never allocate when sliced or compared.
  Joining strings is an explicit library call that returns an owned value.

## Raw memory

`rawptr[T]` and `voidptr` drop the compiler's checks. Reading or writing
`rawptr` needs `@unsafe`, or the global `-C unsafe-pointers` setting. Use
`volatile_load` and `volatile_store` for memory a device can change. Neither
raw access nor volatile access disables array bounds checks.

## Lifetimes

| Storage | Created by | Ends | Checked by |
|---|---|---|---|
| local | `expr`, `mut`, a parameter | end of scope | S012 |
| static | a module-level binding | process exit | none |
| heap | an allocator call | `free` | S017, S018 |
| region | a region's `alloc` | `reset` or release | S018, S022 |
| temporary | an expression's result | end of statement | caller's slot |

A pointer's lifetime is the lifetime of its root, not of the pointer value.
A slice has the same root as the array it views.

## Invalidation

These events end a view:

- The owner moves (`own`, a return, or `take`).
- The owner is lent `inout` and may reallocate or move.
- The scope that owns a local ends.
- The region is reset or released.
- The allocation is freed.

Using a view after one of these is S018. The checker follows the view, not
the address, so a copy of the pointer does not escape the rule. A loop is
checked for what one turn leaves to the next.

An operation that declares `self: inout ptr[T]` lends the instance it is called
on. `r.next[]` therefore ends each view that an operation of `r` with
`self: noescape ptr[T]` returned:

```sigma
expr kept = r.field[0];
r.next[]?;
io::print[kept];          // S018
```

A store that is passed by value lends a view by name: `op text[self: T]
return[str from self]`, or `func f[d: T] return[str from d]`. A view that a
`match` arm takes out of a result is a view of the same root.

A store that is passed by value is passed by reference and is `noescape`. A
function that receives one cannot lend it `inout` (S019); its parameter is to be
declared `inout T`, which leaves the call as it is, or `inout ptr[T]`, for which
the caller writes `addr[r]`.

In `std`, the text of `text::builder`, `fmt::Buffer`, `document`, `kv::Db`, and
`csv::record_reader` is lent in this way. A function that appends to a builder
takes it as `b: inout text::builder`.

## Zero and uninitialized memory

- A local without an initializer holds no defined value. It
  must be assigned before it is read.
- A static (`expr`) array is zero-initialized. A `mut` global with an
  initializer has that value; without one it is zero.
- A heap block is uninitialized. The allocator does not zero it.
- `sizeof` and layout do not depend on initialization.
- A byte with value 0 is not `null` unless the type says so.
