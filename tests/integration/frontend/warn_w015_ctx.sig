// A typed deref warning says where it is.
// expect-warn: W015
// expect-diag: In the return value in the function 'main'
// expect-exit: 2
func main[] return[i64] {
    expr x: i64 = 2;
    expr p = addr[x];
    @unsafe {
        return deref[p, i64];
    };
}
