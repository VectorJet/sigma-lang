// A @placeholder nothing fills is S106 (book 22.16).
// expect-error: S106
@placeholder func later[] return[i64];
func main[] return[i64] {
    return later[];
}
