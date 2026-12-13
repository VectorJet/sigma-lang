// A zork handler declares op handle (book 23.9).
// expect-error: S006
zork handler Quiet {
    op ignore[self: Quiet, e: Error] {
    }
}
func main[] {
}
