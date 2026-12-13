/*
 * examples/language/huge_widths.sig — integer widths have no ceiling (book 1.4).
 *
 * u[N] and i[N] take any positive compile-time N. u[2^1000] is an ordinary
 * type whose width is itself a 302-digit number: the compiler's bc engine
 * holds the width exactly and computes with its values exactly, so
 * constants of it fold at compile time like any others. At that width
 * nothing ever wraps: +% on two 317,000-bit values is plain addition.
 *
 * What a machine can hold at run time is a separate question. A value of
 * u[2^1000] used by running code is S039 (the width exceeds the
 * compiler's resources), naming the type; computed widths that fit, such
 * as u[2^14] below, are as real at run time as u64.
 *
 *   build/sigc examples/language/huge_widths.sig -o huge_widths && ./huge_widths
 */
use[std::io];

type Astronomical       = u[2 ^ 1000];
type SignedAstronomical = i[2 ^ 1000];

// 3^200000 has 316,993 bits; it folds exactly at compile time
const BIG: Astronomical = 3 ^ 200000;
const BIG_MOD: i64      = (BIG % 1000000007) as i64;

// wrapping addition at width 2^1000 never wraps
const TWICE: Astronomical = BIG +% BIG;
const TWICE_MOD: i64      = (TWICE % 1000000007) as i64;

// the signed family works the same way; % keeps the dividend's sign
const NEG: SignedAstronomical = 0 - 7 ^ 5000;
const NEG_MOD: i64            = (NEG % 1000000007) as i64;

// a computed width that fits a machine: 16,384-bit arithmetic at run time
func factorial[n: i64] return[u[2 ^ 14]] {
    mut f: u[2 ^ 14] = 1;
    over[k = 2 until n + 1] {
        set f = f * (k as u[2 ^ 14]);
    };
    return f;
}

func main[] {
    io::print["3^200000 mod 1e9+7, at compile time in u[2^1000]: ", BIG_MOD, "\n"];
    io::print["the same doubled with +% (no wrap at this width): ", TWICE_MOD, "\n"];
    io::print["-(7^5000) mod 1e9+7 in i[2^1000]:                 ", NEG_MOD, "\n"];
    expr f = factorial[1000];
    io::print["1000! mod 1e9+7, at run time in u[2^14]:          ", (f % 1000000007) as i64, "\n"];
    // `expr x: Astronomical = BIG;` here would be S039: no run-time form
}
