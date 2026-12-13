// io::pool: 32 readers wait on 32 pipes through epoll while writers sleep
// first; work launched from one task spreads to other workers (stealing:
// more than one worker thread runs the leaves); futures never awaited are
// reclaimed by deinit (with their closure environments) without a crash.
// expect-out: epoll 32/32 | spread ok 200 | deinit ok
// flags: -C internals
use[std::io];
use[std::sync::atomic];
use[std::platform::syscall::calls];
use[std::platform::concurrency::interface];

isolated func reader[h: io::handle, fd: i64] return[i64] {
    expr rt = h.runtime[];
    mut b: array[u8, 4];
    @unsafe {
        return rt.read[fd, bitcast[addr[b[0]], i64], 4];
    };
}

isolated func writer[h: io::handle, fd: i64] return[i64] {
    expr rt = h.runtime[];
    rt.sleep[20000000];
    mut b: array[u8, 4];
    set b[0] = 120 as u8;
    @unsafe {
        return rt.write[fd, bitcast[addr[b[0]], i64], 1];
    };
}

// record which thread ran it: bit (tid % 64) of the mask
isolated func leaf[h: io::handle, mask: i64, ctr: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        expr me = interface::thread_self[];
        limit {
            expr m = atomic::load64[mask];
            expr nm = m | (1 << (me % 64));
            if[m == nm || atomic::cas64[mask, m, nm] == m] {
                break;
            };
        };
        // a little work so that the launcher cannot run every leaf itself
        mut x: i64 = 0;
        over[i = 0 until 20000] { set x = x + i; };
        atomic::fetch_add64[ctr, 1];
    };
    rt.yield_now[];
    return 0;
}

isolated func fanout[h: io::handle, mask: i64, ctr: i64] return[i64] {
    expr rt = h.runtime[];
    mut g = io::group_new[];
    over[i = 0 until 200] {
        io::group_async[i64][addr[g], rt, closure[value[h], value[mask], value[ctr]][] return[i64] { return leaf[h, mask, ctr]; }];
    };
    addr[g].wait[rt];
    addr[g].deinit[];
    return 0;
}

isolated func forever[h: io::handle, fd: i64] return[i64] {
    return reader[h, fd];
}

func popcount[x: i64] return[i64] {
    mut n: i64 = 0;
    mut v = x;
    over[i = 0 until 64] {
        if[(v & 1) != 0] { set n += 1; };
        set v = v >> 1;
    };
    return n;
}

func main[] {
    mut p = io::pool_new[4];
    expr rt: io::runtime = addr[p];
    expr h = io::handle_of[rt];
    @unsafe {
        mut fds: array[i32, 64];
        over[i = 0 until 32] {
            calls::sys_pipe2[bitcast[addr[fds[i * 2]], i64], 0];
        };
        mut rs: array[io::future[i64], 32];
        mut ws: array[io::future[i64], 32];
        over[i = 0 until 32] {
            expr rfd = fds[i * 2] as i64;
            set rs[i] = io::async[i64][rt, closure[value[h], value[rfd]][] return[i64] { return reader[h, rfd]; }];
        };
        over[i = 0 until 32] {
            expr wfd = fds[i * 2 + 1] as i64;
            set ws[i] = io::async[i64][rt, closure[value[h], value[wfd]][] return[i64] { return writer[h, wfd]; }];
        };
        mut got: i64 = 0;
        over[i = 0 until 32] {
            if[io::await[i64][rt, rs[i]] == 1] { set got += 1; };
            io::await[i64][rt, ws[i]];
        };
        io::print["epoll ", got, "/32"];

        mut mask: i64 = 0;
        mut ctr: i64 = 0;
        expr ma = bitcast[addr[mask], i64];
        expr ca = bitcast[addr[ctr], i64];
        expr f = io::async[i64][rt, closure[value[h], value[ma], value[ca]][] return[i64] { return fanout[h, ma, ca]; }];
        io::await[i64][rt, f];
        if[popcount[mask] > 1] {
            io::print[" | spread ok ", ctr];
        } else {
            io::print[" | one worker ", ctr];
        };

        // never awaited: one blocked forever on an empty pipe, one finished
        expr rfd0 = fds[0] as i64;
        io::async[i64][rt, closure[value[h], value[rfd0]][] return[i64] { return forever[h, rfd0]; }];
        io::async[i64][rt, closure[][] return[i64] { return 5; }];
        rt.sleep[10000000];
        over[i = 0 until 64] { calls::sys_close[fds[i] as i64]; };
    };
    p.deinit[];
    io::print[" | deinit ok\n"];
}
