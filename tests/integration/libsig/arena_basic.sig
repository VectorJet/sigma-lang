// libsig alloc: the allocator interface and the arena (std::alloc).
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::alloc::heap];
use[std::alloc::allocator];
use[std::alloc::arena];
use[std::alloc::page];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func main[] {
    expr root_al = page::page_allocator[];
    mut a = arena::arena_new[root_al];
    expr ap = addr[a];
    expr al = arena::arena_allocator[bitcast[ap, i64]];

    // alignment and distinctness
    expr p = al.alloc_addr[24, 16];
    expr q = al.alloc_addr[8, 8];
    match p {
        Ok[x] => {
            check[x % 16 == 0, "align 16"];
            match q {
                Ok[y] => {
                    check[y % 8 == 0, "align 8"];
                    check[y >= x + 24, "disjoint"];
                    set deref[bitcast[x, rawptr], i64] = 7;
                    set deref[bitcast[y, rawptr], i64] = 9;
                    check[deref[bitcast[x, rawptr], i64] == 7, "x kept"];
                    // y is the last allocation: grows in place, then frees back
                    check[al.resize_addr[y, 8, 8, 64], "grow last"];
                    check[!al.resize_addr[x, 24, 16, 64], "no grow non-last"];
                    al.free_addr[y, 64, 8];
                },
                Err[e] => { check[false, "alloc q"]; },
            };
        },
        Err[e] => { check[false, "alloc p"]; },
    };

    // bad requests fail
    match al.alloc_addr[0, 8] { Ok[x] => { check[false, "zero len"]; }, Err[e] => {}, };
    match al.alloc_addr[8, 3] { Ok[x] => { check[false, "bad align"]; }, Err[e] => {}, };

    // many allocations across chunk boundaries, and one bigger than a chunk
    mut i: i64 = 0;
    limit[i < 2000][i += 1] {
        match al.alloc_addr[100, 8] {
            Ok[x] => { set deref[bitcast[x, rawptr], i64] = i; },
            Err[e] => { check[false, "many"]; },
        };
    };
    match al.alloc_addr[100000, 16] {
        Ok[x] => { set deref[bitcast[x + 99992, rawptr], i64] = 1; },
        Err[e] => { check[false, "big"]; },
    };

    // realloc moves and copies
    match al.alloc_addr[16, 8] {
        Ok[x] => {
            set deref[bitcast[x, rawptr], i64] = 42;
            match al.realloc_addr[x, 16, 8, 100000] {
                Ok[y] => { check[deref[bitcast[y, rawptr], i64] == 42, "realloc copy"]; },
                Err[e] => { check[false, "realloc"]; },
            };
        },
        Err[e] => { check[false, "alloc r"]; },
    };

    // reset keeps working; deinit returns everything
    ap.reset_force[];
    match al.alloc_addr[64, 8] { Ok[x] => {}, Err[e] => { check[false, "after reset"]; }, };
    ap.deinit_force[];
    match al.alloc_addr[64, 8] { Ok[x] => {}, Err[e] => { check[false, "after deinit"]; }, };
    ap.deinit_force[];
    io::out["ok\n"];
}
