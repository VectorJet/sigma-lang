// Store invariants hold across ops (book 17.6) and loop invariants hold on
// entry and after each iteration (17.8).
// expect-out: 70 10
use[std::io];
store account {
    mut balance: i64;
    inv[balance >= 0];
    op deposit[self: account, x: i64] {
        set self.balance += x;
    }
    op withdraw[self: account, x: i64] {
        set self.balance -= x;
    }
}
func main[] {
    mut a = account[balance = 50];
    a.deposit[40];
    a.withdraw[20];
    io::print[a.balance, " "];
    mut n: i64 = 10;
    mut i: i64 = 0;
    limit[i < n][i += 1]
    inv[0 <= i]
    inv[i <= n]
    {
    };
    io::print[i, "\n"];
}
