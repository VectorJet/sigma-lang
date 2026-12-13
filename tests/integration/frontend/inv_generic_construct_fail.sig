// An instance literal of a generic store that breaks its invariant stops
// with R011 (book 17.6: construction is checked too, per instance).
// expect-exit: 11
store box[T] {
    mut value: T;
    mut n: i64;
    inv[n >= 0];
}
func main[] {
    mut v: i64 = 0 - 3;
    mut b = box[i64][value = 7, n = v];
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
