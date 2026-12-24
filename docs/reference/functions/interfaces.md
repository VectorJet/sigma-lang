# Interfaces

A constraint bounds a generic and is resolved at compile time. An `interface`
is its runtime counterpart: a type of two words, an instance and an op table,
so one function can serve every implementation.

Detailed description: [`interface` and `constraint`](../concepts/interface.md).

## Syntax

```text
interface Name {
    [pre[condition]]
    op name[self: Name, param: T, ...] return[R];
    ...
}

store[Name] Impl { ... }
```

## Rules

- An interface is a type and a module member. Write `mod::Name` like a
  store.
- A store implements an interface only by declaring it: `store[Name] Impl`.
  Having ops with the same names is not enough (C018).
- Every op of the interface must be provided (S050). Extra ops are allowed.
- A value of interface type is `{ self, table }`: the address of the
  implementing store and the address of its op table.
- The table is static data emitted in the implementing store's module. Slots
  follow the interface's op order; the table holds the store's own ops, so a
  call is one table load and one indirect call.
- `ptr[Impl]` converts to the interface implicitly when `Impl` declares it.
  The conversion takes the address and performs no lookup.
- Only the interface's ops are callable through the interface (C018). A
  store's other fields and ops are not reachable.
- The instance is borrowed for the call. A parameter that receives a scoped
  interface value is `noescape` (S015). An all-zero interface value is not
  valid.
- A contract on an interface op binds every implementation and is checked
  at each dynamic call.
- Use a constraint (`func f[T: I][x: T]`) for monomorphized code and an
  interface (`func f[x: I]`) for one function over every implementation.
  The first has no dispatch; the second has one indirect call.

## Example

```sigma run title="Implementing an interface"
use[std::io];

interface sink {
    pre[n >= 0]
    op put[self: sink, n: i64] return[i64];
}

store[sink] counter {
    mut seen: i64;
    op put[self: counter, n: i64] return[i64] {
        return self.seen + n;
    }
}

func feed[s: noescape sink] return[i64] {
    return s.put[5];
}

func main[] {
    mut c = counter[seen = 4];
    io::print[feed[addr[c]], "\n"];
}
```

```text expect=0
9
```

> **Lowering.** An interface value is `{ ptr, ptr }`. A call loads the op
> slot, loads the function address, and performs one indirect call with the
> instance as the first argument. The table is `.rodata`; no thunk and no
> runtime lookup by name.

## Two implementations

A value of interface type can be reassigned to another implementation. The
call site does not change.

```sigma run
use[std::io];

interface sink {
    op put[self: sink, n: i64] return[i64];
    op name[self: sink] return[i64];
}

store[sink] counter {
    mut seen: i64;
    op put[self: counter, n: i64] return[i64] {
        return self.seen + n;
    }
    op name[self: counter] return[i64] {
        return 1;
    }
}

store[sink] doubler {
    k: i64;
    op name[self: doubler] return[i64] {
        return 2;
    }
    op put[self: doubler, n: i64] return[i64] {
        return n * self.k;
    }
}

func feed[s: noescape sink, n: i64] return[i64] {
    return s.put[n] * 10 + s.name[];
}

func main[] {
    mut c = counter[seen = 4];
    mut d = doubler[k = 3];
    mut s: sink = addr[d];
    expr first = s.put[7];
    set s = addr[c];
    io::print[
        feed[addr[c], 5],
        " ",
        feed[addr[d], 5],
        " ",
        first,
        " ",
        s.name[],
        "\n",
    ];
}
```

```text expect=0
91 152 21 1
```

- `first` is 21: `doubler.put[7]` is 21, times 10, plus `name` 2, would be
  212; the value shown is the raw `put`, before `feed`'s weighting.
- `feed[addr[c], 5]` is 91: `(4 + 5) * 10 + 1`.
- `feed[addr[d], 5]` is 152: `(5 * 3) * 10 + 2`.
- The interface value `s` starts as `doubler`, then points at `counter`.
  Both assignments convert a `ptr[S]` to `sink`.
