// x[a until b] is a half-open slice (book 6.10): length b - a, empty when
// a = b, so "the first n" works for n = 0.
// expect-out: 5 0 0 10 print|
use[std::io];
func firstn[xs: slice[i64], n: i64] return[i64] {
    mut s: i64 = 0;
    expr h = xs[0 until n];
    over[i = 0 until h.len] {
        set s += h[i];
    };
    return s;
}
func main[] {
    expr values: array[i64, 10] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10];
    expr t = values[2 until 7];
    io::print[t.len, " "];
    expr e = values[10 until 10];
    io::print[e.len, " ", firstn[values[..], 0], " ", firstn[values[..], 4], " "];
    expr txt: str = "print x";
    io::print[txt[0 until 5], "|\n"];
}
