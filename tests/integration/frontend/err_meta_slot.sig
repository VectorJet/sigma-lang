// A meta-type cannot be instantiated: a field of type num is S086
// (book 1.2 rule 3).
// expect-error: S086
store bad {
    v: num;
}
func main[] {
}
