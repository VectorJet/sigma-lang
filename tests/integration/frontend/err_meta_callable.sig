// A binding cannot be bare callable (book 1.8, 13.13).
// expect-error: S086
func id[x: i64] return[i64] {
    return x;
}
func main[] {
    expr f: callable = addr[id];
}
