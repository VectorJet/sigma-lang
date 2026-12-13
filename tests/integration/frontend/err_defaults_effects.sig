// Under defaults[effects] an undeclared function is pure: I/O is S054.
// expect-error: S054
use[std::io];
defaults[effects];
func loud[x: i64] {
    io::out[x];
}
effect[io] func main[] {
    loud[1];
}
