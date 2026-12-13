// any as T with the wrong type id panics (book 3.3.10: R003).
// expect-exit: 3
func main[] return[i64] {
    expr n: i64 = 5;
    expr a: any = n;
    expr s = a as str;
    return 0;
}
