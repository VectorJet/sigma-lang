// The value an aborting arm gives keeps what it points at: here a local.
// expect-error: S012
effect q { abort op out[] return[void]; }
effect[q] func quit[] { q.out[]; }
func f[] return[ptr[i64]] {
    mut b: i64      = 1;
    mut p: ptr[i64] = addr[b];
    return handle { quit[]; p } with { q.out[] => { p }, };
}
func g[k: ptr[i64]] return[ptr[i64]] {
    mut b: i64 = 1;
    expr p     = addr[b];
    return handle { quit[]; k } with { q.out[] => { p }, };
}
func main[] {}
