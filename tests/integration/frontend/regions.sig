// Regions (book 5.12): a store[region]'s ops take self as noescape
// (allocation) or inout / own (release); pointers its allocations return
// are rooted at the region binding, and may point into the same region,
// so a cycle is safe code.
// expect-out: 12 21 0
use[std::io];
mut pool: array[u8, 4096];
store gnode {
    mut id: i64;
    mut peer: ptr[gnode];
}
store[region] arena {
    mut used: i64;
    op alloc[self: noescape ptr[arena], nbytes: i64] return[voidptr] {
        @unsafe {
            expr at = self.used;
            set self.used = at + nbytes;
            return addr[pool[at]] as voidptr;
        };
    }
    op reset[self: inout ptr[arena]] {
        set self.used = 0;
    }
}
func walk[g: noescape ptr[gnode]] return[i64] {
    return g.id * 10 + g.peer.id;
}
func main[] {
    mut ar = arena[used = 0];
    expr a = addr[ar];
    expr n1 = a.alloc[16] as ptr[gnode];
    expr n2 = a.alloc[16] as ptr[gnode];
    set n1.id = 1;
    set n2.id = 2;
    set n1.peer = n2;
    set n2.peer = n1;
    io::print[walk[n1], " ", walk[n2], " "];
    a.reset[];
    io::print[ar.used, "\n"];
}
