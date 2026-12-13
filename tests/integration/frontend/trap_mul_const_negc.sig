// x * -3 on i64 one past the bound (-O2 range-compare form of the overflow test must still trap R010)
// expect-exit: 10
use[std::io];
func f[x: i64] return[i64] { return x * (0 - 3); }
func main[] {
    io::print[f[3074457345618258603], "NOT REACHED\n"];
}
