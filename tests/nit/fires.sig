// Every lint fires once here (all lints at warn, so pedantic and
// restriction ones too). Each `expect:` line is a code and the line it is
// reported at.
// nit-args: --nit-level all=warn --nit-level magic-number=allow
// expect: N013 26
// expect: N002 28
// expect: N001 29
// expect: N003 32
// expect: N004 35
// expect: N005 37
// expect: N006 39
// expect: N009 41
// expect: N007 41
// expect: N008 46
// expect: N014 48
// expect: N011 53
// expect: N013 53
// expect: N010 55
// expect: N012 60
// expect: N015 65
// expect: N015 70
// expect: N016 70
// expect: N013 70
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
// expect: N034 80

private func needless[a: i64] return[i64] {
    @unsafe {
        return a;
    };
}
// expect: N035 89

private func read_len[p: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p +% 8, rawptr], i64];
    };
}
// expect: N036 97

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
// expect: N037 117
