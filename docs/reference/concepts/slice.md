# `slice` and `until`: views of sequences

A `slice[T]` is a view of consecutive elements of type `T`. It consists of an
address and a length. It does not own the elements, and creating one copies
nothing. A `str` has the same representation and holds text.

## Slices as parameters

The length of an `array[T, N]` is part of its type. The length of a slice is a
run-time value, so one function accepts sequences of any length:

```sigma run title="A slice parameter"
use[std::io];

func sum[xs: slice[i64]] return[i64] {
    mut total = 0;
    over[i = 0 until xs.len] { set total += xs[i]; };
    return total;
}

func main[] {
    expr a: array[i64, 3] = [1, 2, 3];
    expr b: array[i64, 5] = [10, 20, 30, 40, 50];
    io::print[sum[a[..]], " ", sum[b[..]], " ", sum[b[1..3]], "\n"];
}
```

```text expect=0
6 150 90
```

`a[..]` views all elements of `a`. A function that operates on a sequence should
take a slice. An array parameter is appropriate when the length is fixed by the
meaning of the parameter.

## Ranges

| Form | Elements |
|---|---|
| `xs[..]` | all elements |
| `xs[a..b]` | `a` through `b`, inclusive |
| `xs[a until b]` | `a` up to, and excluding, `b` |
| `xs[a..]` | `a` through the last element |
| `xs[..b]` | the first element through `b`, inclusive |

`xs[0 until n]` views the first `n` elements and is valid for `n = 0`:

```sigma run title="Inclusive and exclusive ranges"
use[std::io];

func main[] {
    expr text = "hello world";
    expr n = 5;
    io::print[text[0 until n], "|", text[n + 1..], "\n"];
    expr none = text[0 until 0];
    io::print[none.len, "\n"];
}
```

```text expect=0
hello|world
0
```

## Mutable slices

`slice[T]` permits reading. `mut slice[T]` also permits assignment to the
elements, which changes the viewed storage:

```sigma run title="Assignment through a slice"
use[std::io];

func fill[xs: mut slice[i64], value: i64] {
    over[i = 0 until xs.len] { set xs[i] = value; };
}

func main[] {
    mut a: array[i64, 6] = [1, 2, 3, 4, 5, 6];
    fill[a[2..4], 0];
    over[i = 0 until a.len] { io::print[a[i], " "]; };
    io::print["\n"];
}
```

```text expect=0
1 2 0 0 0 6 
```

The viewed array must be `mut`; otherwise the conversion is S009.

A read-only slice reflects later changes to the storage:

```sigma run title="A slice reflects later changes"
use[std::io];

func main[] {
    mut a: array[i64, 3] = [1, 2, 3];
    expr view = a[..];
    set a[0] = 100;
    io::print[view[0], "\n"];
}
```

```text expect=0
100
```

## Output buffers

A function that produces a sequence of unknown length takes a `mut slice` and
returns the number of elements it wrote. The caller views the initial part of
the buffer:

```sigma run title="An output buffer"
use[std::io];

func write_digits[n: i64, buf: mut slice[u8]] return[i64] {
    mut rest = n;
    mut len = 0;
    limit[rest > 0][rest /= 10] {
        set buf[len] = (rest % 10) as u8 + b'0';
        set len += 1;
    };
    return len;
}

func main[] {
    mut buf: array[u8, 20];
    expr n = write_digits[1234, buf[..]];
    io::print[buf[0 until n] as str, "\n"];
}
```

```text expect=0
4321
```

The digits are written in reverse order. `as str` converts `slice[u8]` to `str`
without a copy.

## Bounds checks

Indexing and slicing are checked. A violation traps R001. The range `xs[xs.len..]`
is valid and empty.

A trap cannot be caught. An index that originates outside the program must be
validated:

```sigma run title="Validation of an index"
use[std::io];

func at[xs: slice[i64], i: i64] return[?i64] {
    guard[i >= 0 && i < xs.len as i64] else { return null; };
    return xs[i];
}

func main[] {
    expr xs: array[i64, 2] = [7, 8];
    io::print[at[xs[..], 1] catch[-1], " ", at[xs[..], 5] catch[-1], "\n"];
}
```

```text expect=0
8 -1
```

## Lifetime

A slice must not outlive the storage it views. The compiler rejects a slice that
leaves the scope of its storage:

```text
func bad[] return[slice[i64]] {
    expr a: array[i64, 2] = [1, 2];
    return a[..];
}

error[S012]: the returned pointer is rooted at 'a', which does not outlive this call
```

A function may return a view of a parameter. The result type names the parameter
with `from`:

```sigma run title="A result that borrows from a parameter"
use[std::io];

func first_word[s: str] return[str from s] {
    over[i = 0 until s.len] {
        if[s[i] == b' '] { return s[0 until i]; };
    };
    return s;
}

func main[] {
    io::print[first_word["hello big world"], "\n"];
}
```

```text expect=0
hello
```

The caller treats the result as a view of the argument. A copy with an
independent lifetime requires an allocation, such as `text::concat[word, ""]`.

A slice of the elements of a growable container becomes invalid when the
container reallocates. It should be created after the last insertion.

## Restrictions

- `.len` is of type `u64`. A comparison with a possibly negative `i64` requires
  `xs.len as i64`.
- `==` is not defined for slices (S004). It is defined for `str` and compares the
  contents.
- `own mut slice[T]` denotes owned storage that must be released. See
  [`own`](own.md).

> **Lowering.** A slice is a pair of an address and a length, passed in registers.
> Slicing is an address computation and a bounds check.

Reference: [Slices](../types/slices.md), [Arrays](../types/arrays.md).
