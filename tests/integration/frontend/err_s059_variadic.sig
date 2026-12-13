// Only foreign C functions can be variadic (S059).
// expect-error: S059
func sum_all[first: i64, ...] return[i64] {
    return first;
}
func main[] {
}
