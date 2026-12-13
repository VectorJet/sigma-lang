// An implicit discriminant cannot increment past the largest i64 value.
// expect-error: S006
store[enum] Broken {
    Last = 9223372036854775807;
    Overflow;
}
func main[] {}
