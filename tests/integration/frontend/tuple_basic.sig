// Tuples (book 2.2.2): literals, both type spellings, constant indexing with
// a type per slot, mut per slot, returns, fields, and a compile-time tuple.
// expect-exit: 99
const ct = (42, "hello", 3.14);
store Holder {
    t: tuple[i64, i64];
}
func pair[] return[tuple[i64, str]] {
    return (5, "ab");
}
func main[] return[i64] {
    expr a = (3, 4);
    expr b: (i64, u8) = (10, 2);
    mut m: tuple[i64, i64] = (1, 2);
    set m[0] = 20;
    expr r = pair[];
    expr h = Holder[t = (6, 7)];
    // 7 + 12 + 22 + 7 + 7 + 47 = 102
    return a[0] + a[1] + b[0] + b[1] as i64 + m[0] + m[1] + r[0] + r[1].len as i64 + h.t[1] + ct[0] + ct[1].len as i64 - 3;
}
