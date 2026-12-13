// A postcondition that fails at run time stops with R011.
// expect-exit: 11
post[result >= 0]
func neg[x: i64] return[i64] {
    return 0 - x;
}
func main[] return[i64] {
    return neg[5];
}
