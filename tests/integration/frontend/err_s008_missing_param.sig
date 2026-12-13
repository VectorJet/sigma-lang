// A missing argument is named from the parameter it would fill (book 23.14).
// expect-error: S008
// expect-diag: 'area' also needs a signed 64-bit integer for 'h'.
func area[w: i64, h: i64] return[i64] {
    return w * h;
}
func main[] return[i64] {
    return area[2];
}
