// The nullable union optimization (book 12.3): T | null for a pointer T is
// T's size with no tag; null is the zero address. Match, .tag, and
// widening into a tagged union see the same variants.
// expect-out: 8 16 16
// expect-out: 5 none
// expect-out: hi none
// expect-out: 1 0
// expect-out: ptr null int
use[std::io];
mut cell: i64 = 5;
type maybe_ptr = ptr[i64] | null;
type maybe_str = str | null;
type maybe_int = i64 | null;
func show[p: ptr[i64] | null] {
    match p {
        null => io::out["none"],
        ptr[i64][q] => io::out[deref[q]],
    };
}
func label[s: str | null] {
    match s {
        null => io::out["none"],
        str[t] => io::out[t],
    };
}
func kind[w: ptr[i64] | null | i64] {
    match w {
        null => io::out["null"],
        i64[n] => io::out["int"],
        ptr[i64][q] => io::out["ptr"],
    };
}
func main[] {
    io::print[sizeof(maybe_ptr), " ", sizeof(maybe_str), " ", sizeof(maybe_int), "\n"];
    mut p: ptr[i64] | null = addr[cell];
    show[p];
    io::out[" "];
    set p = null;
    show[p];
    io::out["\n"];
    label["hi"];
    io::out[" "];
    label[null];
    io::out["\n"];
    expr q: ptr[i64] | null = null;
    expr r: ptr[i64] | null = addr[cell];
    io::print[q.tag, " ", r.tag, "\n"];
    kind[r];
    io::out[" "];
    kind[q];
    io::out[" "];
    kind[7];
    io::out["\n"];
}
