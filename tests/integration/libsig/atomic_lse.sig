// std/platform/atomic/ops on arm64 runs LSE instructions (cas, swp, ldadd,
// ldclr, ldeor, ldset) when the core has them and load/store-exclusive
// loops otherwise. Both paths, forced in turn with lse_force: every op's
// result and the word it leaves, at 32 and 64 bits and each ordering, and
// a counter four threads add to (lost updates would show). Elsewhere the
// two passes run the same code.
// expect-out: pass 0 ops 0 counter 400000 cas 400000
// expect-out: pass 1 ops 0 counter 400000 cas 400000
use[std::io];
use[std::thread];
use[std::platform::atomic::ops];

// the number of wrong results
func check_ops[a: i64] return[i64] {
    mut bad: i64 = 0;
    @unsafe {
        ops::store64_relaxed[a, 5];
        if[ops::cas64_seqcst[a, 5, 9] != 5 || ops::load64_acquire[a] != 9] { set bad += 1; };
        if[ops::cas64_acquire[a, 5, 7] != 9 || ops::load64_seqcst[a] != 9] { set bad += 1; };
        if[ops::xchg64_release[a, 12] != 9 || ops::load64_relaxed[a] != 12] { set bad += 1; };
        if[ops::fetch_add64_relaxed[a, 30] != 12 || ops::load64_relaxed[a] != 42] { set bad += 1; };
        if[ops::fetch_and64_seqcst[a, 10] != 42 || ops::load64_relaxed[a] != 10] { set bad += 1; };
        if[ops::fetch_or64_acquire[a, 5] != 10 || ops::load64_relaxed[a] != 15] { set bad += 1; };
        if[ops::fetch_xor64_release[a, 6] != 15 || ops::load64_relaxed[a] != 9] { set bad += 1; };
        // 32-bit: wraps, zero-extends, leaves the upper word alone
        ops::store64_relaxed[a, 0 - 1];
        ops::store32_relaxed[a, 4294967295];
        if[ops::fetch_add32_seqcst[a, 1] != 4294967295 || ops::load32_relaxed[a] != 0] { set bad += 1; };
        if[ops::load64_relaxed[a] != 0 - 4294967296] { set bad += 1; };
        if[ops::cas32_release[a, 0, 3000000000] != 0 || ops::load32_relaxed[a] != 3000000000] { set bad += 1; };
        if[ops::cas32_relaxed[a, 1, 2] != 3000000000] { set bad += 1; };
        if[ops::xchg32_acquire[a, 7] != 3000000000 || ops::fetch_and32_relaxed[a, 6] != 7] { set bad += 1; };
        if[ops::fetch_or32_seqcst[a, 9] != 6 || ops::fetch_xor32_acquire[a, 15] != 15] { set bad += 1; };
        if[ops::load32_seqcst[a] != 0] { set bad += 1; };
    };
    return bad;
}

// 100000 atomic adds to a, and 100000 increments of b by a cas loop
isolated func work[a: i64, b: i64] {
    limit[i = 0][i < 100000][i += 1] {
        @unsafe {
            ops::fetch_add64_seqcst[a, 1];
            mut cur: i64 = ops::load64_relaxed[b];
            limit[ops::cas64_seqcst[b, cur, cur + 1] != cur] {
                set cur = ops::load64_relaxed[b];
            };
        };
    };
}

func run[pass: i64, a: i64, b: i64] {
    @unsafe {
        ops::lse_force[pass & ops::lse_on[]];
        ops::store64_relaxed[a, 0];
        ops::store64_relaxed[b, 0];
    };
    expr bad = check_ops[a];
    @unsafe { ops::store64_relaxed[a, 0]; };
    expr t0 = thread::spawn[closure[value[a], value[b]][] { work[a, b]; }];
    expr t1 = thread::spawn[closure[value[a], value[b]][] { work[a, b]; }];
    expr t2 = thread::spawn[closure[value[a], value[b]][] { work[a, b]; }];
    expr t3 = thread::spawn[closure[value[a], value[b]][] { work[a, b]; }];
    thread::join[t0];
    thread::join[t1];
    thread::join[t2];
    thread::join[t3];
    @unsafe {
        io::print["pass ", pass, " ops ", bad, " counter ", ops::load64_relaxed[a], " cas ", ops::load64_relaxed[b], "\n"];
    };
}

func main[] {
    mut w: array[i64, 2];
    mut a: i64 = 0;
    @unsafe { set a = bitcast[addr[w[0]], i64]; };
    expr b = a + 8;
    // pass 0: the exclusive loops; pass 1: LSE where the core has it
    run[0, a, b];
    run[1, a, b];
}
