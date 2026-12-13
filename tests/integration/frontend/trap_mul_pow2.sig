// x * 2^20 on i64 one past the bound (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: i64] return[i64] { return x * 1048576; }
func main[] {
    io::print[f[8796093022208], "NOT REACHED\n"];
}
