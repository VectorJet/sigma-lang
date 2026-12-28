// A u64 with its top bit set does not fit an i64 (R013), nor does a sum whose
// terms are small enough by themselves.
// expect-out: 9223372036854775807
// expect-exit: 13
use[std::io];

func sum[a: u64, b: u64] return[i64] { return ((a >> 1) + (b >> 1)) as i64; }

func main[] {
    io::print[sum[18446744073709551615, 0], "\n"];
    expr none = sum[18446744073709551615, 18446744073709551615];
    io::print[none, "\n"];
}
