// Bump allocators cannot release memory that blocks still point into: with a
// block outstanding, deinit/reset return the count and change nothing; once
// the block is given back they release.
// expect-out: 1 1 0 0 ok
use[std::io];
use[std::alloc::page];
use[std::alloc::arena];
use[std::alloc::fixed];
func main[] {
    mut ar = arena::arena_new[page::page_allocator[]];
    expr arp = addr[ar];
    mut al = page::page_allocator[];
    @unsafe {
        set al = arena::arena_allocator[bitcast[arp, i64]];
    };
    match al.alloc[64, 16] {
        Ok[p] => {
            io::print[arp.reset[], " ", arp.deinit[], " "];
            al.free[p, 64, 16];
            io::print[arp.reset[], " ", arp.deinit[], " ok\n"];
        },
        Err[e] => { io::print["alloc failed\n"]; },
    };
}
