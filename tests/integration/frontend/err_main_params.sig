// main takes no parameters or exactly (argc: i64, argv: rawptr[cstr]): S006.
// expect-error: S006
func main[argc: str, argv: rawptr[cstr]] return[i64] {
    return 0;
}
