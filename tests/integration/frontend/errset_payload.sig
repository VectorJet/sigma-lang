// errset variants are tags (book 23.4.1); a payload is a syntax error
// that points at store[enum] instead.
// expect-error: P001
errset LispError { Unbound[s: str]; }
func main[] {
}
