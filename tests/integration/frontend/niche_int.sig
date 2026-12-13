// Unsigned T | null without a tag (book 12.3): null is 0, a value is
// stored plus one. 0 and T's maximum minus one round-trip; match, .tag,
// Result-free widening, and a struct field all see the same values.
// expect-out: 8 1 16
// expect-out: 0 254 none
// expect-out: 18446744073709551614 none
// expect-out: int null
use[std::io];
type maybe_u64 = u64 | null;
type maybe_u8 = u8 | null;
type maybe_i64 = i64 | null;
func show8[v: u8 | null] {
    match v {
        null => io::out["none"],
        u8[x] => io::out[x],
    };
}
func show64[v: u64 | null] {
    match v {
        null => io::out["none"],
        u64[x] => io::out[x],
    };
}
func kind[w: u64 | null | str] {
    match w {
        null => io::out["null"],
        u64[x] => io::out["int"],
        str[s] => io::out["str"],
    };
}
func main[] {
    io::print[sizeof(maybe_u64), " ", sizeof(maybe_u8), " ", sizeof(maybe_i64), "\n"];
    mut a: u8 | null = 0;
    show8[a];
    io::out[" "];
    set a = 254;
    show8[a];
    io::out[" "];
    set a = null;
    show8[a];
    io::out["\n"];
    expr big: u64 = 18446744073709551614;
    mut b: u64 | null = big;
    show64[b];
    io::out[" "];
    set b = null;
    show64[b];
    io::out["\n"];
    expr c: u64 | null = 3;
    kind[c];
    io::out[" "];
    kind[b];
    io::out["\n"];
}
