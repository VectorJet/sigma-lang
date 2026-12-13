// Arrays: indexing, element set, len, out-of-bounds panic R001 (2.x, 6.x).
// expect-out: 0 10 20 30 40
// expect-out: 100
// expect-exit: 1
use[std::io];
func main[] {
    mut a: array[i64, 5];
    limit[i = 0][i < 5][i += 1] {
        set a[i] = i * 10;
    };
    mut s: i64 = 0;
    limit[i = 0][i < a.len][i += 1] {
        io::out[a[i]];
        if[i < 4] { io::out[" "]; };
        set s += a[i];
    };
    io::print["\n", s, "\n"];
    expr k: i64 = 5;
    io::out[a[k]];
}
