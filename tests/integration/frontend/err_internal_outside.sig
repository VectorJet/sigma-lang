// An internal member of the standard library is invisible to user code
// (C040, book 18.7); -C internals opens it.
// expect-error: C040
use[std::sync::atomic];
func main[] {
    expr x = atomic::load64[0];
}
