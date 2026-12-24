# Allocation

Memory is allocated through an allocator, which is an ordinary value. A function that
allocates either receives an allocator or returns an `own` value.

## The process heap

`heap::default_allocator[]` returns the allocator of the process heap. It may be used from
several threads.

```sigma run title="Allocation and release"
use[std::io];
use[std::alloc::heap];
use[std::alloc::allocator];

func main[] return[i64!_] {
    expr a = heap::default_allocator[];

    expr one = allocator::create[i64][a]?;
    set deref[one] = 7;
    io::print[deref[one], " "];
    allocator::destroy[i64][a, one];

    expr many = allocator::alloc_slice[i64][a, 3]?;
    over[i = 0 until 3] { set many[i] = i + 1; };
    io::print[many[0] + many[1] + many[2], "\n"];
    allocator::free_slice[i64][a, many];
    return Ok[0];
}
```

```text expect=0
7 6
```

| Function in `std::alloc::allocator` | Semantics |
|---|---|
| `create[T][a]`, `destroy[T][a, p]` | allocates and releases one value, `own ptr[T]` |
| `alloc_slice[T][a, n]`, `free_slice[T][a, s]` | allocates and releases `n` values, `own mut slice[T]` |
| `dupe[T][a, s]` | allocates a copy of a slice |
| `failing[]` | returns an allocator whose allocations fail, for tests |

Allocated memory is not initialized. A block must be released through the allocator from
which it was obtained. A failed allocation returns `Err[AllocError.OutOfMemory]`.

## Regions

An arena allocates blocks that are released together:

```sigma run title="An arena"
use[std::io];
use[std::alloc::heap];

func main[] return[i64!_] {
    expr r = heap::arena_new[4096]?;
    expr a = r.alloc[8]? as ptr[i64];
    expr b = r.alloc[8]? as ptr[i64];
    set deref[a] = 1;
    set deref[b] = 2;
    io::print[deref[a] + deref[b], "\n"];
    r.release[];
    return Ok[0];
}
```

```text expect=0
3
```

The arena is a [region](../concepts/region.md). A pointer into it cannot be returned from the
function that owns the arena. The compiler does not reject a use after a direct
`release[]` in the same function; the release should be the last use.

## Allocator modules

| Module | Source of memory | Application |
|---|---|---|
| `std::alloc::heap` | the process heap | general use |
| `std::alloc::arena` | blocks of another allocator, released together | allocations with a common end |
| `std::alloc::fixed` | a buffer provided by the caller | bounded memory, freestanding targets |
| `std::alloc::pool` | items of one size from another allocator | many objects of one type |
| `std::alloc::slab` | as `pool`, with the return of empty pages | varying demand |
| `std::alloc::general` | size classes over another allocator | allocation statistics and leak detection |
| `std::alloc::page` | pages of the operating system | large blocks |

An allocator value derived from one of these stores (`arena_allocator`, `fixed_allocator`,
and others) holds the address of the store. The store must not be moved while the
allocator is in use. Obtaining the address requires `@unsafe`.
