// A foreign signature must use C-mappable types (S059).
// expect-error: S059
foreign "C" {
    func takes_view[xs: slice[i64]] return[i64];
}
func main[] {
}
