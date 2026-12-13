// Enum variants are separated by ;
// expect-error: P001
// expect-diag: expected ';' after the variant
store[enum] Color {
    Red
    Green;
}
func main[] {
}
