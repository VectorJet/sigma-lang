# Arrays and text

An array holds a fixed number of elements of one type. A slice is a view of
consecutive elements. A `str` is a view of text.

## Arrays

The length is part of the type, and the elements are stored inline:

```sigma run title="An array"
use[std::io];

func main[] {
    mut temps: array[i64, 4] = [18, 21, 25, 19];
    set temps[1] = 22;
    mut sum = 0;
    over[i = 0 until temps.len] { set sum += temps[i]; };
    io::print[temps.len, " days, average ", sum / 4, "\n"];
}
```

```text expect=0
4 days, average 21
```

Indexes start at 0. An index outside the array traps R001.

## Slices

A parameter of type `array[i64, 4]` accepts exactly four elements. A parameter of
type `slice[i64]` accepts any number. `xs[..]` views the whole array, and
`xs[a until b]` views a part of it:

```sigma run title="Slices"
use[std::io];

func sum[xs: slice[i64]] return[i64] {
    mut total = 0;
    over[i = 0 until xs.len] { set total += xs[i]; };
    return total;
}

func main[] {
    expr xs: array[i64, 5] = [1, 2, 3, 4, 5];
    io::print[sum[xs[..]], " ", sum[xs[1 until 3]], "\n"];
}
```

```text expect=0
15 5
```

A slice consists of an address and a length. Creating one does not copy the
elements. A function that changes the elements takes a `mut slice`:

```sigma run title="Changing elements through a slice"
use[std::io];

func double[xs: mut slice[i64]] {
    over[i = 0 until xs.len] { set xs[i] *= 2; };
}

func main[] {
    mut xs: array[i64, 3] = [1, 2, 3];
    double[xs[..]];
    io::print[xs[0], " ", xs[1], " ", xs[2], "\n"];
}
```

```text expect=0
2 4 6
```

## Text

A `str` is a sequence of bytes that holds UTF-8 text. It has a length, supports `==`,
and can be sliced:

```sigma run title="Operations on text"
use[std::io];

func main[] {
    expr s = "sigma lang";
    io::print[s.len, " ", s[0 until 5], " ", s == "sigma lang", "\n"];

    mut vowels = 0;
    over[i = 0 until s.len] {
        match s[i] {
            b'a' | b'e' | b'i' | b'o' | b'u' => { set vowels += 1; },
            _ => { },
        };
    };
    io::print[vowels, " vowels\n"];
}
```

```text expect=0
10 sigma true
3 vowels
```

`s[i]` is a byte of type `u8` and is compared with a byte literal such as `b'a'`. A
character outside ASCII occupies more than one byte: `"é".len` is 2.

## Formatted text

An f-string inserts values into text:

```sigma run title="f-strings"
use[std::io];

func main[] {
    expr name = "Ada";
    expr year = 1815;
    io::print[f"{name} was born in {year}, {2026 - year} years ago\n"];
}
```

```text expect=0
Ada was born in 1815, 211 years ago
```

The module [`std::core::strings`](../std/strings.md) contains functions for searching
and trimming:

```sigma run title="Searching and trimming"
use[std::io];
use[std::core::strings];

func main[] {
    expr line = "  port = 8080 ";
    expr eq = strings::find[line, "="];
    expr key = strings::trim[line[0 until eq]];
    expr value = strings::trim[line[eq + 1..]];
    io::print["[", key, "] [", value, "]\n"];
}
```

```text expect=0
[port] [8080]
```

## Exercises

1. Write `largest[xs: slice[i64]] return[i64]`.
2. Write `reverse[xs: mut slice[i64]]`, which reverses the elements in place.
3. Count the words of a text. A word is a maximal sequence of bytes other than
   `b' '`.

In depth: [`slice` and `until`](../concepts/slice.md).
Reference: [Arrays](../types/arrays.md), [Slices](../types/slices.md),
[Text](../types/text.md).
Next: [Stores](stores.md)
