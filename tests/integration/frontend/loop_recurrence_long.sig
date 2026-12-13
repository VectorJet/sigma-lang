// Long counted recurrences: trip counts above the whole-loop composition limit
// are cut into trips of a divisor (200000) or 16 with a remainder loop
// (150002, 70001); results equal the plain loop's.
// expect-out: 3672964705
// expect-out: 6152142
// expect-out: 168650
use[std::io];
func main[] {
    mut s1: u64 = 1;
    limit[i = 0][i < 200000][i += 1] { set s1 = (s1 * 1103515245 + (i as u64)) & 4294967295; };
    io::print[s1, "\n"];
    mut s2: u64 = 7;
    limit[i = 5][i < 300007][i += 2] { set s2 = (s2 * 31 + (i as u64)) & 16777215; };
    io::print[s2, "\n"];
    mut s3: u64 = 3;
    limit[i = 0][i < 70001][i += 1] { set s3 = (s3 * 5 + 11) & 1048575; };
    io::print[s3, "\n"];
}
