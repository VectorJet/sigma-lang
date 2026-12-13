// An interface value holds a pointer: a scoped one may not escape into a
// parameter that is not noescape (book 5.9, 17.13). S015.
// expect-error: S015
interface sink {
    op put[self: sink, n: i64] return[i64];
}
store[sink] counter {
    seen: i64;
    op put[self: counter, n: i64] return[i64] {
        return n;
    }
}
func keep[s: sink] return[i64] {
    return s.put[1];
}
func main[] {
    mut c = counter[seen = 1];
    keep[addr[c]];
}
