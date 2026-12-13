// `mut expr name = v;` (the old spelling) is P001; the fix drops expr.
// expect-error: P001
// expect-diag: try:  mut name = "";
func main[] {
    mut expr name = "";
}
