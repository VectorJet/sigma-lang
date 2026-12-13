// own closures (book 31.1.1): a function returns an owned closure whose
// environment is on the heap; its owner calls it, moves it, and frees the
// environment with drop. Two million make / call / drop rounds stay within a
// few MiB of resident memory (without drop they would leak ~100 MiB).
// A store keeps an own closure in a field; replacing it with swap hands the
// old one back, owned, to drop.
// expect-out: 42 | moved 10 | stored 7 8 | sum 3999998000000 | rss ok
use[std::io];
use[std::fs::file];

func adder[k: i64, a: i64, b: i64, c: i64, d: i64] return[own closure[i64] return[i64]] {
    return closure[value[k], value[a], value[b], value[c], value[d]][x: i64] return[i64] {
        return x + k + a + b + c + d;
    };
}

store button {
    mut on_press: own closure[i64] return[i64];
}

// resident pages, from /proc/self/statm
func rss_pages[] return[i64] {
    expr fd = file::open["/proc/self/statm", 0] catch[e] { return 0; };
    mut buf: array[u8, 128];
    expr n = file::read[fd, buf[0 until 128]] catch[e] { 0 };
    file::close[fd];
    mut i: i64 = 0;
    limit[i < n && buf[i] != 32 as u8] { set i += 1; };
    set i += 1;
    mut v: i64 = 0;
    limit[i < n && buf[i] >= 48 as u8 && buf[i] <= 57 as u8] {
        set v = v * 10 + (buf[i] as i64 - 48);
        set i += 1;
    };
    return v;
}

func main[] {
    expr f = adder[40, 0, 0, 0, 0];
    io::print[f[2]];
    drop[f];

    expr g = adder[1, 2, 3, 4, 0];
    expr h = g;              // a move: g is no longer usable
    io::print[" | moved ", h[0]];
    drop[h];

    mut b = button[on_press = adder[7, 0, 0, 0, 0]];
    io::print[" | stored ", b.on_press[0]];
    drop[swap[b.on_press, adder[8, 0, 0, 0, 0]]];
    io::print[" ", b.on_press[0]];
    drop[swap[b.on_press, adder[0, 0, 0, 0, 0]]];

    expr before = rss_pages[];
    mut sum: i64 = 0;
    over[i = 0 until 2000000] {
        expr c = adder[i as i64, 0, 0, 0, 0];
        set sum += c[i as i64];
        drop[c];
    };
    expr grew = rss_pages[] - before;
    io::print[" | sum ", sum];
    if[grew < 4096] {
        io::print[" | rss ok\n"];
    } else {
        io::print[" | rss grew ", grew, " pages\n"];
    };
}
