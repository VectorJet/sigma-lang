// R011 names the contract (book 23.10).
// expect-stderr: error[R011]: Contract violated: pre[n > 0]
// expect-stderr: contract.sig:6:
// expect-exit: 11
use[std::io];
pre[n > 0]
func half[n: i64] return[i64] { return n / 2; }
func main[] return[i64] {
    io::println[["start"]];
    mut k: i64 = 0;
    return half[k];
}
