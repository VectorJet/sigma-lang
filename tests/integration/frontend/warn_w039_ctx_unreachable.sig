// An arm after a catch-all names what already matched (book 10.9.1).
// expect-warn: W039
// expect-diag: In the function 'main', the earlier binding 'y' already matches
// expect-diag: fix:  Move this arm before the earlier binding 'y', or delete it.
// expect-exit: 1
func main[] return[i64] {
    expr x: i64 = 2;
    match x {
        y => return 1,
        2 => return 2,
    };
}
