// An op that breaks a store invariant stops with R011 (book 17.6).
// expect-exit: 11
store account {
    mut balance: i64;
    inv[balance >= 0];
    op withdraw[self: account, x: i64] {
        set self.balance -= x;
    }
}
func main[] {
    mut a = account[balance = 5];
    a.withdraw[9];
}
