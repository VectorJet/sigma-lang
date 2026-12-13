// only the owner may free a closure's environment: a plain closure
// parameter is borrowed, so drop rejects it.
// expect-error: S020
func run[g: closure[] return[i64]] return[i64] {
    expr r = g[];
    drop[g];
    return r;
}
func main[] {
    expr k: i64 = 2;
    run[closure[value[k]][] return[i64] { return k; }];
}
