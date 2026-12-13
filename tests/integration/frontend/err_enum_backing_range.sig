// Explicit discriminants must fit the declared ABI backing type.
// expect-error: S006
store[enum, u8] Broken {
    First = 256;
}
func main[] {}
