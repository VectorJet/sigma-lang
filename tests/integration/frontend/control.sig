// if/elif/else, limit, over, break, match, implicit return (ch. 10).
// expect-out: 0 2 4 6 8
// expect-out: 10 9 8
// expect-out: small mid big
// expect-out: 120
use[std::io];
func fact[n: i64] return[i64] {
    if[n <= 1] { return 1; };
    n * fact[n - 1]
}
func size_word[v: i64] return[str] {
    return match v { 0..9 => "small", 10..99 => "mid", _ => "big" };
}
func main[] {
    limit[i = 0][i < 100][i += 2] {
        if[i > 8] { break; };
        io::out[i];
        if[i < 8] { io::out[" "]; };
    };
    io::out["\n"];
    over[j = 10 to 8 reverse] {
        io::out[j];
        if[j != 8] { io::out[" "]; };
    };
    io::print["\n", size_word[3], " ", size_word[42], " ", size_word[500], "\n", fact[5], "\n"];
}
