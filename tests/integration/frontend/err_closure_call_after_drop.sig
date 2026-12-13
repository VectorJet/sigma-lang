// calling an owned closure after drop freed its environment is S017.
// expect-error: S017
func make[k: i64] return[own closure[] return[i64]] {
    return closure[value[k]][] return[i64] { return k; };
}
func main[] {
    expr f = make[1];
    drop[f];
    f[];
}
