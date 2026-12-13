// Test: dot access where the base is neither a known store nor an instance
// variable must fail with error[E028] — no such store/object.
// expect-error: 1 error[C028]

use[std.io];

declare func[main()] return[void] {
    expr[x] = qword[nonexistent.field];
}
