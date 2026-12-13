// x * 6 on u64 one past UINT64_MAX/6 (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: u64] return[u64] { return x * 6; }
func main[] {
    io::print[f[3074457345618258603], "NOT REACHED\n"];
}
