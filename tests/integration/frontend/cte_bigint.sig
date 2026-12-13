// Compile-time integers are exact at any width (book 21.1): intermediate
// values far past 64 bits, two's-complement bitwise operators on
// negatives, arithmetic shifts, wrapping operators, and the range check
// when a value lands in its typed slot.
// expect-out: 383 109361473 3 -1 -6 4
// expect-out: 211455
use[std::io];
func fact[n: i64] return[i64] {
    if[n <= 1] {
        return 1;
    };
    return n * fact[n - 1];
}
func big_fact_mod[n: i64, m: i64] return[i64] {
    return (fact_wide[n] % (m as u128)) as i64;
}
func fact_wide[n: i64] return[u128] {
    if[n <= 1] {
        return 1;
    };
    return (n as u128) * fact_wide[n - 1];
}
const A: i64 = (2 ^ 100 + 7) % 1000;
const B: i64 = big_fact_mod[30, 1000000007];
const C: i64 = (0 - 5) & 3;
const D: i64 = (0 - 1) >> 3;
const E: i64 = ~5;
const W: u8 = @comptime {
    expr x: u8 = 250;
    return x +% 10;
};
const MAX128: u128 = 2 ^ 128 - 1;
func main[] {
    io::print[A, " ", B, " ", C, " ", D, " ", E, " ", W, "\n", (MAX128 % 1000000) as u64, "\n"];
}
