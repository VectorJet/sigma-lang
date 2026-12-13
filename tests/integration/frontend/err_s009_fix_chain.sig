// A fix with prerequisites is one chain of steps, and a name said again in a
// later step becomes "it" (book 23.14).
// expect-error: S009
// expect-diag: then 'f' can write into it.
func f[d: mut slice[u8]] { }
func main[] {
    mut r: array[u8, 4];
    expr b: array[u8, 4] = r;
    f[b[..]];
}
