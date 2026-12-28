// A u128 with every high bit set comes back the same when its low bits are
// sign-extended; it does not fit a signed type all the same (R013).
// expect-out: 9223372036854775807
// expect-exit: 13
use[std::io];

func to_i64[x: u128] return[i64] { return x as i64; }

func main[] {
    io::print[to_i64[9223372036854775807], "\n"];
    expr zero: u128 = 0;
    io::out[to_i64[zero -% 1]];
}
