# Memory

Sigma has no garbage collector and performs no implicit allocation in ordinary code.
The program determines where each value is stored and when heap memory is released.
The compiler verifies the use of pointers and owned values.

## Storage

| Storage | Lifetime | Examples |
|---|---|---|
| static | the execution of the program | string literals, globals |
| stack | the enclosing block | `expr` and `mut` bindings in a function |
| heap | until released | text constructed at run time, growable containers |

## Pointers

A `ptr[T]` is the address of a `T`. `addr[x]` yields the address of `x`, and `deref[p]`
denotes the value at `p`:

```sigma run title="Changing the caller's variable"
use[std::io];

func add_one[n: inout ptr[i64]] {
    set deref[n] += 1;
}

func main[] {
    mut count = 5;
    add_one[addr[count]];
    add_one[addr[count]];
    io::print[count, "\n"];
}
```

```text expect=0
7
```

A modifier before `ptr` states how the function uses the pointer:

| Parameter | Meaning |
|---|---|
| `noescape ptr[T]` | the pointer is not retained after the call |
| `inout ptr[T]` | the function also has exclusive access |
| `own ptr[T]` | the function takes ownership |

A `ptr[T]` is never null. A pointer that may be null has the type `ptr[T] | null` and is
examined with `match`.

## Lifetime of locals

A local variable ceases to exist when its function returns. Returning its address is
rejected with S012:

```text
func broken[] return[ptr[i64]] {
    mut x = 1;
    return addr[x];
}
```

## Ownership

The concatenation of two texts requires new memory. A function that allocates returns
an `own` value, which the caller must release:

```sigma run title="An owned text"
use[std::io];
use[std::collections::text];

func main[] return[i64!_] {
    expr full = text::concat["Ada ", "Lovelace"]?;
    io::print[full[..], " has ", full.len, " bytes\n"];
    text::free[full];
    return Ok[0];
}
```

```text expect=0
Ada Lovelace has 12 bytes
```

- The allocation can fail, so the call is followed by `?`.
- `full[..]` is a view of type `str`. It does not own the text.
- `text::free` takes ownership. A later use of `full` is S017.

A value is also moved when it is returned or passed to another `own` parameter. At any
time it has one owner.

## Allocators

A function or container that allocates receives an allocator as an argument:

```sigma run title="Allocating a slice"
use[std::io];
use[std::alloc::heap];
use[std::alloc::allocator];

func main[] return[i64!_] {
    expr a = heap::default_allocator[];
    expr squares = allocator::alloc_slice[i64][a, 5]?;
    over[i = 0 until 5] { set squares[i] = i * i; };
    io::print[squares[4], " of ", squares.len, "\n"];
    allocator::free_slice[i64][a, squares];
    return Ok[0];
}
```

```text expect=0
16 of 5
```

`heap::default_allocator[]` is the allocator of the process heap.
[Allocation](../std/alloc.md) describes the alternatives.

## Checks

| Error | Result |
|---|---|
| index out of range | trap R001 |
| return of the address of a local | S012 |
| use of a moved or released value | S017 |
| use of a nullable pointer without a `match` | compile-time error |

Operations that are not subject to these checks require `@unsafe`. They are not used in
this course.

## Exercises

1. Write `swap_values[a: inout ptr[i64], b: inout ptr[i64]]`.
2. In the example of an owned text, print `full` after it is released and examine the
   diagnostic.

In depth: [`own` and borrowing](../concepts/own.md),
[`store[region]`](../concepts/region.md).
Reference: [Pointers](../memory/pointers.md),
[Ownership](../memory/ownership.md), [Memory](../memory/memory.md).
Next: [Collections](collections.md)
