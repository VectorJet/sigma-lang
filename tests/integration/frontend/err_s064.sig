// A closure that borrows a local cannot be returned (S064).
// expect-error: S064
func counter[] return[closure[] return[i64]] {
    mut n: i64 = 0;
    return closure[borrow[n]][] return[i64] { return n; };
}
func main[] {
    expr c = counter[];
}
