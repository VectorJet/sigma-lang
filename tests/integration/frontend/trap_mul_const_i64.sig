// x * 6 on i64 one past INT64_MAX/6 (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: i64] return[i64] { return x * 6; }
func main[] {
    io::print[f[1537228672809129302], "NOT REACHED\n"];
}
