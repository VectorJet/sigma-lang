// An any of a local carries the local's provenance (book 5.5): S012.
// expect-error: S012
func leak[] return[any] {
    expr n: i64 = 5;
    expr a: any = n;
    return a;
}
func main[] {
    expr b = leak[];
}
