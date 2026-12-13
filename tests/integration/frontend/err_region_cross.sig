// Only stores within one region are relaxed (book 5.12): a pointer into
// region a stored through a pointer into region b is still S014.
// expect-error: S014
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
}
func main[] {
    mut ra = arena[used = 0];
    mut rb = arena[used = 2048];
    expr a = addr[ra];
    expr b = addr[rb];
    expr n1 = a.alloc[16] as ptr[gnode];
    expr n2 = b.alloc[16] as ptr[gnode];
    set n2.peer = n1;
}
