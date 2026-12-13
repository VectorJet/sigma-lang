// x + 6 on u32 one past UINT32_MAX (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: u32] return[u32] { return x + 6; }
func main[] {
    io::print[f[4294967290], "NOT REACHED\n"];
}
