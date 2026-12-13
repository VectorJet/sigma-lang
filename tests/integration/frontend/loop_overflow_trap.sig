// Checks that ranges cannot prove safe still fire inside counted loops.
// expect-exit: 10
use[std::io];
func main[] {
    mut x: u64 = 1;
    limit[i = 0][i < 70][i += 1] { set x = x * 2; };
    io::print["NOT REACHED\n"];
}
