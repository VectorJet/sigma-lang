// io::println[slice[any]] (book 25.5.2): values of any printable type, in
// order, then a newline; each element is an any (type id + address).
// expect-out: n=42 x=2.5 ok=true c=Z s=word u=7 len=4
use[std::io];
func main[] {
    expr n: i64 = 42;
    expr x: f64 = 2.5;
    expr ok: bool = true;
    expr c: char = 'Z';
    expr s: str = "word";
    expr u: u8 = 7;
    // s.len is an rvalue member: boxing it in an any must read its value,
    // not the address of s's first field
    io::println[["n=", n, " x=", x, " ok=", ok, " c=", c, " s=", s, " u=", u, " len=", s.len]];
}
