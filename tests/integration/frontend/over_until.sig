// Half-open iteration (book 10.8.1): over[i = a until b] runs a..b-1, and
// zero times when a = b, so an empty slice is fine; step and reverse work
// with it, at run time and at compile time.
// expect-out: 3 | 0 | 0 3 6 | 4 3 2 1 0 | 10
use[std::io];
func total[xs: slice[i64]] return[i64] {
    mut acc: i64 = 0;
    over[i = 0 until xs.length] {
        set acc += xs[i];
    };
    return acc;
}
@comptime func tri_until[n: i64] return[i64] {
    mut acc: i64 = 0;
    over[i = 0 until n] {
        set acc += i;
    };
    return acc;
}
func main[] {
    expr arr: array[i64, 2] = [1, 2];
    io::print[total[arr], " | ", total[arr[1..0]], " | "];
    over[i = 0 until 9 step 3] {
        if[i > 0] {
            io::print[" ", i];
        } else {
            io::out[i];
        };
    };
    io::print[" | "];
    over[i = 4 until 0 - 1 reverse] {
        if[i < 4] {
            io::print[" ", i];
        } else {
            io::out[i];
        };
    };
    io::print[" | ", tri_until[5], "\n"];
}
