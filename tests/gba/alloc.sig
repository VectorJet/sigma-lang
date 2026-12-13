// gba::alloc over EWRAM: the same allocator interface, arenas, pools and
// collections a game uses on the other targets. Results land at EWRAM base
// for run_check: capacity, start, vector sum/get, map count/get, pool counts,
// arena deinit, an out-of-range request failing, and bytes used.
use[gba];
use[gba::alloc];
use[vector_new from std::collections::vector];
use[hashmap_i64 from std::collections::hashmap];

const RESULTS: u32 = 33554432;    // EWRAM base, not the allocator's half

func main[] {
    // before the first allocation: no window chosen yet
    gba::write32[RESULTS + 0, alloc::capacity[] as u32];

    expr a = alloc::default_allocator[];

    // the default window is the upper half of EWRAM
    gba::write32[RESULTS + 4, alloc::capacity[] as u32];
    gba::write32[RESULTS + 8, alloc::start[] as u32];

    // vector: 0, 3, ..., 21; sum 84, element 7 is 21
    mut xs = vector_new[i64][a];
    mut i: i64 = 0;
    limit[i < 8][i += 1] {
        match xs.push[i * 3] {
            Ok[_] => {},
            Err[e] => {},
        };
    };
    mut sum: i64 = 0;
    set i = 0;
    limit[i < xs.count[]][i += 1] {
        set sum += xs.get[i];
    };
    gba::write32[RESULTS + 12, sum as u32];
    gba::write32[RESULTS + 16, xs.get[7] as u32];

    // hashmap: i -> i * i; count 8, value at 5 is 25
    mut m = hashmap_i64[i64][a];
    set i = 0;
    limit[i < 8][i += 1] {
        expr ok = m.put[i, i * i];
    };
    gba::write32[RESULTS + 20, m.count[] as u32];
    gba::write32[RESULTS + 24, m.get_or[5, 0 - 1] as u32];

    // pool: equal-sized items from the heap; create three, then destroy them
    mut p = alloc::new_pool[32, 8];
    mut items: array[voidptr, 3];
    mut made: i64 = 0;
    limit[made < 3][made += 1] {
        match p.create[] {
            Ok[item] => {
                set items[made] = item;
            },
            Err[e] => {},
        };
    };
    gba::write32[RESULTS + 28, p.count[] as u32];
    set made = 0;
    limit[made < 3][made += 1] {
        p.destroy[items[made]];
    };
    gba::write32[RESULTS + 32, p.count[] as u32];

    // arena: one block; deinit refuses to release while it is outstanding
    mut ar = alloc::new_arena[];
    expr aa = alloc::arena_allocator[addr[ar]];
    mut arena_ok: i64 = 0;
    match aa.alloc_addr[64, 8] {
        Ok[blk] => {
            set arena_ok = 1;
        },
        Err[e] => {},
    };
    gba::write32[RESULTS + 36, arena_ok as u32];
    gba::write32[RESULTS + 40, ar.deinit[] as u32];   // 1: one block still live

    // bounded: a request larger than the whole window fails cleanly
    mut bounded: i64 = 0;
    match a.alloc_addr[alloc::capacity[], 8] {
        Ok[_] => {},
        Err[e] => {
            set bounded = 1;
        },
    };
    gba::write32[RESULTS + 44, bounded as u32];

    // bytes used stay inside the window
    gba::write32[RESULTS + 48, alloc::used[] as u32];
    gba::write32[RESULTS + 52, (alloc::used[] <= alloc::capacity[]) as u32];
}
