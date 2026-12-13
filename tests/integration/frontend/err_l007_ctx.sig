// Inside an op of a store, the lexer names both.
// expect-error: L007
// expect-diag: In the operation 'get' of the store 'S'
store S {
    v: i64;
    op get[self: S] return[i64] {
        return 1x;
    }
}
func main[] {
}
