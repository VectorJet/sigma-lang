// Indices the compiler proves in range need no check (book 6.10, 17.11,
// 27.5.1): over loops bounded by a length or a constant, and indices a
// precondition covers.
// expect-out: 6 6 3 2
use[std::io];
pre[i < xs.len]
func at[xs: slice[i64], i: u64] return[i64] {
    return xs[i];
}
func main[] {
    expr xs: array[i64, 3] = [1, 2, 3];
    mut t: i64 = 0;
    over[i = 0 until 3] {
        set t += xs[i];
    };
    io::print[t, " "];
    expr sl: slice[i64] = xs;
    mut u: i64 = 0;
    over[j = 0 until sl.len] {
        set u += sl[j];
    };
    io::print[u, " ", at[sl, 2], " ", xs[1], "\n"];
}
