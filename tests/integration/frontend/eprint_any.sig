// eprint accepts a heterogeneous slice[any], writes values to stderr in
// order, and does not append a newline.
// expect-out: ok
use[std::io];

func main[] {
    expr n: i64 = 42;
    expr small: i32 = 0 - 7;
    expr unsigned: u64 = 9;
    expr u: u32 = 10;
    expr u8v: u8 = 11;
    expr ok: bool = true;
    expr c: char = 'Z';
    expr x: f64 = 2.5;
    expr s: str = "word";
    expr cs: cstr = "end";
    io::eprint[["i=", n, " small=", small, " unsigned=", unsigned,
               " u=", u, " u8=", u8v, " bool=", ok, " char=", c,
               " float=", x, " str=", s, " cstr=", cs]];
    io::println[["ok"]];
}
