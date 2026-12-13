// any <= T is not allowed without as (book 3.3.10).
// expect-error: S005
func main[] {
    expr n: i64 = 5;
    expr a: any = n;
    expr m: i64 = a;
}
