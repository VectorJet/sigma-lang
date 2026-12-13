// A bound of any meta-type family is checked at instantiation (S050).
// expect-error: S050
func call_it[T: callable][f: T] {
}
func main[] {
    call_it[42];
}
