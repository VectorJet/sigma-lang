// libsig alloc: the general-purpose allocator over the page allocator.
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::alloc::allocator];
use[std::alloc::page];
use[std::alloc::general];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func main[] {
    mut g = general::general_new[page::page_allocator[]];
    expr gp = addr[g];
    expr ga = general::general_allocator[bitcast[gp, i64]];

    // sizes across every class: aligned, writable, non-overlapping
    mut ptrs: array[i64, 64];
    mut lens: array[i64, 64];
    mut i: i64 = 0;
    limit[i < 64][i += 1] {
        expr n = 1 + (i * 37) % 2000;
        set lens[i] = n;
        match ga.alloc_addr[n, 8] {
            Ok[p] => {
                check[p % 8 == 0, "align 8"];
                set ptrs[i] = p;
                mut k: i64 = 0;
                limit[k < n][k += 1] {
                    set deref[bitcast[p + k, rawptr], u8] = (i + 1) as u8;
                };
            },
            Err[e] => { check[false, "alloc"]; },
        };
    };
    set i = 0;
    limit[i < 64][i += 1] {
        mut k: i64 = 0;
        limit[k < lens[i]][k += 1] {
            check[deref[bitcast[ptrs[i] + k, rawptr], u8] == ((i + 1) as u8), "pattern intact"];
        };
    };
    check[gp.leaked[] > 0, "live counted"];

    // alignment beyond the size
    match ga.alloc_addr[1, 512] { Ok[p] => { check[p % 512 == 0, "align 512"]; ga.free_addr[p, 1, 512]; }, Err[e] => { check[false, "a512"]; }, };

    // freed small blocks are reused
    match ga.alloc_addr[40, 8] {
        Ok[p] => {
            ga.free_addr[p, 40, 8];
            match ga.alloc_addr[40, 8] { Ok[q] => { check[q == p, "reuse"]; ga.free_addr[q, 40, 8]; }, Err[e] => { check[false, "re"]; }, };
        },
        Err[e] => { check[false, "reuse alloc"]; },
    };

    // resize within a class, across classes
    match ga.alloc_addr[20, 8] {
        Ok[p] => {
            check[ga.resize_addr[p, 20, 8, 32], "same class (32)"];
            check[!ga.resize_addr[p, 32, 8, 33], "different class"];
            ga.free_addr[p, 32, 8];
        },
        Err[e] => { check[false, "rs"]; },
    };

    // large blocks go to the parent; realloc grows across the boundary
    match ga.alloc_addr[100000, 16] {
        Ok[p] => { set deref[bitcast[p + 99992, rawptr], i64] = 3; ga.free_addr[p, 100000, 16]; },
        Err[e] => { check[false, "large"]; },
    };
    match ga.alloc_addr[16, 8] {
        Ok[p] => {
            set deref[bitcast[p, rawptr], i64] = 77;
            match ga.realloc_addr[p, 16, 8, 5000] {
                Ok[q] => { check[deref[bitcast[q, rawptr], i64] == 77, "realloc copy"]; ga.free_addr[q, 5000, 8]; },
                Err[e] => { check[false, "realloc"]; },
            };
        },
        Err[e] => { check[false, "ra"]; },
    };

    // free everything: nothing leaks; one block left over is reported
    set i = 0;
    limit[i < 64][i += 1] {
        ga.free_addr[ptrs[i], lens[i], 8];
    };
    check[gp.leaked[] == 0, "no leak"];
    ga.alloc_addr[24, 8];
    check[gp.deinit_force[] == 24, "deinit reports leak"];
    check[gp.leaked[] == 0, "clean after deinit"];
    io::out["ok\n"];
}
