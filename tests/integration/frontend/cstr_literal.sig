// c"..." is a cstr literal (book 4.6): NUL-terminated, escapes decoded,
// typed cstr with nothing asking for one; it still converts to str.
// expect-out: tab	in 5
// expect-out: 3 a b c
use[std::io];
foreign "c" {
    func strlen[s: cstr] return[i64];
}
#[unsafe_ffi]
func main[] {
    expr p = c"tab\tin";
    expr s: str = p;
    @unsafe {
        io::print[s, " ", strlen[c"hello"], "\n"];
    };
    expr t: str = c"a b c";
    io::print[t.len - 2, " ", t, "\n"];
}
