// store[Iface] must provide every interface op (book 17.13): S050.
// expect-error: S050
interface sink {
    op put[self: sink, n: i64] return[i64];
}
store[sink] counter {
    seen: i64;
}
func main[] {
}
