// Calls with more than one argument in a condition: "with" and (A, B).
use[std::io];
pure func gcd[a: i64, b: i64] return[i64] {
    if[b == 0] { return a; };
    return gcd[b, a % b];
}
pure func clamp[x: i64, lo: i64, hi: i64] return[i64] {
    if[x < lo] { return lo; };
    if[x > hi] { return hi; };
    return x;
}
@decl "the gcd of a with b is 1 and the clamp of (a, 0, 9) is a"
func coprime_digit[a: i64, b: i64] return[i64] { return a; }
func main[] {
    io::println[[coprime_digit[3, 4]]];
    coprime_digit[4, 6];
}
