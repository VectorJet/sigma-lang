// With two variants left, the binding is still the whole union.
// expect-error: S006
// expect-diag: i64 | str | null
func get[] return[i64 | str | null] {
    return 4;
}
func main[] return[i64] {
    match get[] {
        null => return 0,
        v => return v,
    };
}
