// freeing the owned block twice is a use after move (S017).
// expect-error: S017
use[std::alloc::page];
func main[] {
    expr a = page::page_allocator[];
    match a.alloc[64, 16] {
        Ok[p] => { a.free[p, 64, 16]; a.free[p, 64, 16]; },
        Err[e] => {},
    };
}
