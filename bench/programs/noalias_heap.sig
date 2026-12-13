/*
 * Two heap buffers reached only through their own pointers. With `noalias`
 * on the allocator the optimizer knows a store to b[i] cannot change a[0],
 * a[1] or a[2], so the reloads after each store are forwarded. Compare
 * against bench/programs/noalias_heap.sigs, which strips the modifier.
 */
use[std::io];
use[std::alloc::heap];
errset E { Bad; }
noalias func buf[n: i64] return[ptr[i64]!E] {
    @unsafe {
        match heap::malloc[n * 8] {
            Ok[p] => { return Ok[bitcast[p, ptr[i64]]]; },
            Err[e] => { return Err[E.Bad]; },
        };
    };
}

func kernel[] return[i64] {
    @unsafe {
        expr ra = buf[4096];
        expr rb = buf[4096];
        match ra {
            Ok[a] => {
                match rb {
                    Ok[b] => {
                        set deref[a]                                       = 3;
                        set deref[bitcast[bitcast[a, i64] + 8, ptr[i64]]]  = 5;
                        set deref[bitcast[bitcast[a, i64] + 16, ptr[i64]]] = 7;
                        expr a1                                            = bitcast[bitcast[a, i64] + 8, ptr[i64]];
                        expr a2                                            = bitcast[bitcast[a, i64] + 16, ptr[i64]];
                        mut acc: i64                                       = 0;
                        limit[j = 0][j < 200000][j += 1] {
                            limit[i = 0][i < 500][i += 1] {
                                expr p       = bitcast[bitcast[b, i64] + i * 8, ptr[i64]];
                                set deref[p] = deref[a] + i;
                                set deref[p] = deref[p] + deref[a1];
                                set acc      = (acc + deref[a] + deref[a1] + deref[a2] + deref[p]) & 1048575;
                            };
                        };
                        return acc;
                    },
                    Err[e] => { return 0 - 1; },
                };
            },
            Err[e] => { return 0 - 1; },
        };
    };
}

func main[] {
    io::print[kernel[], "\n"];
}
