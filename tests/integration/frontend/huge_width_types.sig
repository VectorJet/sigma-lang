// Integer widths past i64 are ordinary types (book 1.4): the compiler
// keeps u[2^1000], u[2^999] and i[2^1000 + 7] exactly, and their constants
// fold at compile time; +% at such a width never wraps.
// expect-out: 344211606 2 -1
use[std::io];
const A: u[2^1000] = 2 ^ 999 + 1;
const B: u[2^999] = 2 ^ 998;
const C: i[2^1000 + 7] = 0 - 1;
const RA: i64 = (A % 1000000007) as i64;
const RB: i64 = ((A +% A) / (B * 2)) as i64;
const RC: i64 = C as i64;
func main[] {
    io::print[RA, " ", RB, " ", RC, "\n"];
}
