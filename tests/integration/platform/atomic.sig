// platform/atomic: every native operation x width x memory ordering, single-threaded
// (results, wrap-around, zero-extension of 32-bit results, neighbouring words
// untouched), then with threads: counters, a spinlock built on xchg acquire /
// store release, and release / acquire message passing.
// The per-ordering blocks are generated (see the header of ops.sig); they are
// identical apart from the function names.
// expect-out: ok
use[std::io];
use[std::thread];
use[std::platform::linux::arch];
use[std::platform::atomic::ops];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func ops64_relaxed[a: i64] {
    ops::store64_relaxed[a, 100];
    check[ops::fetch_add64_relaxed[a, 5] == 100 && ops::load64_relaxed[a] == 105, "fetch_add64 relaxed"];
    check[ops::xchg64_relaxed[a, 7] == 105 && ops::load64_relaxed[a] == 7, "xchg64 relaxed"];
    check[ops::cas64_relaxed[a, 7, 9] == 7 && ops::load64_relaxed[a] == 9, "cas64 success relaxed"];
    check[ops::cas64_relaxed[a, 7, 1] == 9 && ops::load64_relaxed[a] == 9, "cas64 failure relaxed"];
    check[ops::fetch_and64_relaxed[a, 12] == 9 && ops::load64_relaxed[a] == 8, "fetch_and64 relaxed"];
    check[ops::fetch_or64_relaxed[a, 3] == 8 && ops::load64_relaxed[a] == 11, "fetch_or64 relaxed"];
    check[ops::fetch_xor64_relaxed[a, 5] == 11 && ops::load64_relaxed[a] == 14, "fetch_xor64 relaxed"];
    ops::store64_relaxed[a, 9223372036854775807];
    check[ops::fetch_add64_relaxed[a, 1] == 9223372036854775807 && ops::load64_relaxed[a] == 0 - 9223372036854775807 - 1, "fetch_add64 wraps relaxed"];
    ops::store64_relaxed[a, 0 - 1];
    check[ops::cas64_relaxed[a, 0 - 1, 5] == 0 - 1 && ops::load64_relaxed[a] == 5, "cas64 of -1 relaxed"];
}

@unsafe func ops32_relaxed[a: i64] {
    ops::store32_relaxed[a, 100];
    ops::store32_relaxed[a + 4, 3735928559];
    check[ops::fetch_add32_relaxed[a, 5] == 100 && ops::load32_relaxed[a] == 105, "fetch_add32 relaxed"];
    check[ops::xchg32_relaxed[a, 7] == 105 && ops::load32_relaxed[a] == 7, "xchg32 relaxed"];
    check[ops::cas32_relaxed[a, 7, 9] == 7 && ops::load32_relaxed[a] == 9, "cas32 success relaxed"];
    check[ops::cas32_relaxed[a, 7, 1] == 9 && ops::load32_relaxed[a] == 9, "cas32 failure relaxed"];
    check[ops::fetch_and32_relaxed[a, 12] == 9 && ops::load32_relaxed[a] == 8, "fetch_and32 relaxed"];
    check[ops::fetch_or32_relaxed[a, 3] == 8 && ops::load32_relaxed[a] == 11, "fetch_or32 relaxed"];
    check[ops::fetch_xor32_relaxed[a, 5] == 11 && ops::load32_relaxed[a] == 14, "fetch_xor32 relaxed"];
    ops::store32_relaxed[a, 4294967295];
    check[ops::fetch_add32_relaxed[a, 1] == 4294967295 && ops::load32_relaxed[a] == 0, "fetch_add32 wraps relaxed"];
    ops::store32_relaxed[a, 2147483648];
    check[ops::cas32_relaxed[a, 2147483648, 5] == 2147483648 && ops::load32_relaxed[a] == 5, "cas32 with the top bit set relaxed"];
    ops::store32_relaxed[a, 2147483648];
    check[ops::xchg32_relaxed[a, 6] == 2147483648 && ops::fetch_and32_relaxed[a, 3] == 6, "32-bit results are zero-extended relaxed"];
    check[ops::load32_relaxed[a + 4] == 3735928559, "the neighbouring word is untouched relaxed"];
}

