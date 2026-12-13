// Contracts (book 17.2, 17.3) in runtime-checked mode: pre and post
// conditions hold, so the program runs to completion.
// expect-out: 7 3 9
use[std::io];
pre[x >= 0]
pre[x <= 100]
post[result >= 0]
func clamp_sq[x: i64] return[i64] {
    return x / 3 + 1;
}
post[result > 0]
func abs1[x: i64] return[i64] {
    if[x < 0] {
        return 0 - x;
    };
    return x;
}
func main[] {
    io::print[clamp_sq[18], " ", abs1[-3], " ", abs1[9], "\n"];
}
