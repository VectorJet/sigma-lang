// A literal expression is folded only to its exact value: one that
// overflows its type is computed, and traps like any checked + (R010).
// It used to fold to a wrapped value (MIN; docs/security/AUDIT.md).
// expect-exit: 10
use[std::io];
func main[] {
    expr x: i64 = 9223372036854775807 + 1;
    io::println[[x]];
}
