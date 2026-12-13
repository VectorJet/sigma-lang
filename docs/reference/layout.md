# Data layout

Store fields are laid out in declaration order with natural alignment. The
total size rounds up to the largest field alignment. `sizeof` reports the
result at compile time.

## Syntax

```text
store     := "store" [ "[" constraint { "," arg } "]" ] name "{" ... "}"
constraint:= "enum" | "union" | "bitfield" | "region" | int-type
backing   := "store" "[" "enum" "," type "]"
size      := "sizeof" "(" type ")" | "sizeof" "[" type "]"
```

## Rules

- Fields are placed one after another. Padding is inserted before a field
  whose alignment is larger than the current offset. The store's alignment is
  its largest field alignment.
- `sizeof(point)` for two `i64` fields is 16. A `u8` followed by an `i64`
  takes 16 bytes: one byte, seven padding, eight data.
- `store[union]` places every field at offset 0 and sizes to the largest
  field. Writing one member is visible through another; this is the C union
  model.
- `store[bitfield]` packs fields into bits, in declaration order. A `bit`
  field is one bit; a `uN` field takes `N` bits. The backing integer is the
  total width rounded to a byte. See [Integers](integers.md).
- `store[enum]` with no backing type uses the smallest integer that holds
  every discriminant. `store[enum, W]` fixes the tag to `W`, which is how a C
  enum keeps its width.
- An enum variant with a payload makes the store a tagged union: the tag and
  the largest payload. A tag-only enum is just its integer tag.
- `@typeInfo[T].size` and `@typeInfo[T].align` give the same numbers without
  a call.

## Example

```sigma run title="Sizes of stores, unions and bitfields"
use[std::io];

store point {
    x: i64;
    y: i64;
}

store[union] Word {
    mut i: i32;
    mut c: array[u8, 4];
}

store[bitfield] Flags {
    a: u2;
    b: bit;
    c: bit;
}

store[enum, u8] Level {
    Low = 1;
    High = 3;
}

func main[] {
    io::print[sizeof(point), " ", sizeof(Word), " ", sizeof(Flags), " ", sizeof(Level), " ", Level.High.tag, "\n"];
}
```

```text expect=0
16 4 1 1 3
```

A union's members overlap:

```sigma run title="Reading a union two ways"
use[std::io];

store[union] Word {
    mut i: i32;
    mut c: array[u8, 4];
}

func main[] {
    mut w = Word[i = 108];
    io::print[w.c[0], " ", w.i, "\n"];
}
```

```text expect=0
108 108
```

> **Lowering.** A store is a sigIL struct `{ T1, T2, ... }`; `sizeof` folds
> to its byte size. A union store is a struct of overlapping fields at offset
> 0. A bitfield is one integer with shift and mask operations. The layout is
> the C layout, so an imported C struct uses it unchanged.

## Packed stores

`store[packed]` or `#[packed]` removes the padding between fields. The
store's alignment becomes 1, so a packed value may be unaligned in an array.

```sigma run
use[std::io];

#[packed]
store Attr {
    a: u8;
    b: u64;
}

store[packed] Word {
    a: u8;
    b: u64;
}

func main[] {
    expr p = Attr[a = 17, b = 34];
    expr bytes = addr[p] as ptr[u8];
    io::print[sizeof(Attr), " ", sizeof(Word), " ", bytes[1], "\n"];
}
```

```text expect=0
9 9 34
```

- `sizeof(Attr)` is 9: one byte for `a`, then `b` at offset 1. The natural
  layout would use 16 bytes.
- `b` is read at offset 1 through a `ptr[u8]`. The value 34 is the low byte
  of `b`.
- A packed field access may be unaligned. The backend uses an unaligned load
  or a byte sequence.
- `#[packed]` and `store[packed]` are the same layout. Use the attribute when
  the declaration is shared and the store form when the store itself owns
  the choice.

## Bitfields

`store[bitfield]` packs fields into one backing integer, in declaration
order. A field's type states its bit width.

```sigma run
use[std::io];

store[bitfield] Header {
    mut version: u4;
    mut readable: bit;
    mut writable: bit;
    mut executable: bit;
    mut reserved: bit;
}

store[bitfield] Mixed {
    mut a: u5;
    mut b: u7;
    mut c: i8;
}

func main[] {
    expr h: Header;
    set h.version = 13;
    set h.writable = 1;
    io::print[
        sizeof(Header),
        " ",
        h.version,
        " ",
        h.writable,
        " ",
        h.readable,
        " ",
        sizeof(Mixed),
        "\n",
    ];
    expr m: Mixed;
    set m.a = 31;
    set m.b = 100;
    set m.c = 0 - 5;
    io::print[m.a, " ", m.b, " ", m.c, "\n"];
}
```

```text expect=0
1 13 1 0 3
31 100 -5
```

- `Header` is `u4` plus four `bit` fields: 8 bits, one byte. `version` is 13,
  `writable` is 1, and `readable` is 0.
- The fields share one integer. Writing `version` changes the low four bits
  only; the other fields keep their values.
- `Mixed` is 5 + 7 + 8 = 20 bits, rounded to three bytes. The signed `i8`
  field holds -5.
- A value that does not fit a field's width is an error, not a silent
  truncation. `u5` holds 0 through 31.
- A `bit` field is a one-bit value. It is not a `bool`; assign 1 or 0.

> **Lowering.** A packed store is the same struct without padding. A bitfield
> is one integer; a field write is a shift, a mask, and an or. A field read
> is a shift and a mask, with a sign extension for a signed field. The
> backing width is the total bits rounded up to a byte.
