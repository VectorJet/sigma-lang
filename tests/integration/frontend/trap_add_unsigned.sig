// unsigned add must still trap R010 after the overflow test is fused into flags.
// expect-exit: 10
use[std::io];
func f[x: u64, y: u64] return[u64] { return x + y; }
func main[] {
    io::print[f[18446744073709551615, 1], "NOT REACHED\n"];
}
