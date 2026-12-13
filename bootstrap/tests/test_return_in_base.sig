// Positive test: return inside a base body exits the function immediately
// Tests that 'return <expr>' inside a base statement correctly jumps to the
// function epilogue rather than falling through after the base body.
// With x=0, base[x -> 0] matches, returns 42 immediately.
// If return didn't exit the function, it would return 0 (from the fallthrough).
// expect-out-raw: 42

use[std.io];

declare func[test(x[int])] return[int] {
    base[x -> 0] {
        return 42;
    };
    return 0;
}

declare func[main]() return[void] {
    expr[y] = test[0];
    op io.out[int][y];
}
