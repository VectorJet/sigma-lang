# `store[region]`: region allocation

A region, also called an arena, allocates blocks from a contiguous buffer and
releases all of them together. It is suited to work with a definite end, such as
the processing of one request or one file.

An allocation advances an offset. A release resets it:

```text
[ a a a | b b | c c c c | . . . . . . . . ]
                        ^ next free byte
```

## Library regions

`heap::arena_new[n]?` creates a region backed by the heap:

```sigma run title="A heap-backed region"
use[std::io];
use[std::alloc::heap];

store Point {
    mut x: i64;
    mut y: i64;
}

func job[] return[i64!_] {
    expr r = heap::arena_new[4096]?;
    mut sum = 0;
    over[i = 1 to 10] {
        expr p = r.alloc[16]? as ptr[Point];
        set p.x = i;
        set p.y = i * i;
        set sum += p.x + p.y;
    };
    r.release[];
    return Ok[sum];
}

func main[] return[i64!_] {
    io::print[job[]?, "\n"];
    return Ok[0];
}
```

```text expect=0
440
```

`release[]` returns the memory to the heap. `reset[]` makes the region empty and
retains its memory.

## Verification

The compiler associates each pointer returned by an allocation with the region:

- A pointer into a region cannot be returned from a function that owns the region
  (S012).
- After a call that takes the region as `inout` or `own`, earlier pointers into it
  cannot be used (S018).
- An operation that can release memory must take `self` as `inout` or `own`
  (S022).

The current compiler does not invalidate earlier pointers when `reset[]` or
`release[]` is called directly on the region. A pointer must not be used after
such a call. The release should be the last use of the region.

## Cyclic references

Values in one region may refer to each other without restriction, since none of
them is released individually:

```sigma run title="A region declaration with cyclic references"
use[std::io];

mut memory: array[u8, 4096];

store Person {
    mut age: i64;
    mut friend: ptr[Person];
}

store[region] Arena {
    mut used: i64 = 0;

    op alloc[self: noescape ptr[Arena], size: i64] return[voidptr] {
        @unsafe {
            expr at = self.used;
            set self.used = at + size;
            return addr[memory[at]] as voidptr;
        };
    }
    op reset[self: inout ptr[Arena]] {
        set self.used = 0;
    }
}

func main[] {
    mut arena = Arena[];
    expr a = addr[arena];
    expr ada = a.alloc[16] as ptr[Person];
    expr bob = a.alloc[16] as ptr[Person];
    set ada.age = 36;
    set bob.age = 41;
    set ada.friend = bob;
    set bob.friend = ada;
    io::print[ada.friend.age, " ", ada.friend.friend.age, " ", arena.used, " bytes\n"];
    a.reset[];
    io::print[arena.used, " bytes\n"];
}
```

```text expect=0
41 36 32 bytes
0 bytes
```

The example also shows the declaration of a region type:

- `store[region]` designates the type as a region.
- An allocating operation takes `self: noescape ptr[Arena]`.
- A releasing operation takes `self: inout ptr[Arena]`.

The storage in the example is a global array. A complete implementation also
verifies the remaining capacity and rounds the size up to the required
alignment.

## Restrictions

- A single block cannot be released.
- No cleanup is performed for the contents. A resource held by a value in the
  region must be released separately.
- Memory use grows until the region is reset. A region must not be retained for
  the lifetime of a long-running program without a reset.

## Selection

| Lifetime of the values | Mechanism |
|---|---|
| all end together | a region |
| independent of each other | [`own`](own.md) and an allocator |
| elements of one collection | a [container](../std/collections.md) |
| cyclic references | a region |

> **Lowering.** An allocation is an addition. A reset is a store of zero. There is
> no per-block metadata.

Reference: [Regions](../memory/regions.md), [Allocation](../std/alloc.md).
