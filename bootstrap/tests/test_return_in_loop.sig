// Positive test: return inside a loop body exits the function immediately
// Tests that 'return <expr>' inside a limit loop correctly jumps to the
// function epilogue, not the loop's done label. The function should return
// on the first iteration (i=0) rather than completing the loop.
// expect-out-raw: 0

use[std.io];

declare func[find_first()] return[int] {
    limit[i = 0][i < 10][i += 1] {
        return i;
    };
    return -1;
}

declare func[main]() return[void] {
    expr[y] = find_first[];
    op io.out[int][y];
}
