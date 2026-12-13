// Positive test: return inside a pred arm body exits the function immediately
// Tests that 'return <expr>' inside a pred arm correctly jumps to the
// function epilogue. With x=0, is_zero is true, pred arm matches, returns 42.
// If return didn't exit the function, it would fall through to return 0 instead.
// expect-out-raw: 42

use[std.io];

declare func[test(x[int])] return[int] {
    expr[is_zero] = x == 0;
    is_zero -> {
        return 42;
    };
    return 0;
}

declare func[main]() return[void] {
    expr[y] = test[0];
    op io.out[int][y];
}
