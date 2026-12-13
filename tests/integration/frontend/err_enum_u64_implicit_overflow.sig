// An implicit value after UINT64_MAX must not wrap to zero.
// expect-error: S006
store[enum, u64] Invalid {
    Maximum = 0xFFFFFFFFFFFFFFFF;
    Overflow;
}
func main[] {}
