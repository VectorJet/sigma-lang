// std/alloc/heap (book 25.5.3): the heap (malloc / free, size classes, reuse of
// freed blocks) and arenas (book 5.12: a cycle in safe code, reset).
// expect-out: 42 reused 12 21 0
use[std::io];
use[std::alloc::heap];
store gnode {
    mut id: i64;
    mut peer: ptr[gnode];
}
func walk[g: noescape ptr[gnode]] return[i64] {
    return g.id * 10 + g.peer.id;
}
func graph[] return[i64!heap::AllocError] {
    expr a = heap::arena_new[4096]?;
    expr n1 = a.alloc[16]? as ptr[gnode];
    expr n2 = a.alloc[16]? as ptr[gnode];
    set n1.id = 1;
    set n2.id = 2;
    set n1.peer = n2;
    set n2.peer = n1;
    io::print[walk[n1], " ", walk[n2], " "];
    a.reset[];
    io::out[a.used];
    a.release[];
    return Ok[0];
}
@unsafe func poke[p: noescape voidptr, v: i64] {
    set deref[p, i64] = v;
}
@unsafe func peek[p: noescape voidptr] return[i64] {
    return deref[p, i64];
}
@unsafe func where[p: noescape voidptr] return[i64] {
    return bitcast[p, i64];
}
func main[] {
    @unsafe {
        match heap::malloc[64] {
            Ok[p] => {
                poke[p, 42];
                io::out[peek[p]];
                expr first = where[p];
                heap::free[p];
                match heap::malloc[56] {
                    Ok[q] => {
                        if[where[q] == first] {
                            io::print[" reused "];
                        };
                        heap::free[q];
                    },
                    Err[e] => io::print[" oom "],
                };
            },
            Err[e] => io::print["oom"],
        };
        match graph[] {
            Ok[v] => io::print["\n"],
            Err[e] => io::print["arena oom\n"],
        };
    };
}