@unsafe func ops64_acquire[a: i64] {
    ops::store64_relaxed[a, 100];
    check[ops::fetch_add64_acquire[a, 5] == 100 && ops::load64_relaxed[a] == 105, "fetch_add64 acquire"];
    check[ops::xchg64_acquire[a, 7] == 105 && ops::load64_relaxed[a] == 7, "xchg64 acquire"];
    check[ops::cas64_acquire[a, 7, 9] == 7 && ops::load64_relaxed[a] == 9, "cas64 success acquire"];
    check[ops::cas64_acquire[a, 7, 1] == 9 && ops::load64_relaxed[a] == 9, "cas64 failure acquire"];
    check[ops::fetch_and64_acquire[a, 12] == 9 && ops::load64_relaxed[a] == 8, "fetch_and64 acquire"];
    check[ops::fetch_or64_acquire[a, 3] == 8 && ops::load64_relaxed[a] == 11, "fetch_or64 acquire"];
    check[ops::fetch_xor64_acquire[a, 5] == 11 && ops::load64_relaxed[a] == 14, "fetch_xor64 acquire"];
    ops::store64_relaxed[a, 9223372036854775807];
    check[ops::fetch_add64_acquire[a, 1] == 9223372036854775807 && ops::load64_relaxed[a] == 0 - 9223372036854775807 - 1, "fetch_add64 wraps acquire"];
    ops::store64_relaxed[a, 0 - 1];
    check[ops::cas64_acquire[a, 0 - 1, 5] == 0 - 1 && ops::load64_relaxed[a] == 5, "cas64 of -1 acquire"];
}

@unsafe func ops32_acquire[a: i64] {
    ops::store32_relaxed[a, 100];
    ops::store32_relaxed[a + 4, 3735928559];
    check[ops::fetch_add32_acquire[a, 5] == 100 && ops::load32_relaxed[a] == 105, "fetch_add32 acquire"];
    check[ops::xchg32_acquire[a, 7] == 105 && ops::load32_relaxed[a] == 7, "xchg32 acquire"];
    check[ops::cas32_acquire[a, 7, 9] == 7 && ops::load32_relaxed[a] == 9, "cas32 success acquire"];
    check[ops::cas32_acquire[a, 7, 1] == 9 && ops::load32_relaxed[a] == 9, "cas32 failure acquire"];
    check[ops::fetch_and32_acquire[a, 12] == 9 && ops::load32_relaxed[a] == 8, "fetch_and32 acquire"];
    check[ops::fetch_or32_acquire[a, 3] == 8 && ops::load32_relaxed[a] == 11, "fetch_or32 acquire"];
    check[ops::fetch_xor32_acquire[a, 5] == 11 && ops::load32_relaxed[a] == 14, "fetch_xor32 acquire"];
    ops::store32_relaxed[a, 4294967295];
    check[ops::fetch_add32_acquire[a, 1] == 4294967295 && ops::load32_relaxed[a] == 0, "fetch_add32 wraps acquire"];
    ops::store32_relaxed[a, 2147483648];
    check[ops::cas32_acquire[a, 2147483648, 5] == 2147483648 && ops::load32_relaxed[a] == 5, "cas32 with the top bit set acquire"];
    ops::store32_relaxed[a, 2147483648];
    check[ops::xchg32_acquire[a, 6] == 2147483648 && ops::fetch_and32_acquire[a, 3] == 6, "32-bit results are zero-extended acquire"];
    check[ops::load32_relaxed[a + 4] == 3735928559, "the neighbouring word is untouched acquire"];
}

