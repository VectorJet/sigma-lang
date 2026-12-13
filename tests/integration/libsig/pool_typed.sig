// Typed pool items: create returns an owned item, destroy consumes it, and a
// pointer that is not one of the pool's items is ignored instead of corrupting
// the free list.
// expect-out: 2 0 ok
use[std::io];
use[std::alloc::page];
use[std::alloc::pool];
func main[] {
    mut pl = pool::pool_new[page::page_allocator[], 16, 8];
    expr pp = addr[pl];
    expr pg = page::page_allocator[];
    match pp.create[] {
        Ok[a] => {
            match pp.create[] {
                Ok[b] => {
                    io::print[pp.count[], " "];
                    // a block from a different allocator is not this pool's item: ignored
                    match pg.alloc[4096, 16] {
                        Ok[other] => {
                            pp.destroy[other];
                        },
                        Err[e] => {},
                    };
                    pp.destroy[a];
                    pp.destroy[b];
                    io::print[pp.count[], " ok\n"];
                },
                Err[e] => {},
            };
        },
        Err[e] => {},
    };
}
