// deinit never releases memory that blocks still point into: with a block
// outstanding it returns the live count and changes nothing; after the block
// is freed it releases the chunks (book 5.10).
// expect-out: 24 0 ok
use[std::io];
use[std::alloc::page];
use[std::alloc::general];
func main[] {
    mut g = general::general_new[page::page_allocator[]];
    expr gp = addr[g];
    mut ga = page::page_allocator[];
    @unsafe {
        set ga = general::general_allocator[bitcast[gp, i64]];
    };
    match ga.alloc[24, 8] {
        Ok[p] => {
            io::print[gp.deinit[], " "];
            ga.free[p, 24, 8];
            io::print[gp.deinit[], " ok\n"];
        },
        Err[e] => { io::print["alloc failed\n"]; },
    };
}
