// A generator whose code calls itself again is reported once it nests past
// the limit (256), not followed until sigc's stack overflows (book 22.15;
// docs/security/AUDIT.md).
// expect-error: S053
@comptime func boom[n: i64] return[expr] {
    return @ast { boom[n] };
}
func main[] {
    expr x: i64 = boom[1];
}
