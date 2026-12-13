// A contract may call only pure functions (S080).
// expect-error: S080
func check[x: i64] return[bool] {
    return x > 0;
}
pre[check[x]]
func f[x: i64] return[i64] {
    return x;
}
func main[] {
}
