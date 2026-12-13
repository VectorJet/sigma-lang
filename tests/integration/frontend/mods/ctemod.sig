// Constants computed at compile time by a function that is not pure, so its
// body is not in the interface: the interface carries the values instead.
func down[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    return 1 + down[n - 1];
}
const DEPTH: i64 = down[30];
const NEG: i64 = 0 - down[4];
const RATIO: f64 = 1.5 * 2.0;
const NAME: str = "ctemod";
