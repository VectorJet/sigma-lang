// 1..5 is a range, not a malformed float (book 28.7).
// expect-out: 4
use[std::io];
func main[] return[i64] {
    mut n: i64 = 0;
    over[i = 1 until 5] {
        set n += 1;
    };
    expr s = "abcdef";
    expr t = s[1..4];
    io::print[n, "\n"];
    return 0;
}
