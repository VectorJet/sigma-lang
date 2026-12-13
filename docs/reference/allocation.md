# Allocation

Allocation in Sigma is explicit. A program that never names an allocator
never requests heap memory from the runtime. An allocator is an ordinary
value that is passed to the code that needs it.

## Modules

| Name | Role |
|---|---|
| `std::alloc::allocator` | the allocator interface: allocate, resize, free |
| `std::alloc::heap` | the process heap allocator; `heap::default_allocator[]` |
| `std::alloc::arena` | bump allocation from a block |
| `std::alloc::fixed` | a fixed-size buffer as an allocator |
| `std::alloc::page` | page-granular allocation |
| `std::alloc::pool` | fixed-size objects |
| `std::alloc::slab` | size-class slabs |
| `std::alloc::general` | a general-purpose allocator |

## Rules

- `alloc::allocator` is an interface: `alloc`, `resize`, and `free`. A
  concrete allocator implements it.
- An allocation returns `own ptr[T]` or `own slice[T]`. The owner is
  unique; passing it moves it.
- A failed allocation returns an error value, not `null`. The caller decides
  whether to retry, fall back, or halt.
- `heap::default_allocator[]` asks the operating system for memory. It is not
  a C `malloc` and it carries no header per block.
- An arena allocates by bumping an offset. Its objects are not freed one by
  one; `reset` releases all of them. See [Regions](regions.md).
- A fixed allocator wraps a buffer the caller owns. It never grows.
- `own ptr` does not itself allocate. It marks the result of an allocation
  as the unique owner.
- Freeing is a call on the allocator with the same pointer. There is no
  hidden destructor and no reference count.
- The standard library's collections take an allocator as a value. A
  collection without an allocator is inline and fixed size.

## Shape

```text
expr a = heap::default_allocator[];
expr p = a.alloc[i64, 16]?;        // own ptr[i64], 16 elements
...
a.free[p];
```

The exact generics of an allocator call are in `std/alloc`; the rule is the
same: the allocator is explicit, the result is owned, and failure is a value.

> **Lowering.** A heap allocation is a `mmap` or `brk` request from the
> runtime's heap, depending on size. An arena allocation is an add. An
> allocator call is an ordinary Sigma call through its interface.
> No allocation happens at startup.

## Allocator values

- An allocator is a value of an interface type: a pair of an instance and an
  op table. A function that needs memory takes one as a parameter.
- An allocator's operations are `alloc`, `resize`, and `free`. `resize` may
  move the block; a moved block invalidates every pointer into it (S018).
- `heap::default_allocator[]` returns the process allocator. It is a
  function call; no global allocator constant exists.
- An arena, fixed, page, pool, or slab allocator wraps a backing source and
  implements the same interface. The caller chooses by passing a different
  value.
- A collection stores the allocator it was given. All of its growth
  goes through that allocator.

## Failure

| Operation | On failure |
|---|---|
| `alloc` | returns `Err[AllocError]` |
| `resize` | returns the original block, unchanged |
| `free` | takes no error; the block must be valid |
| a collection's `push` | returns an error; the collection is unchanged |

- A failed allocation returns an error value and does not trap. The caller
  decides how to handle it.
- A fallible collection operation returns `T!E`; use `?` or `catch` like any
  other result.
- A `free` of a block that was not allocated by the same allocator is
  undefined behavior. There is no tag on the block.
- A `free` of an already freed block is undefined behavior. Ownership makes
  a double free a compile error on the safe path (S017).

## Sizing

- `alloc[T, n]` allocates `n` elements of `T`, not `n` bytes. Use
  `alloc[u8, n]` for a byte buffer.
- The allocator rounds the size to its alignment and may allocate more. The
  caller sees the requested length.
- A large allocation may be a separate mapping; a small one comes from a
  heap region. The language does not promise which.
