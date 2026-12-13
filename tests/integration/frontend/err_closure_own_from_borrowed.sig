// an own closure must come from a literal, a move or an own result:
// returning a borrowed parameter as own would let two holders free it.
// expect-error: S020
func keep[g: closure[] return[i64]] return[own closure[] return[i64]] {
    return g;
}
func main[] {
    expr k: i64 = 3;
    expr p = keep[closure[value[k]][] return[i64] { return k; }];
    drop[p];
}
