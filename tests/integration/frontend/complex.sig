// complex (book 1.4, 5.x, 7.5): an f64 pair in the num family. Built with
// complex[re = .., im = ..] or `as complex`; + - * / and unary minus;
// == and !=; `as f64` / `as i64` keep the real part (W019).
// expect-out: 4.0 6.0 | -2.0 -2.0 | -5.0 10.0 | 0.44 0.08
// expect-out: -1.0 -2.0 | true false | 3.0 0.0 | 7 3.0 | num 16
use[std::io];
func show[z: complex] {
    io::print[z.re, " ", z.im];
}
func scale[x: num, y: num] return[num] {
    return x * y;
}
func main[] {
    expr a = complex[re = 1.0, im = 2.0];
    expr b = complex[re = 3.0, im = 4.0];
    show[a + b];
    io::print[" | "];
    show[a - b];
    io::print[" | "];
    show[a * b];
    io::print[" | "];
    show[a / b];
    io::print["\n"];
    show[0.0 as complex - a + a - a];
    io::print[" | ", a == complex[re = 1.0, im = 2.0], " ", a != complex[re = 1.0, im = 2.0], " | "];
    show[3 as complex];
    io::print[" | "];
    expr p = scale[a, b];
    io::print[(p as i64) + 12, " ", b as f64, " | ", @typeInfo[complex].family, " ", sizeof(complex), "\n"];
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
