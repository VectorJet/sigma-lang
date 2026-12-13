// A spawned closure cannot borrow (book 5.13): S021.
// expect-error: S021
use[std::thread];
func main[] {
    mut n: i64 = 1;
    expr t = thread::spawn[closure[borrow[n]][] {
        set n = 2;
    }];
    thread::join[t];
}
