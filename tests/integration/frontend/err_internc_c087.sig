// An error in internc C is reported by sigcc through Zork, at the Sigma
// file's own line and column (sigma/zork/c, #line from the driver).
// expect-error: C087
// expect-diag: int twice(int x) { return x * ; }
internc {
    int twice(int x) { return x * ; }
}
func main[] {
}
