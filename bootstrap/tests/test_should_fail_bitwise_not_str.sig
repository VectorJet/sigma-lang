// Expected failure: bitwise NOT (~) requires an int operand.
// "~x" with x[str] must be rejected by the semantic pass (E004).
// expect-error: 1 error[S004]

use[std.io];

declare func[bad(x[str])] return[int] {
    return ~x;
}

declare func[main]() return[void] {
    halt;
}
