// Code that doubles itself each step (acc + acc) is charged to the
// compile-time budget node by node, and stops at S053 long before memory
// runs out (book 21.3; docs/security/AUDIT.md).
// expect-error: S053
@comptime func dbl[n: i64] return[expr] {
    mut acc = @ast { 1 };
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        set acc = @ast { acc + acc };
    };
    return acc;
}
func main[] {
    expr x: i64 = dbl[40];
}
