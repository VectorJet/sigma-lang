# Stores

A `store` is an aggregate type with named fields and associated operations. It
corresponds to a struct in C or Rust.

## Declaration

```sigma run title="A store"
use[std::io];

store Book {
    title: str;
    pages: i64;
    mut read: i64 = 0;
}

func main[] {
    mut b = Book[title = "Sigma", pages = 300];
    set b.read = 120;
    io::print[b.title, ": ", b.read, " of ", b.pages, "\n"];
}
```

```text expect=0
Sigma: 120 of 300
```

- A value is constructed by naming its fields, in any order.
- A field that has a default may be omitted.
- Only a field declared `mut` may be assigned. `set b.pages = 1` is rejected.

## Operations

An `op` is a function that belongs to a store. Its first parameter, `self`, is the
value on which it is called:

```sigma run title="Operations on a store"
use[std::io];

store Account {
    owner: str;
    mut balance: i64 = 0;

    op deposit[self: Account, amount: i64] {
        set self.balance += amount;
    }

    op is_empty[self: Account] return[bool] {
        return self.balance == 0;
    }
}

func main[] {
    mut a = Account[owner = "Ada"];
    io::print[a.is_empty[], " "];
    a.deposit[50];
    a.deposit[25];
    io::print[a.is_empty[], " ", a.balance, "\n"];
}
```

```text expect=0
true false 75
```

`a.deposit[50]` changes `a`. Sigma has no classes and no inheritance.

## Static operations

An operation without `self` is called through the type and commonly constructs a
value. A `const` declared in a store is accessed in the same way:

```sigma run title="Static operations and constants"
use[std::io];

store Color {
    r: u8;
    g: u8;
    b: u8;
    const MAX: i64 = 255;

    op gray[level: u8] return[Color] {
        return Color[r = level, g = level, b = level];
    }
}

func main[] {
    expr c = Color.gray[128];
    io::print[c.r, " ", c.g, " ", c.b, " of ", Color.MAX, "\n"];
}
```

```text expect=0
128 128 128 of 255
```

## Assignment

Assignment copies the fields. The two values are independent:

```sigma run title="Assignment copies"
use[std::io];

store Point {
    mut x: i64;
    mut y: i64;
}

func main[] {
    mut a = Point[x = 1, y = 2];
    mut b = a;
    set b.x = 10;
    io::print[a.x, " ", b.x, "\n"];
}
```

```text expect=0
1 10
```

## Exercises

1. Add `withdraw[self: Account, amount: i64] return[bool]`, which returns `false`
   and leaves the balance unchanged if it is insufficient.
2. Write a store `Rect` with the operations `area` and
   `contains[self: Rect, p: Point]`.

In depth: [`store`](../concepts/store.md).
Reference: [Stores](../types/stores.md).
Next: [Enums and optionals](enums.md)
