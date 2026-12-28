// What counts for an i64 is the value of the whole literal expression; in
// hexadecimal, octal and binary a literal may be the bits of a negative one.
// expect-out: -9223372036854775808 -9223372036854775808 9223372036854775807 -9223372036854775807
// expect-out: -1 -1 -9223372036854775808
use[std::io];

const LEAST: i64 = 0 - 9223372036854775808;

func main[] {
    expr a: i64 = -9223372036854775808;
    expr b: i64 = 9223372036854775808 - 1;
    expr c: i64 = 1 - 9_223_372_036_854_775_808;
    expr d: i64 = 0xffff_ffff_ffff_ffff;
    expr f: i64 = 0o1777777777777777777777;
    expr g: i64 = 0b1000000000000000000000000000000000000000000000000000000000000000;
    io::print[LEAST, " ", a, " ", b, " ", c, "\n", d, " ", f, " ", g, "\n"];
}
