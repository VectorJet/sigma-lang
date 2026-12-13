// Integer division is checked on every target (book 6.3): a zero divisor
// is R009. Hardware disagrees (amd64 faults, arm64 and rv64 give 0), so
// sigc never leaves it to the instruction (docs/security/AUDIT.md).
// expect-out: 3 1
// expect-exit: 9
use[std::io];
mut N: u32 = 7;
mut Z: u32 = 0;
func main[] {
    mut d: u32 = 2;
    io::println[[N / d, " ", N % (d + 1)]];
    io::println[[N / Z]];
}
