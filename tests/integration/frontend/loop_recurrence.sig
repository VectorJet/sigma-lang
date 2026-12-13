// Range analysis drops provably safe overflow checks and linear-recurrence
// unrolling composes loop steps (sigil ranges/linrec); results must equal the
// plain loop's (trip counts that do and do not divide the unroll factor).
// expect-out: 535837
// expect-out: 3132737743
// expect-out: 56369
// expect-out: 9527226
// expect-out: 88
use[std::io];
func main[] {
    mut s1: u64 = 0;
    limit[i = 0][i < 1003][i += 1] { set s1 = (s1 * 7 + (i as u64)) & 1048575; };
    io::print[s1, "\n"];
    mut s2: u64 = 5;
    limit[i = 3][i < 2000][i += 3] { set s2 = (s2 * 1664525 + (i as u64) + (i as u64)) & 4294967295; };
    io::print[s2, "\n"];
    mut s3: u64 = 1;
    limit[i = 0][i < 40][i += 1] { set s3 = (s3 * 3 + 1) & 65535; };
    io::print[s3, "\n"];
    mut s4: u64 = 9;
    mut q: u64 = 12345;
    limit[a = 0][a < 5][a += 1] {
        limit[i = 0][i < 997][i += 1] { set s4 = (s4 * 69069 + q + (i as u64) + (a as u64)) & 16777215; };
    };
    io::print[s4, "\n"];
    mut s5: u64 = 2;
    limit[i = 0][i < 100][i += 1] { set s5 = (s5 + (i as u64) * 1) & 255; };
    io::print[s5, "\n"];
}
