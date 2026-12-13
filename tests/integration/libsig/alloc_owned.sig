// The allocator's typed interface: alloc returns an owned block, free
// consumes it (provenance and ownership instead of an integer address).
// expect-out: ok
use[std::io];
use[std::alloc::page];
func main[] {
    expr a = page::page_allocator[];
    match a.alloc[64, 16] {
        Ok[p] => { a.free[p, 64, 16]; io::print["ok\n"]; },
        Err[e] => { io::print["failed\n"]; },
    };
}
