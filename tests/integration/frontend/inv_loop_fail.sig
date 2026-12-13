// A loop invariant that stops holding traps with R011 (book 17.8).
// expect-exit: 11
func main[] {
    mut i: i64 = 0;
    limit[i < 10][i += 1]
    inv[i < 5]
    {
    };
}
