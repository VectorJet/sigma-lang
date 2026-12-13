// libsig alloc: page and fixed-buffer allocators.
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::alloc::allocator];
use[std::alloc::page];
use[std::alloc::fixed];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func main[] {
    // page: zeroed, page-aligned, writable end to end, shrink, free
    expr pg = page::page_allocator[];
    match pg.alloc_addr[10000, 8] {
        Ok[p] => {
            check[p % 4096 == 0, "page aligned"];
            check[deref[bitcast[p, rawptr], i64] == 0, "zeroed"];
            set deref[bitcast[p + 9992, rawptr], i64] = 5;
            check[pg.resize_addr[p, 10000, 8, 4097], "shrink to 2 pages"];
            check[pg.resize_addr[p, 4097, 8, 8000], "same page count"];
            check[!pg.resize_addr[p, 8000, 8, 20000], "no grow"];
            pg.free_addr[p, 8000, 8];
        },
        Err[e] => { check[false, "page alloc"]; },
    };
    // past a page: mapped larger and trimmed to the alignment
    match pg.alloc_addr[8, 65536] {
        Ok[x] => {
            check[x % 65536 == 0, "align > page"];
            pg.free_addr[x, 8, 65536];
        },
        Err[e] => { check[false, "align > page alloc"]; },
    };

    // fixed: a 256-byte buffer carved out of a page
    match pg.alloc_addr[256, 8] {
        Ok[buf] => {
            mut f = fixed::fixed_new[buf, 256];
            expr fp = addr[f];
            expr fa = fixed::fixed_allocator[bitcast[fp, i64]];
            match fa.alloc_addr[100, 16] {
                Ok[x] => {
                    check[x % 16 == 0, "fixed align"];
                    check[x >= buf && x + 100 <= buf + 256, "inside buffer"];
                    match fa.alloc_addr[100, 8] {
                        Ok[y] => {
                            check[y >= x + 100, "disjoint"];
                            check[fa.resize_addr[y, 100, 8, 120], "grow last in place"];
                            fa.free_addr[y, 120, 8];
                            check[fp.used[] <= 112, "freed back"];
                        },
                        Err[e] => { check[false, "fixed 2"]; },
                    };
                },
                Err[e] => { check[false, "fixed 1"]; },
            };
            match fa.alloc_addr[300, 8] { Ok[x] => { check[false, "overflow"]; }, Err[e] => {}, };
            fp.reset_force[];
            match fa.alloc_addr[256, 1] { Ok[x] => { check[x == buf, "reset reuses"]; }, Err[e] => { check[false, "after reset"]; }, };
            pg.free_addr[buf, 256, 8];
        },
        Err[e] => { check[false, "buf"]; },
    };
    io::out["ok\n"];
}
