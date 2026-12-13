// std/collections vector and stringmap (book 25.2's containers): a growable array generic
// over its element type, and a str -> i64 hash map that grows.
// expect-out: 100 4950 99 2.5
// expect-out: 300 599 -1 true false 299
use[std::io];
use[std::alloc::heap];
use[vector_new from std::collections::vector];
use[std::collections::stringmap];
func key_of[i: i64, buf: noescape ptr[u8]] return[i64] {
    // "k" followed by the decimal digits of i
    set buf[0] = 107;
    mut n: i64 = 1;
    mut v = i;
    mut digits: array[u8, 20];
    mut d: i64 = 0;
    if[v == 0] {
        set digits[0] = 48;
        set d = 1;
    };
    limit[v > 0] {
        set digits[d] = (48 + v % 10) as u8;
        set v = v / 10;
        set d += 1;
    };
    limit[d > 0] {
        set d -= 1;
        set buf[n] = digits[d];
        set n += 1;
    };
    return n;
}
func main[] {
    mut xs = vector_new[i64][heap::default_allocator[]];
    over[i = 0 until 100] {
        xs.push[i];
    };
    mut sum: i64 = 0;
    over[i = 0 until 100] {
        set sum += xs.get[i];
    };
    io::print[xs.count[], " ", sum, " ", xs.get[99], " "];
    mut fs = vector_new[f64][heap::default_allocator[]];
    fs.push[1.0];
    fs.push[1.5];
    io::print[fs.get[0] + fs.get[1], "\n"];
    mut m = stringmap::stringmap[slots = 0, cap = 0, len = 0];
    mut kb: array[u8, 24];
    over[i = 0 until 300] {
        expr n = key_of[i, addr[kb[0]]];
        m.put[kb[0..n - 1] as str, i * 2];
    };
    io::print[
        m.count[],
        " ",
        m.get_or["k300", 0 - 1] + 600 + m.get_or["k0", 7],
        " ",
        m.get_or["missing", 0 - 1],
        " ",
        m.has["k150"],
        " ",
        m.has["k"],
        " ",
        m.get_or["k299", 0] / 2,
        "\n",
    ];
}
