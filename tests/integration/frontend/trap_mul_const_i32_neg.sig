// x * 6 on i32 one below INT32_MIN/6 (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: i32] return[i32] { return x * 6; }
func main[] {
    io::print[f[0 - 357913942], "NOT REACHED\n"];
}
