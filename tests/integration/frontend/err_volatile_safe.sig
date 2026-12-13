// volatile access needs unsafe (book 5.15)
// expect-error: S006
func main[] {
    mut r: u32 = 0;
    expr p = addr[r];
    volatile_store[p, 1];
}
