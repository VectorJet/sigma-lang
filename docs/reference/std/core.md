# Core utilities

The modules of `std::core` do not allocate and do not depend on the operating system.

## `std::core::option`

| Function | Semantics |
|---|---|
| `option::is_some[x]`, `option::is_none[x]` | tests for presence |
| `option::unwrap_or[x, default]` | the value, or `default`; equivalent to `x catch[default]` |
| `option::unwrap[x]` | the value; terminates the program if there is none |

## `std::core::result`

| Function | Semantics |
|---|---|
| `result::is_ok[r]`, `result::is_err[r]` | tests the variant |
| `result::unwrap_or[r, default]` | the value, or `default` |
| `result::map[r, f]` | applies the closure `f` to the value and leaves an error unchanged |

```sigma run title="Optionals and results"
use[std::io];
use[std::core::option];
use[std::core::result];
use[std::core::strings];

func main[] {
    expr none: ?i64 = null;
    io::print[option::is_some[none], " ", option::unwrap_or[none, 3], "\n"];
    expr r = strings::parse_i64["21"];
    io::print[result::is_ok[r], " ", result::unwrap_or[r, 0] * 2, "\n"];
}
```

```text expect=0
false 3
true 42
```

## `std::core::order`

`order::min[a, b]`, `order::max[a, b]`, and `order::clamp[x, low, high]` are defined for
every numeric type.

## `std::core::sort`

The functions sort a mutable slice in place and do not allocate memory.

| Function | Result |
|---|---|
| `sort[s]` | numbers in ascending order; NaN values follow all others |
| `sort_by[s, less]` | the order defined by `less[a, b]`, which states whether `a` precedes `b` |
| `sort_stable_by[s, spare, less]` | as `sort_by`; elements that compare equal retain their order |
| `is_sorted[s]`, `is_sorted_by[s, less]` | whether the elements are in order |

```sigma run title="Sorting"
use[std::io];
use[std::core::sort];

store Book { title: str; year: i64; }

func main[] {
    mut xs = [40, 10, 30, 20];
    sort::sort[xs[..]];
    io::print[xs[0], " ", xs[1], " ", xs[2], " ", xs[3], "\n"];

    mut books = [Book[title = "B", year = 1984], Book[title = "A", year = 1949]];
    sort::sort_by[books[..], closure[][a: Book, b: Book] return[bool] { return a.year < b.year; }];
    io::print[books[0].title, " ", books[1].title, "\n"];
}
```

```text expect=0
10 20 30 40
A B
```

- The number of comparisons is proportional to `n log n` for every input.
- `sort` and `sort_by` may exchange elements that compare equal.
- `spare` holds at least half as many elements as `s`. With a shorter `spare` the result is
  the same, and the time is quadratic.
- `less` must define a strict order. Otherwise the resulting contents of the slice are
  unspecified.
- A vector is sorted with `vector_sort[T][v]`, for numbers, or `vector_sort_by[T][v, less]`,
  both from `std::collections::vector`.

## `std::core::math`

| Group | Names |
|---|---|
| constants | `PI`, `TAU`, `E`, `EPSILON`, `MAX`, `MIN_POSITIVE` |
| rounding | `floor`, `ceil`, `round`, `trunc`, `fract` |
| powers and logarithms | `sqrt`, `pow`, `exp`, `log` (natural) |
| trigonometry, in radians | `sin`, `cos`, `tan` |
| sign and interpolation | `abs`, `sign`, `copysign`, `rem`, `lerp` |
| classification | `is_nan`, `is_inf`, `is_finite`, `approx_eq[a, b, tolerance]` |

```sigma run title="Order and math"
use[std::io];
use[std::core::order];
use[std::core::math];

func main[] {
    io::print[order::clamp[12, 0, 10], " ", order::min[2.5, 1.5], "\n"];
    io::print[math::sqrt[2.0], " ", math::floor[-2.5], " ", math::sin[math::PI / 2.0], "\n"];
    io::print[math::approx_eq[0.1 + 0.2, 0.3, 1e-9], "\n"];
}
```

```text expect=0
10 1.5
1.414214 -3.0 1.0
true
```

Computed floating-point values should be compared with `approx_eq`, since `==` requires
an exact match.

## Related modules

`std::core::integers`, `std::core::bytes`, `std::core::endian`, `std::core::slices`, and
`std::core::memory` contain bit operations, byte order conversions, and operations on
slices.
