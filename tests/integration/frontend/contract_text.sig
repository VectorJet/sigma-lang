// A runtime contract failure (book 23.10) is R011 with the contract's
// text: "Contract violated: pre[n > 0]" on stderr, exit status 11.
// expect-out: start
// expect-exit: 11
use[std::io];
pre[n > 0]
func half[n: i64] return[i64] { return n / 2; }
func main[] return[i64] {
    io::println[["start"]];
    mut k: i64 = 0;
    return half[k];
}
