// The compile-time operation budget is per module, not per evaluation
// (book 21.3): each constant below takes about 600 operations, so either
// alone fits a budget of 1000, but the two together exceed it.
// flags: -Z cte-ops=1000
// expect-error: S053
func down[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    return 1 + down[n - 1];
}
const A: i64 = down[200];
const B: i64 = down[200];
func main[] return[i64] {
    return A + B - 400;
}
