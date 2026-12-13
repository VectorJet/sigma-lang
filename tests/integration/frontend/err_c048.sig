// A program has at most one timeline (C048, book 18.3).
// expect-error: C048
func a[] {
}
timeline {
    a[];
}
timeline {
    a[];
}
