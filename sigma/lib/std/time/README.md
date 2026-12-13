# time

`std::time` is a hub; the implementation is `clock` (nanos, clock, now, sleep, timers). Built on std/platform/syscall.

`civil` (proleptic Gregorian dates, weekdays, Unix seconds/nanos <-> `datetime`,
UTC plus a fixed offset, no zone database) and `rfc3339` (parse / format, leap
second and fractions) are freestanding beside it: import them directly.
