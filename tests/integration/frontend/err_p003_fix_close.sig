// An unclosed bracket's fix names the closer.
// expect-error: P003
// expect-diag: fix:  Add the ']' that closes it.
func main[] {
    main[
