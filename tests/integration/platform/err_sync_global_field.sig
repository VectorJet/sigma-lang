// A sync global is reachable only through its operations: its field is
// private, so reaching into it directly is C040.
// expect-error: C040
use[std::sync::atomic];
mut hits = atomic::atomic_i64_new[0];
func main[] {
    expr x = hits.v;
}
