# `own` and borrowing: ownership of memory

Heap memory must be released exactly once, after its last use. Sigma has no
garbage collector. Ownership is part of the type, and the compiler verifies the
use of owned values.

| Role | Types | Rights and obligations |
|---|---|---|
| owner | `own ptr[T]`, `own str`, `own mut slice[T]` | may use the value; must release it or transfer it |
| borrower | `ptr[T]`, `str`, `slice[T]` | may use the value for a limited time |

## Owned values

An allocation returns an owned value. The release takes an owned value:

```sigma run title="Allocation and release"
use[std::io];
use[std::alloc::heap];
use[std::alloc::allocator];

func main[] return[i64!_] {
    expr a = heap::default_allocator[];
    expr p = allocator::create[i64][a]?;
    set deref[p] = 41;
    set deref[p] += 1;
    io::print[deref[p], "\n"];
    allocator::destroy[i64][a, p];
    return Ok[0];
}
```

```text expect=0
42
```

`create` has the result type `own ptr[i64]`, which transfers the block to the
caller. `destroy` has a parameter of that type and takes it back.

## Moves

An owned value is moved when it is passed to an `own` parameter, assigned to
another binding, or returned. The source binding cannot be used afterwards:

```text
allocator::destroy[i64][a, p];
io::print[deref[p]];

error[S017]: Use of 'p' after its owned value was moved
```

The rule excludes the use of released memory and a second release. If one branch
of an `if` moves a value, the value is unavailable after the `if`.

A move copies the address. It has no other run-time effect.

## Borrowing

A function that does not take ownership declares a parameter without `own`. The
caller retains the value:

```sigma run title="Borrowing an owned text"
use[std::io];
use[std::collections::text];

func count_a[s: str] return[i64] {
    mut n = 0;
    over[i = 0 until s.len] { if[s[i] == b'a'] { set n += 1; }; };
    return n;
}

func main[] return[i64!_] {
    expr s = text::concat["ban", "ana"]?;    // own str
    io::print[count_a[s[..]], " ", s[..], "\n"];
    text::free[s];
    return Ok[0];
}
```

```text expect=0
3 banana
```

The parameter type states the contract between caller and callee:

| Parameter | Contract |
|---|---|
| `s: str`, `xs: slice[T]` | the callee reads the value |
| `p: noescape ptr[T]` | the callee uses the pointer during the call and does not retain it |
| `p: inout ptr[T]` | the callee has exclusive access for the duration of the call |
| `p: own ptr[T]` | the callee takes ownership |

## `noescape`

The address of a local variable may be passed only to a parameter that is
`noescape` or `inout`:

```sigma run title="A noescape parameter"
use[std::io];

func double[p: noescape ptr[i64]] {
    set deref[p] *= 2;
}

func main[] {
    mut n = 21;
    double[addr[n]];
    io::print[n, "\n"];
}
```

```text expect=0
42
```

A call that passes such an address to a plain `ptr[T]` parameter is S015. Within
the callee, storing a `noescape` pointer in a global is S013. Returning the address
of a local is S012.

## `inout`

An `inout` parameter has exclusive access to its target:

```sigma run title="inout parameters"
use[std::io];

func swap_values[a: inout ptr[i64], b: inout ptr[i64]] {
    expr old = deref[a];
    set deref[a] = deref[b];
    set deref[b] = old;
}

func main[] {
    mut x = 1;
    mut y = 2;
    swap_values[addr[x], addr[y]];
    io::print[x, " ", y, "\n"];
}
```

```text expect=0
2 1
```

`swap_values[addr[x], addr[x]]` is S019, since both arguments have the same root.

## Borrowed and owned results

A result that borrows from a parameter is declared with `from`. A result that
holds a new allocation is declared with `own`:

```sigma run title="Borrowed and owned results"
use[std::io];
use[std::collections::text];

func shout[s: str] return[own str!_] {
    return Ok[text::concat[s, "!"]?];
}

func short[s: str] return[str from s] {
    return s[0 until 2];
}

func main[] return[i64!_] {
    expr loud = shout["hello"]?;
    io::print[loud[..], " ", short["hello"], "\n"];
    text::free[loud];
    return Ok[0];
}
```

```text expect=0
hello! he
```

The caller must release `loud`. The result of `short` is a view and is not
released.

## Owned fields

An owned value cannot be moved out of a field by assignment (S020). `take` moves
the value out and stores `null`. `swap` stores a new value and returns the
previous one:

```sigma run title="take and swap"
use[std::io];
use[std::alloc::heap];
use[std::alloc::allocator];

store Slot {
    mut item: own ptr[i64] | null = null;
}

func make[v: i64] return[own ptr[i64]!_] {
    expr p = allocator::create[i64][heap::default_allocator[]]?;
    set deref[p] = v;
    return Ok[p];
}

func finish[p: own ptr[i64] | null] {
    match p {
        null => io::print["empty\n"],
        ptr[i64][q] => {
            io::print["free ", deref[q], "\n"];
            allocator::destroy[i64][heap::default_allocator[], q];
        },
    };
}

func main[] return[i64!_] {
    mut s = Slot[item = make[1]?];
    finish[swap[s.item, make[2]?]];
    finish[take[s.item]];
    finish[take[s.item]];
    return Ok[0];
}
```

```text expect=0
free 1
free 2
empty
```

`take` requires a field of type `own ptr[T] | null`. After it, the field is
`null`.

## Limits of the verification

- **Leaks.** An owned value that is not released is not reported. The allocator
  `std::alloc::general` counts outstanding blocks.
- **Containers.** The containers of the standard library are stores. A copy shares
  the underlying memory, and only one of the copies may be released.
- **Unsafe code.** Pointers obtained in an `@unsafe` block are not tracked.

## Selection

| Requirement | Mechanism |
|---|---|
| values of fixed size | locals, arrays, and stores; no allocation |
| growable sequences and maps | [containers](../std/collections.md) with a deferred `deinit` |
| many allocations with a common end | a [region](region.md) |
| individual blocks with independent lifetimes | `own ptr[T]` |

> **Lowering.** `own`, `noescape`, and `inout` are verified and then erased. Each
> is an address at run time.

Reference: [Ownership](../memory/ownership.md), [Pointers](../memory/pointers.md),
[Allocation](../std/alloc.md).
