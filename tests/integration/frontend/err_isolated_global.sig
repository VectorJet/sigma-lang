// Isolated code may not touch mutable globals (book 5.13, 17.9.1): S054.
// expect-error: S054
use[std::thread];
mut hits: i64 = 0;
func main[] {
    expr t = thread::spawn[closure[][] {
        set hits += 1;
    }];
    thread::join[t];
}
