// A type error at a use names where the binding's type was fixed.
// expect-error: S007
// expect-diag: because: name is str because of line 9: mut name = "";
// expect-golden: binding_type.out
func takes_i64[x: i64] return[i64] {
    return x;
}
func main[] return[i64] {
    mut name = "";
    return takes_i64[name];
}
