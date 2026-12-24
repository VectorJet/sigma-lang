# `store`: aggregate types

A `store` declares a nominal aggregate type: a sequence of named fields together
with the operations defined on them. A store value contains its fields directly.

## Declaration and construction

```sigma run title="Declaration and construction"
use[std::io];

store Song {
    title: str;
    seconds: i64;
    mut plays: i64 = 0;
}

func main[] {
    mut s = Song[title = "Blue", seconds = 185];
    set s.plays += 1;
    io::print[s.title, " ", s.seconds / 60, " min, played ", s.plays, "\n"];
}
```

```text expect=0
Blue 3 min, played 1
```

- A field consists of a name, a type, and an optional default value.
- A value is constructed by naming the type and its fields. The order of the
  fields is not significant. Positional construction is S011.
- A field that has a default may be omitted. If every field has one, `Song[]`
  constructs a value.

A field without a default must be given. The current compiler does not report an
omitted field and initializes it to zero. For a pointer field this yields an
invalid address.

## Field mutability

Mutability is a property of the field. In `Song`, `plays` may be assigned and
`title` may not; `set s.title = "x"` is S009 for every `Song`.

The binding form does not restrict this. A `mut` field of a value bound with
`expr` may be assigned: `expr` prevents assignment of the binding as a whole.

## Operations

An `op` is a function in the namespace of the store. The receiver is the first
parameter, `self`:

```sigma run title="Operations"
use[std::io];

store Timer {
    mut seconds: i64 = 0;

    op add[self: Timer, minutes: i64] {
        set self.seconds += minutes * 60;
    }
    op hours[self: Timer] return[i64] {
        return self.seconds / 3600;
    }
}

func main[] {
    mut t = Timer[];
    t.add[90];
    t.add[45];
    io::print[t.hours[], " h ", t.seconds % 3600 / 60, " min\n"];
}
```

```text expect=0
2 h 15 min
```

`self` denotes the receiver itself. An assignment to a `mut` field of `self`
changes the value on which the operation was called.

An operation without `self` is static and is called through the type. A `const`
in a store is likewise accessed through the type:

```sigma run title="Static operations and constants"
use[std::io];

store Percent {
    value: i64;
    const FULL: i64 = 100;

    op of[part: i64, whole: i64] return[Percent] {
        guard[whole > 0] else { return Percent[value = 0]; };
        return Percent[value = part * Percent.FULL / whole];
    }
}

func main[] {
    io::print[Percent.of[3, 4].value, " ", Percent.of[1, 0].value, "\n"];
}
```

```text expect=0
75 0
```

## Private fields

A field declared `private` is accessible only within the declaring module. A
type with a private field can be constructed only by that module, which can
thereby enforce a condition on its values:

```sigma run title="A private field"
use[std::io];

store Even {
    private n: i64;
    op from[x: i64] return[Even] { return Even[n = x / 2 * 2]; }
    op get[self: Even] return[i64] { return self.n; }
}

func main[] {
    io::print[Even.from[7].get[], "\n"];
}
```

```text expect=0
6
```

A condition between fields may also be stated as an invariant. See
[Contracts](contracts.md#store-invariants).

## Assignment

Assignment copies all fields, including nested stores and arrays:

```sigma run title="Assignment copies nested values"
use[std::io];

store Point { mut x: i64; mut y: i64; }
store Line { mut from: Point; mut marks: array[i64, 2]; }

func main[] {
    mut a = Line[from = Point[x = 1, y = 1], marks = [5, 6]];
    mut b = a;
    set b.from.x = 100;
    set b.marks[0] = 100;
    io::print[a.from.x, " ", a.marks[0], " | ", b.from.x, " ", b.marks[0], "\n"];
}
```

```text expect=0
1 5 | 100 100
```

A pointer or slice field is copied as an address. Both values then refer to the
same storage. This applies to the containers of the standard library: a copy of
a `vector` shares its elements with the original.

## Parameters

A parameter of store type refers to the argument. An assignment to a `mut` field
of the parameter is visible to the caller:

```sigma run title="Parameters refer to the argument"
use[std::io];

store Point { mut x: i64; }

func move_right[p: Point] { set p.x += 10; }

func moved_right[p: Point] return[Point] {
    mut q = p;
    set q.x += 10;
    return q;
}

func main[] {
    mut a = Point[x = 1];
    expr b = moved_right[a];
    io::print[a.x, " ", b.x, "\n"];
    move_right[a];
    io::print[a.x, "\n"];
}
```

```text expect=0
1 11
11
```

A function that must not change its argument copies it into a `mut` binding
first, as `moved_right` does.

## Equality

`==` is not defined for stores (S004). A type that requires a comparison defines
an operation:

```sigma run title="A comparison operation"
use[std::io];

store User {
    id: i64;
    name: str;
    op same[self: User, other: User] return[bool] { return self.id == other.id; }
}

func main[] {
    expr a = User[id = 7, name = "ada"];
    expr b = User[id = 7, name = "Ada L."];
    io::print[a.same[b], "\n"];
}
```

```text expect=0
true
```

## Recursive types

A store cannot contain a value of its own type. It may contain a pointer to one,
and `| null` marks the end of the structure:

```sigma run title="A linked list"
use[std::io];

store Node {
    value: i64;
    next: ptr[Node] | null;
}

func sum[at: noescape ptr[Node] | null] return[i64] {
    return match at {
        null => 0,
        ptr[Node][n] => n.value + sum[n.next],
    };
}

func main[] {
    mut c = Node[value = 3, next = null];
    mut b = Node[value = 2, next = addr[c]];
    mut a = Node[value = 1, next = addr[b]];
    io::print[sum[addr[a]], "\n"];
}
```

```text expect=0
6
```

## Generic stores

A store may take type parameters. Each combination of arguments is a distinct
type:

```sigma run title="A generic store"
use[std::io];

store Pair[A, B] {
    first: A;
    second: B;
}

func main[] {
    expr p = Pair[str, i64][first = "age", second = 36];
    io::print[p.first, " = ", p.second, "\n"];
}
```

```text expect=0
age = 36
```

`Pair[str, i64]` denotes the type. The following bracket group constructs a value
of it.

## Layout

Fields are stored in source order with padding for alignment. The size is
rounded up to the largest field alignment, so the order of the fields affects
the size:

```sigma run title="Field order and size"
use[std::io];

store Loose { a: u8; b: i64; c: u8; }
store Tight { b: i64; a: u8; c: u8; }

func main[] {
    io::print[sizeof(Loose), " ", sizeof(Tight), "\n"];
}
```

```text expect=0
24 16
```

[Data layout](../types/layout.md) describes packed stores and bitfields.

## Related declarations

| Declaration | Definition |
|---|---|
| `store` | a value holds all fields |
| [`store[enum]`](enum.md) | a value holds one of several variants |
| `store[union]` | all fields share the same storage |
| [`store[region]`](region.md) | the type allocates storage that is released as a whole |
| [`store[I]`](interface.md) | the type implements the interface `I` |

Sigma has no inheritance. Composition uses fields, and dynamic dispatch uses
interfaces.

> **Lowering.** A store is a sigIL aggregate with the fields in source order. An
> operation is a function whose first parameter is the receiver. No header or
> type tag is added.

Reference: [Stores](../types/stores.md).
