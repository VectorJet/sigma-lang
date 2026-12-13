// A function type needs its parameter group and return clause (book 6).
// expect-error: P001
// expect-diag: parameter types of the function type
func main[] {
    expr f: func = addr[main];
}
