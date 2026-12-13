// Isolated code calls only isolated or pure functions (book 5.13): S054.
// expect-error: S054
use[std::thread];
func helper[] {
}
func main[] {
    expr t = thread::spawn[closure[][] {
        helper[];
    }];
    thread::join[t];
}
