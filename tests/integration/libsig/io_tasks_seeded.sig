// io::tasks_seeded: the ready task to run next is picked from a seed, so a
// test can explore interleavings; one seed always gives the same one, and
// the default (FIFO) order is unchanged.
// expect-out: fifo abcabcabc same yes varies yes
// flags: -C internals
use[std::io];
use[std::io::tasks];
use[std::sync::atomic];

isolated @unsafe func step[ra: i64, log: i64, ch: i64] return[i64] {
    expr rt: io::runtime = bitcast[ra, ptr[io::tasks]];
    over[i = 0 until 3] {
        expr at = atomic::fetch_add64[log, 1];
        set deref[bitcast[log + 8 + at, rawptr], u8] = ch as u8;
        rt.yield_now[];
    };
    return 0;
}

// run three stepping tasks on rt; the trace as a number (base 4 digits)
func trace[tk: noescape ptr[io::tasks]] return[i64] {
    @unsafe {
        expr tka = bitcast[tk, i64];
        expr rt: io::runtime = tk;
        mut log: array[u8, 24];
        set deref[bitcast[addr[log[0]], rawptr], i64] = 0;
        expr la = bitcast[addr[log[0]], i64];
        expr a = io::async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return step[tka, la, 1]; }; }];
        expr b = io::async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return step[tka, la, 2]; }; }];
        expr c = io::async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return step[tka, la, 3]; }; }];
        io::await[i64][rt, a] + io::await[i64][rt, b] + io::await[i64][rt, c];
        mut v: i64 = 0;
        over[i = 0 until 9] { set v = v * 4 + (deref[bitcast[la + 8 + i, rawptr], u8] as i64); };
        return v;
    };
}

func show[v: i64] {
    mut d: array[i64, 9];
    mut x = v;
    over[i = 0 until 9] { set d[8 - i] = x % 4; set x = x / 4; };
    over[i = 0 until 9] { io::print[(96 + d[i]) as char]; };
}

func main[] {
    mut f = io::tasks_new[];
    expr fifo = trace[addr[f]];
    io::print["fifo "];
    show[fifo];
    mut s1 = io::tasks_seeded[7];
    mut s2 = io::tasks_seeded[7];
    expr t1 = trace[addr[s1]];
    expr t2 = trace[addr[s2]];
    mut same = "no";
    if[t1 == t2] { set same = "yes"; };
    mut varies = "no";
    over[k = 1 until 9] {
        mut s = io::tasks_seeded[k * 7919];
        if[trace[addr[s]] != fifo] { set varies = "yes"; };
    };
    io::print[" same ", same, " varies ", varies, "\n"];
}
