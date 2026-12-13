// drop moves an owned closure: dropping it again is a use after move.
// expect-error: S017
func make[k: i64] return[own closure[] return[i64]] {
    return closure[value[k]][] return[i64] { return k; };
}
func main[] {
    expr f = make[1];
    drop[f];
    drop[f];
}
