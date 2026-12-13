// The backend range pass proves a limit-loop index is in bounds, folds the
// post-loop i == 5 edge fact, and still keeps checks for unknown slice indices.
// expect-out: 165 55 55
// expect-exit: 1
use[std::io];

func read_dynamic[xs: slice[i64], idx: u64] return[i64] {
    return xs[idx];
}

func main[] {
    expr values: array[i64, 5] = [11, 22, 33, 44, 55];
    mut i: i64 = 0;
    mut total: i64 = 0;
    limit[i < 5][i += 1] {
        set total += values[i];
    };
    io::print[total, " ", values[i - 1]];

    // The same exit-edge proof must work for unsigned induction variables.
    mut u: u64 = 0;
    limit[u < 5][u += 1] { };
    io::print[" ", values[u - 1], "\n"];

    // This separate function has no range proof for idx or xs.len.
    io::out[read_dynamic[values[..], 5]];
}
