# `interface` and `constraint`: abstraction over types

An interface and a constraint each name a set of operations that a type must
provide. An interface is resolved at run time, and a constraint at compile time.

| Property | `interface` | `constraint` |
|---|---|---|
| resolution | at run time, through a table | at compile time |
| generated code | one function | one function per type |
| values of different types in one array | permitted | not permitted |
| cost of a call | one table load and an indirect call | a direct call |

## Interfaces

An interface declares operations without bodies. A store implements it by naming
it in its declaration and defining each operation:

```sigma run title="An interface with two implementations"
use[std::io];

interface Shape {
    op area[self: Shape] return[f64];
    op name[self: Shape] return[str];
}

store[Shape] Square {
    side: f64;
    op area[self: Square] return[f64] { return self.side * self.side; }
    op name[self: Square] return[str] { return "square"; }
}

store[Shape] Rect {
    w: f64;
    h: f64;
    op area[self: Rect] return[f64] { return self.w * self.h; }
    op name[self: Rect] return[str] { return "rectangle"; }
}

func show[s: noescape Shape] {
    io::print[s.name[], " ", s.area[], "\n"];
}

func main[] {
    mut a = Square[side = 2.0];
    mut b = Rect[w = 2.0, h = 4.5];
    show[addr[a]];
    show[addr[b]];
}
```

```text expect=0
square 4.0
rectangle 9.0
```

- An implementation that lacks an operation is S050.
- Conformance is declared. A store that defines matching operations without
  naming the interface does not implement it.
- An interface value is created from the address of a store. It refers to the
  store and does not contain it.
- Only the operations of the interface are accessible through an interface value.

## Heterogeneous sequences

Interface values of different implementations have the same type and may be
elements of one array:

```sigma run title="A heterogeneous array"
use[std::io];

interface Animal {
    op sound[self: Animal] return[str];
}

store[Animal] Cat {
    op sound[self: Cat] return[str] { return "meow"; }
}

store[Animal] Dog {
    big: bool;
    op sound[self: Dog] return[str] {
        return match self.big { true => "WOOF", false => "woof" };
    }
}

func main[] {
    mut c = Cat[];
    mut d = Dog[big = true];
    mut e = Dog[big = false];
    expr all: array[Animal, 3] = [addr[c], addr[d], addr[e]];
    over[i = 0 until all.len] { io::print[all[i].sound[], " "]; };
    io::print["\n"];
}
```

```text expect=0
meow WOOF woof 
```

A type can be added without a change to code that uses the interface. An
[enumeration](enum.md) has the converse property: an operation can be added
without a change to the type.

| Expected extension | Construct |
|---|---|
| further types, possibly in other modules | `interface` |
| further operations over a fixed set of cases | `store[enum]` with `match` |

## Substitution in tests

A function that receives an external service as an interface can be tested with an
implementation that returns fixed values:

```sigma run title="A substitute implementation"
use[std::io];

interface Clock {
    op hour[self: Clock] return[i64];
}

store[Clock] Fixed {
    at: i64;
    op hour[self: Fixed] return[i64] { return self.at; }
}

func greeting[c: noescape Clock] return[str] {
    return match c.hour[] {
        5..11 => "good morning",
        12..17 => "good afternoon",
        _ => "good evening",
    };
}

func main[] {
    mut early = Fixed[at = 8];
    mut late = Fixed[at = 22];
    io::print[greeting[addr[early]], ", ", greeting[addr[late]], "\n"];
}
```

```text expect=0
good morning, good evening
```

## Constraints

A constraint bounds a type parameter. The compiler instantiates the function for
each type argument:

```sigma run title="A constraint"
use[std::io];

constraint Ordered[T] {
    op lt[a: T, b: T] return[bool];
}

store Version {
    major: i64;
    minor: i64;
    op lt[self: Version, other: Version] return[bool] {
        if[self.major != other.major] { return self.major < other.major; };
        return self.minor < other.minor;
    }
}

func largest[T: Ordered][xs: slice[T]] return[T] {
    mut best = xs[0];
    over[i = 1 until xs.len] {
        if[lt[best, xs[i]]] { set best = xs[i]; };
    };
    return best;
}

func main[] {
    expr n: array[i64, 3] = [4, 9, 2];
    expr v: array[Version, 2] = [Version[major = 1, minor = 4], Version[major = 1, minor = 10]];
    io::print[largest[n[..]], " ", largest[v[..]].minor, "\n"];
}
```

```text expect=0
9 10
```

- A numeric type satisfies `Ordered` through its operator `<`.
- A store satisfies a constraint by defining the operations. No declaration is
  required.
- Within the function, an operation is called by name: `lt[a, b]`.
- `T: A + B` requires both constraints.

The predefined bound `num` admits every numeric type. See
[Generics](../functions/generics.md).

## Selection

A constraint is appropriate when the type is known at each call. An interface is
appropriate when values of different types are combined at run time, or when a
separate instance per type is not desired. A function that is used with a single
type requires neither.

> **Lowering.** An interface value is a pair of the store's address and the address
> of its operation table. A constraint is erased after instantiation.

Reference: [Interfaces](../functions/interfaces.md),
[Generics](../functions/generics.md).
