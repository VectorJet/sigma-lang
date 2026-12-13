// 0 - x on i64 MIN (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: i64] return[i64] { return 0 - x; }
func main[] {
    io::print[f[0 - 9223372036854775807 - 1], "NOT REACHED\n"];
}
