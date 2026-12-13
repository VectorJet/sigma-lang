// Discriminants must be integer constants, not runtime expressions.
// expect-error: S006
func runtime_value[] return[i64] { return 7; }
store[enum] Broken {
    First = runtime_value[];
}
func main[] {}
