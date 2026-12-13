// value[...] of a pointer-bearing local shares memory across threads
// (book 5.13): S021.
// expect-error: S021
use[std::thread];
func main[] {
    mut n: i64 = 1;
    expr p = addr[n];
    expr t = thread::spawn[closure[value[p]][] {
        expr q = p;
    }];
    thread::join[t];
}
