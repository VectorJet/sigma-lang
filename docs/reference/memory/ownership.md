# Ownership

`own ptr[T]` is the unique owner of a heap block. Passing it moves it.
`take` moves a value out of a place; `swap` replaces it and returns the old
value. Ownership is checked at compile time and has no runtime tag.

Detailed description: [`own` and borrowing](../concepts/own.md).

## Syntax

```text
own-type := "own" "ptr" "[" T "]"
move     := "take" "[" place "]"
swap     := "swap" "[" place "," expr "]"
```

## Rules

- An `own` value has exactly one owner. Passing it to a function moves it;
  the caller may not use it afterwards (S017).
- Returning an `own` value transfers it to the caller. A moved-from `mut`
  binding becomes usable again when it is reassigned.
- `take[place]` returns the value and leaves `null` in the place. The place
  must hold an optional owning pointer.
- `swap[place, value]` stores `value` and returns the previous value. It
  moves both, with no copy of the owned block.
- `own` is not `noalias`. A fresh block may be `noalias` when a function
  promises a new object on every call.
- Borrowing through an owner is allowed until it moves: `peek[p]` may read,
  `p` may then move, and the old borrow is dead.
- Heap allocation is explicit (`std::alloc`). `own ptr` does not allocate by
  itself; it marks the result of an allocation as owned.
- `region` stores provide whole-region release; see [Regions](regions.md).

## Example

Ownership is compile-time only; a static cell stands in for a heap block:

```sigma run title="Owned pointers"
use[std::io];

mut cell: i64 = 0;

func acquire[v: i64] return[own ptr[i64]] {
    set cell = v;
    return addr[cell];
}

func release[p: own ptr[i64]] {
}

func main[] {
    mut p = acquire[1];
    set deref[p] = 2;
    io::print[deref[p], " "];
    release[p];
    set p = acquire[5];
    io::print[deref[p], "\n"];
    release[p];
}
```

```text expect=0
2 5
```

> **Lowering.** `own` is a type qualifier checked before lowering; it adds no
> field and no tag. `take` is a load plus a null store. `swap` is a load, a
> store, and the old value. A move is a pointer copy at run time.

## Returning a borrow

A function that returns a view of its arguments states where the result may
point:

```text
func f[a: str, b: str] return[str from a, b] { ... }
```

- `from a, b` names the parameters the result may borrow from. The caller
  roots the result at the tightest of those arguments.
- A function that forwards the result names its own parameters:
  `return[str from x, y]`.
- The list must include every parameter the result may point into. Missing
  one is S015 at the return.
- A return with no `from` borrows nothing: its result must be owned or
  static. A `str` literal is static, so returning it is allowed.

```sigma run
use[std::io];

func longer[a: str, b: str] return[str from a, b] {
    if[a.len > b.len] {
        return a;
    };
    return b;
}

func main[] {
    io::print[len[longer["abc", "hello"]], "\n"];
}
```

```text expect=0
5
```

## `take` and `swap`

`take[place]` returns the value and leaves `null`. `swap[place, v]` stores
`v` and returns the previous value. Both move the owned block.

```sigma run
use[std::io];

mut cell_a: i64 = 11;
mut cell_b: i64 = 22;

func acquire_a[] return[own ptr[i64]] {
    return addr[cell_a];
}

func acquire_b[] return[own ptr[i64]] {
    return addr[cell_b];
}

store holder {
    mut slot: own ptr[i64] | null;
}

func show[v: ptr[i64] | null] {
    match v {
        null => io::out["empty"],
        ptr[i64][p] => io::out[deref[p]],
    };
}

func main[] {
    mut h = holder[slot = acquire_a[]];
    expr got = take[h.slot];
    show[got];
    io::out[" "];
    show[h.slot];
    io::out["\n"];
    set h.slot = acquire_a[];
    expr old = swap[h.slot, acquire_b[]];
    show[h.slot];
    io::out[" "];
    show[old];
    io::out["\n"];
}
```

```text expect=0
11 empty
22 11
```

- `take[h.slot]` reads 11 and leaves `h.slot` as `null`. The second `show`
  prints `empty`.
- `swap[h.slot, acquire_b[]]` stores the `b` pointer and returns the old
  `a` pointer. `h.slot` reads 22; `old` reads 11.
- The place's type must be an optional owning pointer. `take` of a non-null
  `own ptr[T]` is S019.
- `swap` does not allocate. It is a load, a store, and the old value.
