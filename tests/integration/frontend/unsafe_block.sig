// A lexical unsafe block (book 5.15): the capabilities work inside it in an
// otherwise safe function, whose signature stays safe.
// expect-out: 4607182418800017408 42
use[std::io];
func bits[x: f64] return[u64] {
    @unsafe {
        return bitcast[x, u64];
    };
}
isolated func peek[r: noescape rawptr] return[i64] {
    @unsafe {
        return deref[r, i64];
    };
}
func main[] {
    io::print[bits[1.0], " "];
    mut v: i64 = 42;
    @unsafe {
        io::out[peek[bitcast[addr[v], rawptr]]];
    };
    io::print["\n"];
}
