@build[opt = O2]
// book 24.19: a file's own @build[...] line sets its options
// expect-out: 45
func main[] {
    mut s: i64 = 0;
    mut i: i64 = 0;
    limit[i < 10][i += 1] { set s += i; };
    io::print[s, "\n"];
}
