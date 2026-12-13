// A negative discriminant does not fit an unsigned 64-bit backing type.
// expect-error: S005
store[enum, u64] Invalid {
    Negative = 0 - 1;
}
func main[] {}
