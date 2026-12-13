// Calls through an interface check its contracts (book 17.13): R011.
// expect-exit: 11
interface sink {
    pre[n >= 0]
    op put[self: sink, n: i64] return[i64];
}
store[sink] counter {
    seen: i64;
    op put[self: counter, n: i64] return[i64] {
        return self.seen + n;
    }
}
func main[] return[i64] {
    expr c = counter[seen = 1];
    mut v: i64 = 0 - 2;
    return c.put[v];
}
