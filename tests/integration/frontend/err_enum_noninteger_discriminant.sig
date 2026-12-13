// Enum discriminants are integers, not floating point values.
// expect-error: S006
store[enum] Broken {
    First = 1.5;
}
func main[] {}
