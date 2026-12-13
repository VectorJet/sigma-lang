// An implicit enum value must fit the declared u8 backing type.
// expect-error: S006
store[enum, u8] Invalid {
    Maximum = 255;
    Overflow;
}
func main[] {}
