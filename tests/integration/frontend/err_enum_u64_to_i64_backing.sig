// A high-bit unsigned value does not fit a signed 64-bit enum backing type.
// expect-error: S006
const U64_MAX_VALUE: u64 = 18446744073709551615;
store[enum, i64] Invalid {
    TooLarge = U64_MAX_VALUE;
}
func main[] {}
