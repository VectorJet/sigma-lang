// u8 against a char literal is S004 (book 3.3.2: u8 -> char is never
// implicit); the message points at b'+'.
// expect-error: S004
func plus[text: str, i: i64] return[bool] {
    return text[i] == '+';
}
func main[] {
}
