// destroy consumes the item: destroying it twice is a use after move (S017).
// expect-error: S017
use[std::alloc::page];
use[std::alloc::pool];
func main[] {
    mut pl = pool::pool_new[page::page_allocator[], 16, 8];
    expr pp = addr[pl];
    match pp.create[] {
        Ok[a] => {
            pp.destroy[a];
            pp.destroy[a];
        },
        Err[e] => {},
    };
}
