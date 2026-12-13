// Slices (book 2.2.4, 6.10): inclusive ranges, open forms, views of
// arrays, slices and str, bounds-checked indexing, slices as parameters.
// expect-out: 10 6 6 7
// expect-out: 2 7 0 9 3
// expect-out: 45 27
// expect-out: ell lo
// expect-out: 0
use[std::io];
func total[xs: slice[i64]] return[i64] {
    mut acc: i64 = 0;
    mut i: u64 = 0;
    limit[i < xs.len][i += 1] {
        set acc += xs[i];
    };
    return acc;
}
func main[] {
    mut values: array[i64, 10];
    mut k: i64 = 0;
    limit[k < 10][k += 1] {
        set values[k] = k;
    };
    expr s: slice[i64] = values[:];
    expr t: slice[i64] = values[2..7];
    expr head: slice[i64] = values[..5];
    expr tail: slice[i64] = values[3..];
    io::print[
        s.len,
        " ",
        t.len,
        " ",
        head.length,
        " ",
        tail.len,
        "\n",
        t[0],
        " ",
        t[5],
        " ",
        head[0],
        " ",
        tail[6],
        " ",
    ];
    expr inner = t[1..2];
    io::print[inner[0], "\n", total[values], " ", total[t], "\n"];
    expr greeting = "hello";
    expr mid = greeting[1..3];
    io::print[mid, " "];
    expr bytes: slice[u8] = greeting;
    io::print[bytes[3..], "\n"];
    expr empty = values[5..4];
    io::print[empty.len, "\n"];
}
