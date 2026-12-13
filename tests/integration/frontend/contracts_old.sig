// old[] in postconditions (book 17.7), pure helpers in contracts (17.9),
// effect levels (17.9.1), and unsafe contract_off (17.4).
// expect-out: 12 9 6 -3
use[std::io];
pure func positive[x: i64] return[bool] {
    return x > 0;
}
store counter {
    mut value: i64;
    pre[positive[x]]
    post[self.value == old[self.value] + x]
    op increment[self: counter, x: i64] {
        set self.value += x;
    }
}
pure func sq[x: i64] return[i64] {
    mut r: i64 = x;
    set r *= x;
    return r;
}
readonly func twice_sq[x: i64] return[i64] {
    return sq[x] + sq[x] - sq[x];
}
@unsafe contract_off
pre[x > 0]
func neg[x: i64] return[i64] {
    return 0 - x;
}
func main[] {
    mut c = counter[value = 5];
    c.increment[7];
    io::print[c.value, " ", twice_sq[3], " ", sq[2] + 2, " "];
    @unsafe { io::out[neg[3]]; };
    io::out["\n"];
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
