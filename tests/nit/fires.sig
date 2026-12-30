// Every lint fires once here (all lints at warn, so pedantic and
// restriction ones too). Each `expect:` line is a code and the line it is
// reported at.
// nit-args: --nit-level all=warn --nit-level magic-number=allow
// expect: N013 28
// expect: N002 30
// expect: N001 31
// expect: N003 34
// expect: N004 37
// expect: N005 39
// expect: N006 41
// expect: N009 43
// expect: N007 43
// expect: N008 48
// expect: N014 50
// expect: N011 55
// expect: N013 55
// expect: N010 57
// expect: N012 62
// expect: N015 67
// expect: N015 72
// expect: N016 72
// expect: N013 72
// expect: N035 134
// expect: N035 141
use[std::io];

func cmp[a: i64, b: u64] return[bool] {
    mut x: i64 = a;
    set x = x;
    if[a == a] {
        return true;
    };
    if[b < 0] {
        return false;
    };
    if[a > 1] {
    };
    if[true] {
        io::out[1];
        io::print[" 2\n"];
    };
    if[(a > 2) == true] {
        if[a > 3] {
            io::print["x\n"];
        };
    };
    if[a > 5] {
        return true;
    } else {
        return false;
    };
}

func many[a: i64, b: i64, c: i64, d: i64, e: i64, f: i64, g: i64, h: i64, i: i64, j: i64, k: i64, l: i64, m: i64, n: i64, o: i64, p: i64, q: i64] {
    io::print[a + b + c + d + e + f + g + h + i + j + k + l + m + n + o + p + q, "\n"];
    return;
}

// spins
func spin[] {
    limit {
        io::print["."];
    };
}

// unsafe: stale: not above an unsafe function
// the next one has no rationale
func g[] {
}

public @unsafe func peek[p: i64] return[i64] {
    return p;
}

func main[] return[i64] {
    cmp[1, 2];
    return 0;
}

private func guarded[ready: bool] {
    if[ready] {
        io::out[1];
    } else {
        return;
    };
}
// expect: N034 82

private func needless[a: i64] return[i64] {
    @unsafe {
        return a;
    };
}
// expect: N035 91

private func read_len[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p +% 8, rawptr], i64];
    };
}
// expect: N036 99

private func nested[a: i64] {
    if[a > 0] {
        io::out[0];
        if[a > 1] {
            io::out[1];
            if[a > 2] {
                io::out[2];
                if[a > 3] {
                    io::out[3];
                    if[a > 4] {
                        io::out[4];
                        if[a > 5] {
                            io::out[5];
                            if[a > 6] {
                                io::out[6];
                                if[a > 7] {
                                    io::out[7];
                                };
                            };
                        };
                    };
                };
            };
        };
    };
}
// expect: N037 119

// unsafe: p is readable (the function is already unsafe)
private @unsafe func covered[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p, rawptr], i64];
    };
}

// the effect[...] clause already allows the print and the call
effect[io] func said[x: i64] {
    @unsafe {
        io::print[x, "\n"];
        spin[];
    };
}
