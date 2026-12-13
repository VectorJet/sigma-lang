// Owned values move (book 5.10): into own parameters, through returns and
// bindings; borrows through an owner are fine until it moves; a moved-from
// mut binding is usable again once reassigned; definite assignment
// through both branches of an if (5.14).
// expect-out: 1 2 5 7
use[std::io];
mut cell_a: i64 = 0;
mut cell_b: i64 = 0;
// ownership is compile-time only (book 5.10): static cells stand in for
// heap blocks here
func acquire[v: i64] return[own ptr[i64]] {
    set cell_a = v;
    return addr[cell_a];
}
func release[p: own ptr[i64]] {
}
func pass_on[p: own ptr[i64]] return[own ptr[i64]] {
    return p;
}
func peek[p: noescape ptr[i64]] return[i64] {
    return deref[p];
}
func main[] {
    mut p = acquire[1];
    io::print[peek[p], " "];
    set deref[p] = 2;
    io::print[deref[p], " "];
    expr q = pass_on[p];
    release[q];
    set p = acquire[5];
    io::print[deref[p], " "];
    release[p];
    mut r: ptr[i64];
    if[cell_a > 3] {
        set cell_b = 7;
        set r = addr[cell_b];
    } else {
        set r = addr[cell_a];
    };
    io::print[deref[r], "\n"];
}
