// A region op that could release memory takes self as inout or own
// (book 5.12): a by-value self is S022.
// expect-error: S022
store[region] arena {
    mut used: i64;
    op reset[self: arena] {
    }
}
func main[] {
}
