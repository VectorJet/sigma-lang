// C structs by value (book 26.4, 26.5): ldiv returns { quot, rem } and
// inet_ntoa takes a one-field struct; store layout matches C's.
// expect-out: 14 2
// expect-out: 127.0.0.1
use[std::io];
store ldiv_t {
    quot: i64;
    rem: i64;
}
store in_addr {
    s_addr: u32;
}
foreign "C" {
    func ldiv[numer: i64, denom: i64] return[ldiv_t];
    func inet_ntoa[a: in_addr] return[cstr];
}
#[unsafe_ffi]
func main[] {
    expr r = ldiv[100, 7];
    io::print[r.quot, " ", r.rem, "\n"];
    expr lo = in_addr[s_addr = 16777343];
    io::print[inet_ntoa[lo], "\n"];
}
