// Only a store that declares store[Iface] converts to Iface (book 17.13):
// having matching ops is not enough. S005.
// expect-error: S005
interface sink {
    op put[self: sink, n: i64] return[i64];
}
store lookalike {
    seen: i64;
    op put[self: lookalike, n: i64] return[i64] {
        return n;
    }
}
func main[] {
    mut l = lookalike[seen = 1];
    expr s: sink = addr[l];
}