@unsafe func ops64_release[a: i64] {
    ops::store64_relaxed[a, 100];
    check[ops::fetch_add64_release[a, 5] == 100 && ops::load64_relaxed[a] == 105, "fetch_add64 release"];
    check[ops::xchg64_release[a, 7] == 105 && ops::load64_relaxed[a] == 7, "xchg64 release"];
    check[ops::cas64_release[a, 7, 9] == 7 && ops::load64_relaxed[a] == 9, "cas64 success release"];
    check[ops::cas64_release[a, 7, 1] == 9 && ops::load64_relaxed[a] == 9, "cas64 failure release"];
    check[ops::fetch_and64_release[a, 12] == 9 && ops::load64_relaxed[a] == 8, "fetch_and64 release"];
    check[ops::fetch_or64_release[a, 3] == 8 && ops::load64_relaxed[a] == 11, "fetch_or64 release"];
    check[ops::fetch_xor64_release[a, 5] == 11 && ops::load64_relaxed[a] == 14, "fetch_xor64 release"];
    ops::store64_relaxed[a, 9223372036854775807];
    check[ops::fetch_add64_release[a, 1] == 9223372036854775807 && ops::load64_relaxed[a] == 0 - 9223372036854775807 - 1, "fetch_add64 wraps release"];
    ops::store64_relaxed[a, 0 - 1];
    check[ops::cas64_release[a, 0 - 1, 5] == 0 - 1 && ops::load64_relaxed[a] == 5, "cas64 of -1 release"];
}

@unsafe func ops32_release[a: i64] {
    ops::store32_relaxed[a, 100];
    ops::store32_relaxed[a + 4, 3735928559];
    check[ops::fetch_add32_release[a, 5] == 100 && ops::load32_relaxed[a] == 105, "fetch_add32 release"];
    check[ops::xchg32_release[a, 7] == 105 && ops::load32_relaxed[a] == 7, "xchg32 release"];
    check[ops::cas32_release[a, 7, 9] == 7 && ops::load32_relaxed[a] == 9, "cas32 success release"];
    check[ops::cas32_release[a, 7, 1] == 9 && ops::load32_relaxed[a] == 9, "cas32 failure release"];
    check[ops::fetch_and32_release[a, 12] == 9 && ops::load32_relaxed[a] == 8, "fetch_and32 release"];
    check[ops::fetch_or32_release[a, 3] == 8 && ops::load32_relaxed[a] == 11, "fetch_or32 release"];
    check[ops::fetch_xor32_release[a, 5] == 11 && ops::load32_relaxed[a] == 14, "fetch_xor32 release"];
    ops::store32_relaxed[a, 4294967295];
    check[ops::fetch_add32_release[a, 1] == 4294967295 && ops::load32_relaxed[a] == 0, "fetch_add32 wraps release"];
    ops::store32_relaxed[a, 2147483648];
    check[ops::cas32_release[a, 2147483648, 5] == 2147483648 && ops::load32_relaxed[a] == 5, "cas32 with the top bit set release"];
    ops::store32_relaxed[a, 2147483648];
    check[ops::xchg32_release[a, 6] == 2147483648 && ops::fetch_and32_release[a, 3] == 6, "32-bit results are zero-extended release"];
    check[ops::load32_relaxed[a + 4] == 3735928559, "the neighbouring word is untouched release"];
}

@unsafe func ops64_seqcst[a: i64] {
    ops::store64_relaxed[a, 100];
    check[ops::fetch_add64_seqcst[a, 5] == 100 && ops::load64_relaxed[a] == 105, "fetch_add64 seqcst"];
    check[ops::xchg64_seqcst[a, 7] == 105 && ops::load64_relaxed[a] == 7, "xchg64 seqcst"];
    check[ops::cas64_seqcst[a, 7, 9] == 7 && ops::load64_relaxed[a] == 9, "cas64 success seqcst"];
    check[ops::cas64_seqcst[a, 7, 1] == 9 && ops::load64_relaxed[a] == 9, "cas64 failure seqcst"];
    check[ops::fetch_and64_seqcst[a, 12] == 9 && ops::load64_relaxed[a] == 8, "fetch_and64 seqcst"];
    check[ops::fetch_or64_seqcst[a, 3] == 8 && ops::load64_relaxed[a] == 11, "fetch_or64 seqcst"];
    check[ops::fetch_xor64_seqcst[a, 5] == 11 && ops::load64_relaxed[a] == 14, "fetch_xor64 seqcst"];
    ops::store64_relaxed[a, 9223372036854775807];
    check[ops::fetch_add64_seqcst[a, 1] == 9223372036854775807 && ops::load64_relaxed[a] == 0 - 9223372036854775807 - 1, "fetch_add64 wraps seqcst"];
    ops::store64_relaxed[a, 0 - 1];
    check[ops::cas64_seqcst[a, 0 - 1, 5] == 0 - 1 && ops::load64_relaxed[a] == 5, "cas64 of -1 seqcst"];
}

