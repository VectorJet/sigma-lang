// `let` is not Sigma; Zork shows the expr spelling.
// expect-error: P001
// expect-diag: Replace 'let' with 'mut'
func main[] {
    let x = 1;
}
