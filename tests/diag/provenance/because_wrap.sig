// A long provenance line wraps under the diagnostic gutter.
// expect-error: S007
// expect-errors: 1
// expect-golden: because_wrap.out
func takes_i64[x: i64] return[i64] {
    return x;
}
func main[] return[i64] {
    mut a_binding_name_long_enough_to_wrap_the_because_row = "a string initializer that also takes space";
    return takes_i64[a_binding_name_long_enough_to_wrap_the_because_row];
}
