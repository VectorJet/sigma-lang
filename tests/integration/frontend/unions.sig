// Anonymous unions (book 12): construction by assignment, match on the
// variant type (with snapshot bindings), .tag, as, widening, T | null.
// expect-out: int 42
// expect-out: str hi
// expect-out: tag 1
// expect-out: 41
// expect-out: none
// expect-out: some 7
// expect-out: wide 5
use[std::io];
func show[u: i64 | str] {
    match u {
        i64 => { io::print["int ", u]; },
        str[s] => { io::print["str ", s]; },
    };
    io::out["\n"];
}
func opt[x: i64 | null] {
    match x {
        null => io::out["none\n"],
        i64[v] => { io::print["some ", v, "\n"]; },
    };
}
func main[] {
    mut u: union[i64, str] = 42;
    show[u];
    set u = "hi";
    show[u];
    io::print["tag ", u.tag, "\n"];
    set u = 41;
    io::print[u as i64, "\n"];
    opt[null];
    opt[7];
    expr small: i64 | bool = 5;
    expr wide: i64 | bool | str = small;
    match wide {
        i64[w] => { io::print["wide ", w, "\n"]; },
        _ => io::out["other\n"],
    };
}
