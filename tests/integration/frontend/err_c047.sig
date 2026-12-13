// A top-level statement outside a mixed-mode module is C047 (book 18.2.2).
// expect-error: C047
mode[classic];
mut n: i64 = 0;
set n = 1;
func main[] {
}
