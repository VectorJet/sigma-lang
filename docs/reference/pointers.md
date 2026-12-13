# Pointers

A pointer is one address word. The type says what the compiler checks; the
value carries no metadata. `ptr[T]` is the default safe pointer. `rawptr[T]`
is the C model and needs an unsafe context. `voidptr` is opaque.

## Syntax

```text
ptr-type := "ptr" "[" T "]" | "*" type | "rawptr" "[" T "]" | "voidptr"
address  := "addr" "[" place "]" | "&" place
deref    := "deref" "[" ptr "]" | "deref" "[" ptr "," type "]"
nullable := "ptr" "[" T "]" "|" "null"
```

## Rules

- `addr[x]` and `&x` take the address of a place: a local, a field, an array
  element, or a global. They produce `ptr[T]`.
- `deref[p]` reads or writes exactly `sizeof(T)`. `deref[p, T]` overrides the
  access width and warns W015.
- A pointer is thin and is not bounds-checked. Array and slice indexing is.
- A `ptr[T]` value may hold `null`; the type `ptr[T] | null` states that
  absence is possible. Extract the payload with `match` or `as` before
  dereference. `deref` on the union is S006.
- `voidptr` cannot be dereferenced. Convert with `as ptr[T]`; the conversion
  is checked and may trap.
- `rawptr[T]` drops pointee checking and requires `@unsafe` (or the
  `-C unsafe-pointers` flag) at the use site.
- Each pointer has a provenance: the storage it came from. A pointer may not
  outlive that storage. Returning `addr` of a local is S012.
- Pointer equality compares addresses. Pointer order is not defined.

## Example

```sigma run title="Writing through a pointer"
use[std::io];

func main[] {
    mut x: i64 = 7;
    expr p: ptr[i64] = addr[x];
    set deref[p] += 1;
    io::print[x, " ", deref[p], "\n"];
}
```

```text expect=0
8 8
```

> **Lowering.** `ptr(T)` is a single address in sigIL. `deref` is a `load` or
> `store` at the pointee type. Provenance is compile-time only and is erased
> before code generation. `chk null` guards a pointer that may be null.

## Pointer kinds

| Form | Words | Checks | Use |
|---|---|---|---|
| `ptr[T]` | 1 | bounds, null, provenance | the default |
| `ptr[T] \| null` | 1 | as `ptr[T]`, plus a null proof | absence is expected |
| `rawptr[T]` | 1 | none | C memory, `@unsafe` |
| `voidptr` | 1 | alignment on conversion | opaque handle |
| `own ptr[T]` | 1 | unique owner | a heap block |
| `noescape ptr[T]` | 1 | no escape | a borrowed parameter |
| `inout ptr[T]` | 1 | no escape, lends | a mutating parameter |

A parameter mode is written before the type: `buf: noescape ptr[u8]`. It is
not part of the type and does not appear in a function's signature for
assignment.

## Null and absence

- `ptr[T]` may hold a null address, but the type does not say so. The union
  `ptr[T] | null` states that a missing value is expected, and the compiler
  requires a proof before `deref`.
- A proof is a `match` arm that names the pointer, or a comparison that
  excludes `null` on the path to the dereference. The checker follows the
  control flow; there is no runtime null check after a proof.
- `deref` on a union is S006. Extract the pointer first.
- A function that may return no pointer returns `ptr[T] | null`; a function
  that may fail returns `T!E`. The two are different: absence is not an
  error value.
- An all-zero pointer value is null. A pointer to address 0 is not a valid
  Sigma value.

## Provenance

- A pointer's root is the storage it came from: a local, a global, a heap
  block, or a region.
- `addr[x]` gives a pointer rooted in `x`'s storage. The pointer may not
  outlive that storage (S012).
- `addr[xs[i]]` roots the pointer in the array, not in the element. The
  array must stay alive.
- A pointer from an allocator is rooted in the allocation. Freeing the
  allocation invalidates it.
- Passing a pointer to a `noescape` parameter does not move the root; the
  callee may not keep it. Passing `own` moves the root.
- A region pointer is valid until the region is reset or released. Track the
  region, not each allocation.

## Matching a nullable pointer

A `match` on `ptr[T] | null` uses `null` and a typed pattern that binds the
pointer:

```sigma run
use[std::io];

func show[v: ptr[i64] | null] {
    match v {
        null => io::out["empty\n"],
        ptr[i64][p] => io::print[deref[p], "\n"],
    };
}

func main[] {
    mut x: i64 = 5;
    show[null];
    show[addr[x]];
}
```

```text expect=0
empty
5
```

- The pattern is written as a type with a binding: `ptr[i64][p]`. The bound
  `p` is a `ptr[i64]`, so `deref[p]` needs no proof.
- The `null` arm must be present. A match that covers only the pointer is
  not exhaustive (S041).
- Passing `null` to the parameter is allowed: the slot's type names the
  absence.
- After a `match` arm, the pointer's lifetime is the arm's scope; it cannot
  escape the arm's storage.
