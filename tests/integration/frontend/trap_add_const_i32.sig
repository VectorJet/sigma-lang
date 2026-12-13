// x + 7 on i32 one past INT32_MAX (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: i32] return[i32] { return x + 7; }
func main[] {
    io::print[f[2147483641], "NOT REACHED\n"];
}
