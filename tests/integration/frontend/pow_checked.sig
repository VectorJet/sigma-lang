// ^ is checked like * (book 6.3): 3 ^ 39 fits i64, 3 ^ 40 is R010; a
// narrower type is checked against its own range (docs/security/AUDIT.md).
// expect-out: 4052555153018976267 1073741824 1
// expect-exit: 10
use[std::io];
mut B: i64 = 3;
mut E: i64 = 39;
mut T: i32 = 2;
mut F: i32 = 30;
func main[] {
    io::println[[B ^ E, " ", T ^ F, " ", 1 ^ 4294967296]];
    set E = 40;
    io::println[[B ^ E]];
}
