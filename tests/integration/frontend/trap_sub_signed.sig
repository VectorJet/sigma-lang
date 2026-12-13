// signed sub must still trap R010 after the overflow test is fused into flags.
// expect-exit: 10
use[std::io];
func f[x: i64, y: i64] return[i64] { return x - y; }
func main[] {
    io::print[f[0 - 9223372036854775807 - 1, 1], "NOT REACHED\n"];
}
