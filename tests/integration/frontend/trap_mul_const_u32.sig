// x * 6 on u32 one past UINT32_MAX/6 (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: u32] return[u32] { return x * 6; }
func main[] {
    io::print[f[715827883], "NOT REACHED\n"];
}
