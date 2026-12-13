// x - 5 on i64 one below INT64_MIN (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: i64] return[i64] { return x - 5; }
func main[] {
    io::print[f[0 - 9223372036854775804], "NOT REACHED\n"];
}
