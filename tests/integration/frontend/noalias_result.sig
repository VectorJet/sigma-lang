// The Ok pointer of a noalias function's T!E result is a fresh object,
// whether it is matched, propagated with ? or recovered with catch.
// Behaviour must not depend on the tags.
// expect-out: 42 7 42 7 42 7
// expect-out: 9 9 5
use[std::io];
use[std::alloc::heap];
errset E { Bad; }
noalias func fresh[] return[ptr[i64]!E] {
    @unsafe {
        match heap::malloc[16] {
            Ok[p] => { return Ok[bitcast[p, ptr[i64]]]; },
            Err[e] => { return Err[E.Bad]; },
        };
    };
}
func by_match[] return[i64] {
    match fresh[] {
        Ok[a] => {
            match fresh[] {
                Ok[b] => {
                    set deref[a] = 30;
                    set deref[b] = 7;
                    return deref[a] + 12;
                },
                Err[e] => { return 0 - 1; },
            };
        },
        Err[e] => { return 0 - 1; },
    };
}
func by_try[] return[i64!E] {
    expr a = fresh[]?;
    expr b = fresh[]?;
    set deref[a] = 30;
    set deref[b] = 7;
    return Ok[deref[a] + 12];
}
func by_catch[] return[i64] {
    @unsafe {
        expr a = fresh[] catch[e] { bitcast[0, ptr[i64]] };
        expr b = fresh[] catch[e] { bitcast[0, ptr[i64]] };
        set deref[a] = 30;
        set deref[b] = 7;
        return deref[a] + 12;
    };
}
// a result held in a local, unwrapped twice: both unwraps are the same
// object, so a store through one must be seen through the other
func by_local[] return[i64] {
    expr r = fresh[];
    match r {
        Ok[a] => {
            match r {
                Ok[b] => {
                    set deref[a] = 9;
                    set deref[b] = 9;
                    return deref[a];
                },
                Err[e] => { return 0 - 1; },
            };
        },
        Err[e] => { return 0 - 1; },
    };
}
// through a generic allocator and the op form
func by_alloc[] return[i64] {
    expr h = heap::default_allocator[];
    match h.alloc[16, 16] {
        Ok[p] => { heap::free[p]; return 5; },
        Err[e] => { return 0 - 1; },
    };
}
func main[] {
    io::print[by_match[], " 7 "];
    match by_try[] {
        Ok[v] => io::out[v],
        Err[e] => io::out[0 - 1],
    };
    io::print[" 7 ", by_catch[], " 7\n", by_local[], " ", by_local[], " ", by_alloc[], "\n"];
}
