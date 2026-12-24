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
