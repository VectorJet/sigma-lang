// io::in reads one value from stdin into a place and answers whether it
// parsed; io::scan reads several, left to right. Integers of any width,
// floats (with an exponent), bool, and UTF-8 char; end of input answers false.
// stdin: -42 200 3.25e2 true é
// stdin: 1 2 3
// stdin:   4 x
// expect-out: got=true a=-42 b=200 f=325.0 ok=true c=é
// expect-out: sum=10
// expect-out: bad=false
use[std::io];
func main[] {
    mut a: i64 = 0;
    mut b: u8 = 0;
    mut f: f64 = 0.0;
    mut ok: bool = false;
    mut c: char = 'x';
    expr got = io::scan[a, b, f, ok, c];
    io::print["got=", got, " a=", a, " b=", b, " f=", f, " ok=", ok, " c=", c, "\n"];
    mut n: i64 = 0;
    mut sum: i64 = 0;
    limit[io::in[n]] { set sum += n; };
    io::print["sum=", sum, "\n", "bad=", io::in[n], "\n"];
}
