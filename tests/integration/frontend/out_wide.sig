// io::out of integers wider than 64 bits (book 2.2.5) and of complex
// values (book 1.4, as a+bi).
// expect-out: 170141183460469231731687303715884105728
// expect-out: 1606938044258990275541962092341162602522202993782792835301376
// expect-out: -12345678901234567890123
// expect-out: -170141183460469231731687303715884105728
// expect-out: 1.5-2.0i 3.0+0.25i
use[std::io];
func main[] {
    mut a: u128 = 1;
    set a = a << 127;
    io::print[a, "\n"];
    mut b: u256 = 1;
    set b = b << 200;
    io::print[b, "\n"];
    expr c: i128 = 0 - 12345678901234567890123;
    io::print[c, "\n"];
    expr m: i128 = 0 - 170141183460469231731687303715884105727 - 1;
    io::print[m, "\n", complex[re = 1.5, im = 0.0 - 2.0], " ", complex[re = 3.0, im = 0.25], "\n"];
}
