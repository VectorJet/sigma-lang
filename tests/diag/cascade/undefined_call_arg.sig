// One mistake: the call argument is undefined. The argument check must not add
// a second error.
// expect-error: C020
// expect-errors: 1
func f[x: i64] return[i64] {
    return x;
}
func main[] return[i64] {
    return f[missing];
}
