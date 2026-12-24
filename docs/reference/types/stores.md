# Stores

A `store` is a record: named fields, in order. Fields may have defaults. A
store may declare `op`s that take `self`. `store[enum]` declares variants
instead of fields.

Detailed description: [`store`](../concepts/store.md).

## Syntax

```text
store     := "store" [ "[" constraint "]" ] name [ "[" T { "," T } "]" ] "{"
               { field | op | variant } "}"
field     := [ "mut" ] name ":" type [ "=" expr ] ";"
variant   := name [ "[" type { "," type } "]" ] ";"
instance  := name "[" [ field "=" expr { "," field "=" expr } ] "]"
op-call   := place "." op-name "[" arg { "," arg } "]"
```

## Rules

- Fields are laid out in source order with C-like padding and alignment.
  `@typeInfo[T].size` gives the size.
- A field is immutable unless declared `mut`. `set p.x = v` needs `mut x`
  (S009).
- An instance names the fields it sets. Omitted fields take their defaults. A
  field without a default must be given; the current compiler does not report a
  missing one and sets it to zero.
- An `op` is called with `p.op[args]` and works on `p` as `self`.
- `store[enum]` variants are tags. `Color.Green` constructs a tag-only
  variant; `Tree.Node[3, 4]` constructs one with a payload.
- A `match` on an enum names its variants without qualification and must be
  exhaustive.
- Stores are values: assignment copies all fields. There is no implicit
  reference.

## Example

```sigma run title="A store with an operation"
use[std::io];

store point {
    mut x: i64;
    mut y: i64 = 4;
    op sum[self: point] return[i64] {
        return self.x + self.y;
    }
}

func main[] {
    mut p = point[x = 3];
    io::print[p.x, " ", p.y, " ", p.sum[], "\n"];
}
```

```text expect=0
3 4 7
```

Enums are stores with a tag layout:

```sigma run title="An enum store"
use[std::io];

store[enum] Color { Red; Green; Blue; }

func name[c: Color] return[str] {
    return match c {
        Red => "red",
        Green => "green",
        Blue => "blue",
    };
}

func main[] {
    io::print[name[Color.Green], "\n"];
}
```

```text expect=0
green
```

> **Lowering.** A store is a sigIL struct `{ T1, T2, ... }`; field access is
> `field` plus `load`/`store`. An `op` is a function whose first parameter is
> the store. A tag-only enum is an integer with the declared backing width;
> an enum with payloads is a tagged union, `{ tag, payload }`, sized to the
> largest variant.

## Variants with payloads

A `store[enum]` variant may carry fields. The store is then a tagged union:

```sigma run
use[std::io];

store[enum] Tree {
    Leaf;
    Node[i64, i64];
}

func sum[t: Tree] return[i64] {
    return match t {
        Leaf => 0,
        Node[a, b] => a + b,
    };
}

func main[] {
    io::print[sum[Tree.Node[3, 4]], "\n"];
}
```

```text expect=0
7
```

## Copy and identity

- Assignment copies a store. Two variables never share fields.
- A parameter of store type refers to the caller's store: `set p.x` in the
  function changes the caller's `mut` field. For a private copy, assign the
  parameter to a `mut` first. When a function is meant to change its argument,
  `inout ptr[Store]` says so in the signature.
- A function pointer or closure inside a store is copied like any other
  field. A closure that borrows cannot be stored where it would outlive the
  borrow (S064).
- Stores have no `==` (S004). Compare the fields that matter, or write an op.

## Ops and self

- `op name[self: T, ...]` is a method. `self` is passed explicitly in the
  declaration and implicitly at the call site.
- `self: T` is the instance the op is called on. `set self.x` changes that
  instance; the field must be `mut`.
- `self: noescape ptr[T]` takes its address for the call. `self: inout
  ptr[T]` also has exclusive access, and may release what the store owns.
  `self: own ptr[T]` and `self: own T` take the value over.
- A pointer receiver needs no `addr` at the call: `p.op[]` lends `p`.
- An op may return a value or `void`. It may be generic like a function.
- An op is not a free function. `p.sum[]` resolves through `p`'s type; a
  name alone does not.

## Construction and defaults

- `Point[x = 1, y = 2]` constructs a store by naming every field. The order
  of the names does not matter; leave out only fields that have a
  default.
- A field default is written in the declaration: `mut x: i64 = 0;`. A
  default is evaluated at construction, not shared.
- A store with a default for every field can be built with `Point[]`.
- An enum variant with a payload is constructed as `Tree.Node[3, 4]`;
  a tag-only variant is a value: `Level.High`.
- A union store is constructed by naming one field:
  `Word[i = 108]`. Writing a second field would be a second member; the
  checker rejects it.

## Static members

- A `const` inside a store belongs to the store's namespace and is read as
  `Point.ORIGIN`. It has no per-instance storage.
- An op without `self` is a static op, called as `Point.make[1, 2]`.
- A static field is written `const` or `expr` and is shared by every
  instance; a `mut` field belongs to an instance.
- `Point.default` names a static field; `p.x` names an instance field. The
  base's kind decides which lookup runs (C028/C029).

## Generic stores

- `store box[T] { value: T; }` is a type constructor. `box[i64]` is a type;
  `box[i64][value = 42]` is a value.
- Each instantiation is a distinct type with its own layout. `box[i64]` and
  `box[f64]` do not assign to each other.
- An op in a generic store may name `T` in its parameters and result.
- A generic store's constraint is checked at the instantiation, not at the
  declaration.
- A store may implement an interface or satisfy a constraint; see
  [Interfaces](../functions/interfaces.md).
