# Regions

A region is an arena: memory is released as a whole, not one object at a
time. `store[region]` declares its operations, and pointers it returns are
rooted at the region binding.

Detailed description: [`store[region]`](../concepts/region.md).

## Syntax

```text
region-store := "store" "[" "region" "]" name "{" { field | op } "}"
release-op   := "op" name "[" "self" ":" ( "inout" | "own" ) "ptr" "[" name "]" "]" ...
```

## Rules

- An allocation op takes `self: noescape ptr[region]` and returns a pointer
  into the region (usually `voidptr`, cast at the call site).
- A release op takes `self: inout ptr[region]` or `own ptr[region]`. An op
  that could release memory must take one of those (S022).
- Pointers rooted at the region may point at each other, including cycles.
  That is safe because none of them is freed alone.
- The region binding must outlive every pointer into it. Moving it
  invalidates those pointers (S018).
- A direct `r.reset[]` or `r.release[]` does not yet mark earlier pointers as
  dead. Do not use them after it.
- `reset` sets the offset back to zero. Nothing runs per object: there are
  no destructors.
- A region does not allocate by itself. Its `alloc` op decides where the
  bytes come from; it can use a static buffer, a heap block, or mapped pages.

## Example

```sigma run title="An arena region"
use[std::io];

mut pool: array[u8, 4096];

store gnode {
    mut id: i64;
    mut peer: ptr[gnode];
}

store[region] arena {
    mut used: i64;
    op alloc[self: noescape ptr[arena], nbytes: i64] return[voidptr] {
        @unsafe {
            expr at = self.used;
            set self.used = at + nbytes;
            return addr[pool[at]] as voidptr;
        };
    }
    op reset[self: inout ptr[arena]] {
        set self.used = 0;
    }
}

func walk[g: noescape ptr[gnode]] return[i64] {
    return g.id * 10 + g.peer.id;
}

func main[] {
    mut ar = arena[used = 0];
    expr a = addr[ar];
    expr n1 = a.alloc[16] as ptr[gnode];
    expr n2 = a.alloc[16] as ptr[gnode];
    set n1.id = 1;
    set n2.id = 2;
    set n1.peer = n2;
    set n2.peer = n1;
    io::print[walk[n1], " ", walk[n2], " "];
    a.reset[];
    io::print[ar.used, "\n"];
}
```

```text expect=0
12 21 0
```

> **Lowering.** A region is an ordinary store. An allocation is a bump of
> its offset; `reset` stores zero. No free list and no per-object metadata is
> emitted. A pointer into the region is a plain address.
