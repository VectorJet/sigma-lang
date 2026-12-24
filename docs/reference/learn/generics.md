# Generics, closures, and interfaces

A function may be parameterized by a type, by another function, or by an interface. This
chapter introduces the three forms.

## Type parameters

The first bracket group after the name declares the type parameters:

```sigma run title="A generic function"
use[std::io];

func largest[T: num][xs: slice[T]] return[T] {
    mut best = xs[0];
    over[i = 1 until xs.len] {
        if[xs[i] > best] { set best = xs[i]; };
    };
    return best;
}

func main[] {
    expr whole: array[i64, 3] = [3, 9, 4];
    expr parts: array[f64, 2] = [1.5, 0.5];
    io::print[largest[whole[..]], " ", largest[parts[..]], "\n"];
}
```

```text expect=0
9 1.5
```

The bound `T: num` restricts `T` to numeric types and permits the comparison in the body.
The type argument is inferred from the call. The compiler generates a separate function
for each type argument.

A store may also have type parameters:

```sigma run title="A generic store"
use[std::io];

store Pair[A, B] {
    first: A;
    second: B;

    op flip[self: Pair[A, B]] return[Pair[B, A]] {
        return Pair[B, A][first = self.second, second = self.first];
    }
}

func main[] {
    expr p = Pair[i64, str][first = 1, second = "one"];
    expr q = p.flip[];
    io::print[q.first, " ", q.second, "\n"];
}
```

```text expect=0
one 1
```

## Function parameters

The name of a function is a value and may be passed as an argument:

```sigma run title="Passing a function"
use[std::io];

func count_if[xs: slice[i64], wanted: func[i64] return[bool]] return[i64] {
    mut n = 0;
    over[i = 0 until xs.len] {
        if[wanted[xs[i]]] { set n += 1; };
    };
    return n;
}

func is_even[x: i64] return[bool] { x % 2 == 0 }

func main[] {
    io::print[count_if[[1, 2, 3, 4, 6], is_even], "\n"];
}
```

```text expect=0
3
```

A closure is a function written as an expression. It lists the bindings that it captures
from the enclosing scope:

```sigma run title="A closure that captures a value"
use[std::io];

func count_if[xs: slice[i64], wanted: noescape closure[i64] return[bool]] return[i64] {
    mut n = 0;
    over[i = 0 until xs.len] {
        if[wanted[xs[i]]] { set n += 1; };
    };
    return n;
}

func main[] {
    expr limit_at = 3;
    expr n = count_if[[1, 2, 3, 4, 6], closure[value[limit_at]][x: i64] return[bool] {
        return x > limit_at;
    }];
    io::print[n, "\n"];
}
```

```text expect=0
2
```

`value[x]` captures a copy of `x`. `borrow[x]` captures a reference.

## Interfaces

A type argument is determined at compile time. An interface permits values of different
types to be used through the same operations at run time:

```sigma run title="An interface with two implementations"
use[std::io];

interface Shape {
    op area[self: Shape] return[i64];
    op name[self: Shape] return[str];
}

store[Shape] Square {
    side: i64;
    op area[self: Square] return[i64] { return self.side * self.side; }
    op name[self: Square] return[str] { return "square"; }
}

store[Shape] Rect {
    w: i64;
    h: i64;
    op area[self: Rect] return[i64] { return self.w * self.h; }
    op name[self: Rect] return[str] { return "rect"; }
}

func describe[s: noescape Shape] {
    io::print[s.name[], " ", s.area[], "\n"];
}

func main[] {
    mut a = Square[side = 3];
    mut b = Rect[w = 2, h = 5];
    describe[addr[a]];
    describe[addr[b]];
}
```

```text expect=0
square 9
rect 10
```

`store[Shape] Square` declares that `Square` implements `Shape`. The compiler verifies that
every operation is defined.

## Selection

| Variation | Construct |
|---|---|
| the type, known at compile time | a type parameter |
| one step of the computation | a function or a closure |
| the type, known only at run time | an interface |
| a fixed set of cases | an [enum](enums.md) |

## Exercises

1. Write `map_all[xs: mut slice[i64], f: func[i64] return[i64]]`.
2. Add a store `Circle` that implements `Shape`.

In depth: [`closure`](../concepts/closure.md),
[`interface` and `constraint`](../concepts/interface.md).
Reference: [Generics](../functions/generics.md),
[Closures](../functions/closures.md),
[Interfaces](../functions/interfaces.md).
Next: [Modules and projects](modules.md)
