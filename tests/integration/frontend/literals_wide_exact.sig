// An integer literal is exact in a type wider than 64 bits: from 2^63 on, where
// an i64 ends, in every radix, and down to the least value of the type.
// expect-out: 9223372036854775808 18446744073709551615 18446744073709551616
// expect-out: 9223372036854775808 18446744073709551615 18446744073709551616
// expect-out: 9223372036854775813 9223372036854775809 true
// expect-out: -9223372036854775808 -18446744073709551616 -170141183460469231731687303715884105728
// expect-out: 18446744073709551615
use[std::io];

const TOP: u128 = 9223372036854775813;

func more[x: i128] return[i128] { return x + 9223372036854775808; }

func main[] {
    expr a: i128 = 9223372036854775808;
    expr b: u65  = 0xffff_ffff_ffff_ffff;
    expr c: i100 = 18446744073709551616;
    io::print[a, " ", b, " ", c, "\n"];
    expr d: u128 = 0b1000000000000000000000000000000000000000000000000000000000000000;
    expr f: i200 = 0o1777777777777777777777;
    expr g: i128 = 0o2_000_000_000_000_000_000_000;
    io::print[d, " ", f, " ", g, "\n"];
    io::print[TOP, " ", more[1], " ", a < 9223372036854775809, "\n"];
    expr h: i128 = -9223372036854775808;
    expr i: i65  = -18446744073709551616;
    expr j: i128 = -170141183460469231731687303715884105728;
    io::print[h, " ", i, " ", j, "\n"];
    expr k: u64 = 0o1777777777777777777777;
    io::print[k, "\n"];
}
