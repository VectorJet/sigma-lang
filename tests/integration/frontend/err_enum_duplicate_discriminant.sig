// Duplicate enum values are rejected even when variant names differ.
// expect-error: S042
store[enum] Broken {
    First = 7;
    Second = 7;
}
func main[] {}
