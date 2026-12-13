// Store invariants on a generic store hold for each instance (book 16.2,
// 17.6): construction and ops are checked per type set.
// expect-out: 3 x 1.5
use[std::io];
store tagged[T, U] {
    mut value: T;
    mut extra: U;
    mut count: i64;
    inv[count >= 0];
    op bump[self: tagged[T, U]] {
        set self.count += 1;
    }
}
func main[] {
    mut a = tagged[i64, str][value = 7, extra = "x", count = 2];
    a.bump[];
    expr b = tagged[str, f64][value = "y", extra = 1.5, count = 0];
    io::print[a.count, " ", a.extra, " ", b.extra, "\n"];
}
