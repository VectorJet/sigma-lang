// The signed MIN / -1 does not fit its type: R010, as an overflowing *
// (book 6.3). arm64 and rv64 return MIN, amd64 faults; sigc checks
// (docs/security/AUDIT.md).
// expect-out: -4611686018427387904
// expect-exit: 10
use[std::io];
mut M: i64 = 0;
mut D: i64 = 0;
func main[] {
    set M = (0 - 4611686018427387904) - 4611686018427387904;
    set D = 0 - 1;
    io::println[[M / 2]];
    io::println[[M / D]];
}
