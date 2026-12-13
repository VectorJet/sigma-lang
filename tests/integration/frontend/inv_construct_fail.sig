// An instance literal that breaks a store invariant stops with R011
// (book 17.6: construction is checked too).
// expect-exit: 11
store account {
    mut balance: i64;
    inv[balance >= 0];
}
func main[] {
    mut v: i64 = 0 - 3;
    mut a = account[balance = v];
}
// batch: no (a root-only feature: compiled on its own, not in the run batch)
