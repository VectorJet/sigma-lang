# Time

`std::time` reads clocks, `std::time::civil` performs calendar arithmetic, and
`std::time::rfc3339` converts timestamps to and from text.

## Clocks

| Function | Semantics |
|---|---|
| `time::now[]` | seconds since 1970-01-01T00:00:00Z |
| `time::now_ms[]` | milliseconds since the same instant |
| `clock::nanos[]` | a monotonic clock, in nanoseconds |
| `time::sleep[ms]` | suspends the thread |

Durations should be measured with `clock::nanos[]` from `std::time::clock`. The value of
`now[]` changes when the system clock is adjusted.

```sigma run title="Measurement of a duration"
use[std::io];
use[std::time];
use[std::time::clock];

func main[] {
    expr start = clock::nanos[];
    time::sleep[20];
    expr ms = (clock::nanos[] - start) / 1000000;
    io::print[ms >= 20, "\n"];
}
```

```text expect=0
true
```

## Calendar

A `civil::datetime` has the fields `year`, `month`, `day`, `hour`, `minute`, `second`,
`nanos`, and `offset`, in seconds east of UTC.

```sigma run title="Dates and timestamps"
use[std::io];
use[std::time::civil];
use[std::time::rfc3339];
use[std::collections::text];

func main[] return[i64!_] {
    expr start = rfc3339::parse["2026-11-26T09:30:00+01:00"]?;
    expr seconds = civil::to_unix[start];
    expr later = civil::from_unix[seconds + 30 * 86400, 0];
    expr s = rfc3339::format_owned[later, 0]?;
    io::print[seconds, " ", s[..], "\n"];
    text::free[s];

    expr day = civil::days_from_civil[2026, 12, 24];
    io::print[civil::weekday[day], " ", civil::is_leap[2028], " ", civil::days_in_month[2026, 2], "\n"];
    return Ok[0];
}
```

```text expect=0
1795681800 2026-12-26T08:30:00Z
4 true 28
```

- `weekday` yields 0 for Sunday. `iso_weekday` yields 1 for Monday.
- Days are added to a day number or to a Unix time, which is then converted back.
- The second argument of `format_owned` is the number of fractional digits of the seconds.
  `rfc3339::format[dt, buf, digits]` writes to a buffer.
- The library has no time zone database. Offsets are numeric.
