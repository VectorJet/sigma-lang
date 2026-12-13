// The unsafe boundary (book 5.15): bitcast (7.9), view[p, n] (3.3.5),
// a rawptr dereference, and a typed deref (9.1; a narrower pointer-free
// target is safe, with W015).
// expect-warn: W015
// expect-out: 4607182418800017408 6 7 1
use[std::io];
@unsafe func bits[x: f64] return[u64] {
    return bitcast[x, u64];
}
@unsafe func total[p: noescape ptr[i64], n: i64] return[i64] {
    expr s = view[p, n];
    mut t: i64 = 0;
    over[i = 0 until s.len] {
        set t += s[i];
    };
    return t;
}
@unsafe func peek[r: noescape rawptr] return[i64] {
    return deref[r, i64];
}
func low_byte[p: noescape ptr[i64]] return[u8] {
    return deref[p, u8];
}
func main[] {
    expr xs: array[i64, 3] = [1, 2, 3];
    @unsafe {
        io::print[bits[1.0], " ", total[addr[xs[0]], 3], " "];
        mut seven: i64 = 7;
        io::print[peek[addr[seven] as rawptr], " "];
    };
    io::print[low_byte[addr[xs[0]]], "\n"];
}
