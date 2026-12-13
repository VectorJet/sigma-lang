// A tuple is immutable unless declared mut (book 2.2.2).
// expect-error: S009
func main[] {
    expr t: tuple[i64, i64] = (1, 2);
    set t[0] = 10;
}
