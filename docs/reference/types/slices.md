# Slices

A slice is a pointer and a length: `{ ptr(T), i64 }`. It views storage owned
by an array, a store field, or an allocation. It never owns storage.

Detailed description: [`slice` and `until`](../concepts/slice.md).

## Syntax

```text
slice-type := "slice" "[" T "]" | "mut" "slice" "[" T "]"
slice      := expr "[" [ expr ] ( ".." | "until" ) [ expr ] "]"
            | expr "[" ":" "]"
```

## Rules

- `xs[:]` views every element. `xs[a..b]` includes both ends.
  `xs[a until b]` excludes `b`. `xs[..b]` and `xs[a..]` are the open forms.
- Slicing copies nothing. The result holds the same address plus a length.
- `slice[T]` is read-only. `mut slice[T]` allows `set s[i] = v`, and requires
  the source storage to be `mut`.
- Indexing a slice is bounds-checked (R001). `.len` and `.length` give the
  element count.
- A slice parameter is `noescape`: the callee may not keep it after it
  returns. `inout` marks a parameter the callee may change.
- `str` converts to `slice[u8]` with `as`, and back, with no copy. Both are
  a pointer and a length.
- A slice dies when its owner is lent `inout` and the owner may reallocate
  (S018). The compiler tracks the view itself
  rather than its address.
- `rawslice[T]` is `ptr[T]`: no length and no bounds check.

## Example

```sigma run title="Slicing an array"
use[std::io];

func main[] {
    mut values: array[i64, 10];
    over[i = 0 until 10] {
        set values[i] = i;
    };
    expr t: slice[i64] = values[2..7];
    expr head: slice[i64] = values[..4];
    io::print[t.len, " ", t[0], " ", t[5], " ", head.length, "\n"];
}
```

```text expect=0
6 2 7 5
```

A slice is the normal way to pass a sequence without copying it:

```sigma run title="Passing slices to functions"
use[std::io];

func total[xs: slice[i64]] return[i64] {
    mut acc: i64 = 0;
    over[i = 0 until len[xs]] {
        set acc += xs[i];
    };
    return acc;
}

func main[] {
    expr xs: array[i64, 4] = [1, 2, 3, 4];
    io::print[total[xs], " ", total[xs[1..]], "\n"];
}
```

```text expect=0
10 9
```

> **Lowering.** A slice is the two-word aggregate `{ ptr(T), i64 }` from
> sigIL, passed by value. A slice index emits `chk bounds` before the load.
> Creating a slice is `elem` plus the length; it allocates nothing.

## Writing through a slice

A `mut slice[T]` parameter writes the caller's storage. The caller lends a
`mut` array:

```sigma run
use[std::io];

func fill[s: mut slice[i64]] {
    over[i = 0 until s.len] {
        set s[i] = (i as i64) + 1;
    };
}

func sum[s: slice[i64]] return[i64] {
    mut t: i64 = 0;
    over[i = 0 until s.len] {
        set t += s[i];
    };
    return t;
}

func main[] {
    mut a: array[i64, 4];
    fill[a[..]];
    io::print[sum[a[..]], "\n"];
}
```

```text expect=0
10
```

- The array is `mut`, so `a[..]` may be a `mut slice`. A `mut` array is
  required even when the slice is not written.
- A read-only `slice[T]` parameter accepts a `mut slice` implicitly; the
  reverse is an error.
- `fill[a[..]]` and `sum[a[..]]` view the same storage. No copy is made.
- `s.len` is an `i64`; `i as i64` widens the loop index.

## Half-open ranges

`x[0 until n]` is the first `n` elements, and it works for `n = 0`:

```sigma run
use[std::io];

func firstn[xs: slice[i64], n: i64] return[i64] {
    expr h = xs[0 until n];
    mut s: i64 = 0;
    over[i = 0 until h.len] {
        set s += h[i];
    };
    return s;
}

func main[] {
    expr values: array[i64, 10] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
    io::print[
        values[2 until 7].len,
        " ",
        values[10 until 10].len,
        " ",
        firstn[values[..], 0],
        " ",
        firstn[values[..], 4],
        "\n",
    ];
}
```

```text expect=0
5 0 0 10
```

- `until` excludes the end; `..` includes it. `values[10 until 10]` is empty
  and does not trap.
- `firstn[values[..], 4]` sums 1 through 4.
- A slice of a `str` is still a `str`: `txt[0 until 5]` keeps the type.

## Bounds traps

A slice or index past the end traps R001 at run time. The process exits with
status 1 after the output already written.

```sigma run
use[std::io];

func pick[xs: slice[i64], n: u64] return[i64] {
    expr part = xs[..n];
    return part[0];
}

func main[] return[i64] {
    expr values: array[i64, 4] = [1, 2, 3, 4];
    io::out["before\n"];
    return pick[values, 7];
}
```

```text expect=1
before
```

- `xs[..7]` builds a slice whose length is 7 from an array of 4. The check
  is on the slice operation, so the trap happens before `part[0]`.
- A constant index that is out of range is caught by the checker, not at run
  time. A runtime index uses the trap.
- A trap is not catchable. Use `guard` or an explicit check when a program
  must handle a bad length.
