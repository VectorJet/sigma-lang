// C's '...' must be the last parameter (book 26.4).
// expect-error: P001
// expect-diag: must be the last parameter
foreign "C" {
    func variadic[..., value: i64] return[i32];
}
func main[] {
}
