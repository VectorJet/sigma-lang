// A pointer binding has no zero value; reading it before every path
// assigns it is S023 (book 5.14).
// expect-error: S023
func main[] {
    mut x: i64 = 1;
    mut p: ptr[i64];
    if[x > 0] {
        set p = addr[x];
    };
    expr v = deref[p];
}
