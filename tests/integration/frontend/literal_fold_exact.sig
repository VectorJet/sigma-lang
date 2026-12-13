// Literal expressions that fit are folded or computed exactly, including
// u64 values past 2^63 and the i64 minimum written as 0 - 2^63.
// expect-out: 9223372036854775809 9223372036854775807 5 -9223372036854775808 4052555153018976267
use[std::io];
func main[] {
    expr a: u64 = 9223372036854775808 + 1;
    expr b: u64 = 18446744073709551615 / 2;
    expr c: u64 = 18446744073709551615 % 10;
    expr d: i64 = 0 - 9223372036854775808;
    expr e: i64 = 3 ^ 39;
    io::println[[a, " ", b, " ", c, " ", d, " ", e]];
}