@unsafe func ops32_seqcst[a: i64] {
    ops::store32_relaxed[a, 100];
    ops::store32_relaxed[a + 4, 3735928559];
    check[ops::fetch_add32_seqcst[a, 5] == 100 && ops::load32_relaxed[a] == 105, "fetch_add32 seqcst"];
    check[ops::xchg32_seqcst[a, 7] == 105 && ops::load32_relaxed[a] == 7, "xchg32 seqcst"];
    check[ops::cas32_seqcst[a, 7, 9] == 7 && ops::load32_relaxed[a] == 9, "cas32 success seqcst"];
    check[ops::cas32_seqcst[a, 7, 1] == 9 && ops::load32_relaxed[a] == 9, "cas32 failure seqcst"];
    check[ops::fetch_and32_seqcst[a, 12] == 9 && ops::load32_relaxed[a] == 8, "fetch_and32 seqcst"];
    check[ops::fetch_or32_seqcst[a, 3] == 8 && ops::load32_relaxed[a] == 11, "fetch_or32 seqcst"];
    check[ops::fetch_xor32_seqcst[a, 5] == 11 && ops::load32_relaxed[a] == 14, "fetch_xor32 seqcst"];
    ops::store32_relaxed[a, 4294967295];
    check[ops::fetch_add32_seqcst[a, 1] == 4294967295 && ops::load32_relaxed[a] == 0, "fetch_add32 wraps seqcst"];
    ops::store32_relaxed[a, 2147483648];
    check[ops::cas32_seqcst[a, 2147483648, 5] == 2147483648 && ops::load32_relaxed[a] == 5, "cas32 with the top bit set seqcst"];
    ops::store32_relaxed[a, 2147483648];
    check[ops::xchg32_seqcst[a, 6] == 2147483648 && ops::fetch_and32_seqcst[a, 3] == 6, "32-bit results are zero-extended seqcst"];
    check[ops::load32_relaxed[a + 4] == 3735928559, "the neighbouring word is untouched seqcst"];
}

@unsafe func loads_and_stores[a: i64] {
    ops::store64_relaxed[a, 11];
    check[ops::load64_relaxed[a] == 11 && ops::load64_acquire[a] == 11 && ops::load64_seqcst[a] == 11, "load64"];
    ops::store64_release[a, 12];
    check[ops::load64_acquire[a] == 12, "store64 release"];
    ops::store64_seqcst[a, 13];
    check[ops::load64_seqcst[a] == 13, "store64 seqcst"];
    ops::store32_relaxed[a, 21];
    check[ops::load32_relaxed[a] == 21 && ops::load32_acquire[a] == 21 && ops::load32_seqcst[a] == 21, "load32"];
    ops::store32_release[a, 22];
    check[ops::load32_acquire[a] == 22, "store32 release"];
    ops::store32_seqcst[a, 4294967295];
    check[ops::load32_seqcst[a] == 4294967295, "store32 seqcst, zero-extended load"];
    ops::fence_seqcst[];
    ops::fence_acquire[];
    ops::fence_release[];
}

// ---- workers ----

isolated @unsafe func add_64[a: i64, n: i64] {
    over[i = 0 until n] { ops::fetch_add64_relaxed[a, 1]; };
}

