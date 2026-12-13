# Arrays

`array[T, N]` is `N` values of `T`, stored inline, contiguous, and in
row-major order. The length is part of the type.

## Syntax

```text
array-type := "array" "[" T "," expr { "," expr } "]"
literal    := "[" expr { "," expr } "]" | "[" "]" | "[" literal { "," literal } "]"
index      := expr "[" expr { "," expr } "]"
length     := "len" "[" expr "]" | expr "." "len" | expr "." "length"
```

## Rules

- `N` is a compile-time integer. It may be zero. A rank of two or more gives
  a multidimensional array; the rightmost dimension varies fastest.
- `a[i]` reads one element. `a[i, j]` is `a[i][j]`. Indexing is bounds-checked
  with R001; an out-of-range index terminates the process.
- `len[a]` is the first dimension. `.len` and `.length` are the same value.
  For a multidimensional array, `a[i]` is the row, an array of lower rank.
- An array value is copied on assignment and on argument passing. It is not
  a pointer and it does not alias another array.
- A literal must match the declared type exactly, including length. `[]` is
  the zero-length literal.
- Elements of a `mut` array are writable with `set a[i] = v`. An array must
  be `mut` for a `mut slice` view of it to exist.
- Local arrays are uninitialized until written. A static (`expr`) array is
  zero-initialized.

## Example

```sigma run title="Two-dimensional arrays"
use[std::io];

func main[] {
    mut m: array[i64, 2, 2] = [[1, 2], [3, 4]];
    io::print[m[1, 0], " ", len[m], " ", m[0, 1], "\n"];
}
```

```text expect=0
3 2 2
```

A loop fills and reads an array:

```sigma run title="Filling and summing an array"
use[std::io];

func main[] {
    mut xs: array[i64, 4];
    over[i = 0 until 4] {
        set xs[i] = i * i;
    };
    mut sum: i64 = 0;
    over[i = 0 until len[xs]] {
        set sum += xs[i];
    };
    io::print[sum, "\n"];
}
```

```text expect=0
14
```

> **Lowering.** An array is inline storage: `[T x N]` in sigIL. Passing an
> array by value copies `N * sizeof(T)` bytes. A constant index into a
> constant array folds to a field address; a runtime index emits `chk bounds`
> and `elem`.
