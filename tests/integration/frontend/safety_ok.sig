// What the escape rules allow (book 5.9): noescape and view parameters
// take scoped pointers, the single-source rule returns a pointer rooted at
// the caller's argument, local stores of scoped pointers stay in the
// frame, and static values escape freely.
// expect-out: 7 9 3 hi 11
use[std::io];
func bump[p: noescape ptr[i64]] {
    set deref[p] += 2;
}
func first[xs: slice[i64]] return[ptr[i64]] {
    return addr[xs[0]];
}
func tail[xs: slice[i64]] return[slice[i64]] {
    return xs[1..];
}
func greeting[] return[str] {
    return "hi";
}
store holder {
    mut p: ptr[i64];
}
func main[] {
    mut x: i64 = 5;
    bump[addr[x]];
    io::print[x, " "];
    mut arr: array[i64, 3] = [9, 3, 4];
    expr f = first[arr];
    io::print[deref[f], " "];
    expr t = tail[arr];
    io::print[t[0], " ", greeting[], " "];
    mut h = holder[p = addr[x]];
    set deref[h.p] += 4;
    io::print[x, "\n"];
}