isolated @unsafe func add_32[a: i64, n: i64] {
    over[i = 0 until n] { ops::fetch_add32_seqcst[a, 1]; };
}

// a spinlock: acquire on lock, release on unlock
isolated @unsafe func locked_add[lock: i64, counter: i64, n: i64] {
    over[i = 0 until n] {
        limit[ops::xchg32_acquire[lock, 1] != 0] { arch::cpu_relax[]; };
        set deref[bitcast[counter, rawptr], i64] = deref[bitcast[counter, rawptr], i64] + 1;
        ops::store32_release[lock, 0];
    };
}

// publish data, then the flag
isolated @unsafe func publish[data: i64, flag: i64] {
    set deref[bitcast[data, rawptr], i64] = 42;
    set deref[bitcast[data + 8, rawptr], i64] = 43;
    ops::store64_release[flag, 1];
}

@unsafe func main[] {
    mut w: array[i64, 8];
    expr a = bitcast[addr[w[0]], i64];
    ops64_relaxed[a];
    ops32_relaxed[a];
    ops64_acquire[a];
    ops32_acquire[a];
    ops64_release[a];
    ops32_release[a];
    ops64_seqcst[a];
    ops32_seqcst[a];
    loads_and_stores[a];

    // ---- threads ----
    mut cell: array[i64, 4];
    expr ca = bitcast[addr[cell[0]], i64];
    ops::store64_relaxed[ca, 0];
    expr t1 = thread::spawn[closure[value[ca]][] { add_64[ca, 3000]; }];
    expr t2 = thread::spawn[closure[value[ca]][] { add_64[ca, 3000]; }];
    expr t3 = thread::spawn[closure[value[ca]][] { add_64[ca, 3000]; }];
    expr t4 = thread::spawn[closure[value[ca]][] { add_64[ca, 3000]; }];
    thread::join[t1]; thread::join[t2]; thread::join[t3]; thread::join[t4];
    check[ops::load64_seqcst[ca] == 12000, "fetch_add64 under contention"];

    ops::store32_relaxed[ca + 8, 0];
    expr u1 = thread::spawn[closure[value[ca]][] { add_32[ca + 8, 3000]; }];
    expr u2 = thread::spawn[closure[value[ca]][] { add_32[ca + 8, 3000]; }];
    expr u3 = thread::spawn[closure[value[ca]][] { add_32[ca + 8, 3000]; }];
    thread::join[u1]; thread::join[u2]; thread::join[u3];
    check[ops::load32_seqcst[ca + 8] == 9000, "fetch_add32 under contention"];

    // a spinlock around a plain counter
    mut lk: array[i64, 4];
    expr la = bitcast[addr[lk[0]], i64];
    ops::store64_relaxed[la, 0];
    ops::store64_relaxed[la + 8, 0];
    expr s1 = thread::spawn[closure[value[la]][] { locked_add[la, la + 8, 2000]; }];
    expr s2 = thread::spawn[closure[value[la]][] { locked_add[la, la + 8, 2000]; }];
    expr s3 = thread::spawn[closure[value[la]][] { locked_add[la, la + 8, 2000]; }];
    thread::join[s1]; thread::join[s2]; thread::join[s3];
    check[ops::load64_seqcst[la + 8] == 6000, "a spinlock on xchg acquire / store release"];

    // release / acquire: a reader that sees the flag sees the data
    mut box: array[i64, 4];
    expr ba = bitcast[addr[box[0]], i64];
    ops::store64_relaxed[ba, 0];
    ops::store64_relaxed[ba + 8, 0];
    ops::store64_relaxed[ba + 16, 0];
    expr p1 = thread::spawn[closure[value[ba]][] { publish[ba, ba + 16]; }];
    limit[ops::load64_acquire[ba + 16] == 0] { arch::cpu_relax[]; };
    check[ops::load64_relaxed[ba] == 42 && ops::load64_relaxed[ba + 8] == 43, "release / acquire message passing"];
    thread::join[p1];
    io::print["ok\n"];
}
