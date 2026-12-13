// Runtime int<N> arithmetic past 4096 bits (book 29.14, 30.10): sigil
// multiplies by truncated Karatsuba (u5000 splits into unequal halves) and
// divides by Knuth D; results reduced mod 1e9+7, checked against Python.
// expect-out: 765599127 -207043858 286851838
use[std::io];
mut P: array[u64, 6] = [15970126346341786989, 15806332507635138087, 14410929494797389965, 18446744073709551615, 9223372036854775808, 3503074255122127410];
func main[] {
    expr x: u5000 = ((P[0] as u5000) << 0) | ((P[1] as u5000) << 1000) | ((P[2] as u5000) << 2500) | ((P[3] as u5000) << 4900);
    expr y: u5000 = ((P[4] as u5000) << 0) | ((P[5] as u5000) << 1700) | ((P[3] as u5000) << 3000) | ((P[0] as u5000) << 4000);
    expr a: i8192 = (((P[0] as u8192) << 0) | ((P[3] as u8192) << 4000) | ((P[4] as u8192) << 8100)) as i8192;
    expr b: i8192 = (((P[1] as u8192) << 0) | ((P[2] as u8192) << 6000) | ((P[3] as u8192) << 7000)) as i8192;
    expr ua: u8192 = ((P[0] as u8192) << 0) | ((P[3] as u8192) << 4000) | ((P[4] as u8192) << 8100);
    expr ub: u8192 = (((P[1] as u8192) << 0) | ((P[2] as u8192) << 6000) | ((P[3] as u8192) << 7000)) >> 3000;
    io::print[(x *% y) % 1000000007, " ", ((0 - a) *% b) % 1000000007, " ", (ua / ub) % 1000000007, "\n"];
}
