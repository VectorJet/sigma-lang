// An integer literal where a float is wanted is that number, also in a constant
// and above what an i64 holds; the nearest float when there is none for it.
// expect-out: 5.0 -3.0 7.0 6.0 2.5
// expect-out: 4890909195324358656 4890909195324358656 4895412794951729152
// expect-out: 4895412794951729152 4845873199050653696 -4332462841530417152
use[std::io];

const A: f64 = 5;
const B: f64 = -3;
const C: f32 = 7;
const D: f64 = 5 / 2;
const E: f64 = 18446744073709551616;

func bits[x: f64] return[i64] { @unsafe { return bitcast[x, i64]; }; }

func main[] {
    io::print[A, " ", B, " ", C, " ", A + 1, " ", D, "\n"];
    io::print[bits[9223372036854775807], " ", bits[9223372036854775808], " ", bits[18446744073709551615], "\n"];
    io::print[bits[E], " ", bits[9007199254740993], " ", bits[-9223372036854775808], "\n"];
}
