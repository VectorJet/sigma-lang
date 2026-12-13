// libsig alloc: the pool and slab allocators.
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::alloc::allocator];
use[std::alloc::page];
use[std::alloc::general];
use[std::alloc::pool];
use[std::alloc::slab];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func main[] {
    // parent: general over page, so leaks and returned memory are visible
    mut g = general::general_new[page::page_allocator[]];
    expr gp = addr[g];
    expr ga = general::general_allocator[bitcast[gp, i64]];

    // ---- pool: 24-byte items aligned to 16 ----
    mut pl = pool::pool_new[ga, 24, 16];
    expr pp = addr[pl];
    mut items: array[i64, 300];
    mut i: i64 = 0;
    limit[i < 300][i += 1] {
        match pp.create_addr[] {
            Ok[p] => {
                check[p % 16 == 0, "pool align"];
                set items[i] = p;
                set deref[bitcast[p, rawptr], i64] = i;
                set deref[bitcast[p + 16, rawptr], i64] = i * 3;
            },
            Err[e] => { check[false, "pool create"]; },
        };
    };
    check[pp.count[] == 300, "pool count"];
    set i = 0;
    limit[i < 300][i += 1] {
        check[deref[bitcast[items[i], rawptr], i64] == i, "pool item intact"];
        check[deref[bitcast[items[i] + 16, rawptr], i64] == i * 3, "pool item tail intact"];
        mut j: i64 = 0;
        limit[j < i][j += 1] {
            check[items[j] != items[i], "pool distinct"];
        };
    };
    // destroyed items are reused (LIFO)
    pp.destroy_addr[items[7]];
    pp.destroy_addr[items[8]];
    match pp.create_addr[] { Ok[p] => { check[p == items[8], "pool reuse 8"]; }, Err[e] => { check[false, "pr"]; }, };
    match pp.create_addr[] { Ok[p] => { check[p == items[7], "pool reuse 7"]; }, Err[e] => { check[false, "pr2"]; }, };
    // as an allocator: too big / too aligned fail
    expr pa = pool::pool_allocator[bitcast[pp, i64]];
    match pa.alloc_addr[25, 8] { Ok[x] => { check[false, "pool too big"]; }, Err[e] => {}, };
    match pa.alloc_addr[8, 32] { Ok[x] => { check[false, "pool too aligned"]; }, Err[e] => {}, };
    match pa.alloc_addr[24, 16] {
        Ok[x] => { check[pp.count[] == 301, "pool alloc counted"]; pa.free_addr[x, 24, 16]; },
        Err[e] => { check[false, "pool alloc"]; },
    };
    check[pp.deinit_force[] == 300, "pool deinit reports leak"];

    // ---- slab: 64-byte objects, memory returns to the parent ----
    mut sl = slab::slab_new[ga, 64, 8];
    expr sp = addr[sl];
    expr sa = slab::slab_allocator[bitcast[sp, i64]];
    mut objs: array[i64, 500];
    set i = 0;
    limit[i < 500][i += 1] {
        match sa.alloc_addr[64, 8] {
            Ok[p] => {
                check[p % 8 == 0, "slab align"];
                set objs[i] = p;
                set deref[bitcast[p + 8, rawptr], i64] = i;
                set deref[bitcast[p + 56, rawptr], i64] = ~i;
            },
            Err[e] => { check[false, "slab alloc"]; },
        };
    };
    check[sp.count[] == 500, "slab count"];
    check[sp.slabs[] >= 8, "slab spans many slabs"];
    set i = 0;
    limit[i < 500][i += 1] {
        check[deref[bitcast[objs[i] + 8, rawptr], i64] == i, "slab intact"];
        check[deref[bitcast[objs[i] + 56, rawptr], i64] == ~i, "slab tail intact"];
        mut j: i64 = 0;
        limit[j < i][j += 1] {
            check[objs[j] != objs[i], "slab distinct"];
        };
    };
    // free the even ones, then allocate again: no new slab needed
    expr before = sp.slabs[];
    set i = 0;
    limit[i < 500][i += 2] {
        sa.free_addr[objs[i], 64, 8];
    };
    set i = 0;
    limit[i < 500][i += 2] {
        match sa.alloc_addr[64, 8] { Ok[p] => { set objs[i] = p; }, Err[e] => { check[false, "slab realloc"]; }, };
    };
    check[sp.slabs[] == before, "slabs reused"];
    check[sp.count[] == 500, "slab count again"];
    // free everything: all slabs but one go back to the parent
    set i = 0;
    limit[i < 500][i += 1] {
        sa.free_addr[objs[i], 64, 8];
    };
    check[sp.count[] == 0, "slab empty"];
    check[sp.slabs[] == 1, "one slab retained"];
    match sa.alloc_addr[65, 8] { Ok[x] => { check[false, "slab too big"]; }, Err[e] => {}, };
    sa.alloc_addr[64, 8];
    check[sp.deinit_force[] == 1, "slab deinit reports leak"];
    check[sp.slabs[] == 0, "slab deinit"];

    // everything returned to the parent
    check[gp.deinit[] == 0, "parent has no leaks"];
    io::out["ok\n"];
}
