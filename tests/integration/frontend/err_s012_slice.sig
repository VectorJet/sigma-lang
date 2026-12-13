// A slice of a local array cannot be returned either (S012): the view is
// rooted at the array, even when it passes through another binding.
// expect-error: S012
func window[] return[slice[i64]] {
    mut buf: array[i64, 8];
    expr part = buf[2..5];
    return part;
}
func main[] {
    expr w = window[];
}
