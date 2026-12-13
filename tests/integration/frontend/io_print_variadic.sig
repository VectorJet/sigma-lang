// io::print takes any number of printable values and writes each with
// io::out, in order; io::print[str] keeps working.
// expect-out: n=42 f=2.5 ok=true c=x s=hi
// expect-out: done
use[std::io];
func main[] {
    expr n: i64 = 42;
    expr f: f64 = 2.5;
    io::print["n=", n, " f=", f, " ok=", true, " c=", 'x', " s=", "hi", "\n", "done\n"];
}
