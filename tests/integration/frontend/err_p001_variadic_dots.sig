// The variadic marker is exactly three dots.
// expect-error: P001
// expect-diag: exactly three dots
foreign "C" {
    func printf[format: cstr, ....] return[i32];
}
func main[] {
}
