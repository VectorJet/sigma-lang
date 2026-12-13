// The C FFI (book ch. 26): foreign blocks and #[foreign("C")], a C
// variadic, a str passed as { data, len }, an exported function, and
// #[unsafe_ffi] on the caller. The program links the C library.
// expect-out: printf 42 sigma
// expect-out: via write
// expect-out: 5 7 12
use[std::io];
foreign "C" {
    func strlen[s: cstr] return[u64];
    func printf[format: cstr, ...] return[i32];
    func fflush[stream: rawptr] return[i32];
    func write[fd: i32, s: str] return[i64];
}
#[foreign("C")]
func labs[x: i64] return[i64];
export func twice[x: i64] return[i64] {
    return x * 2;
}
#[unsafe_ffi]
func main[] {
    expr name: cstr = "sigma";
    printf["printf %d %s\n", 42, name];
    fflush[null];
    write[1, "via write\n"];
    io::print[strlen[name], " ", labs[0 - 7], " ", twice[6], "\n"];
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
