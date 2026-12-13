// std::io sync: mutex, channel, semaphore that suspend the calling unit
// through the runtime. The same code runs on io::tasks (one thread: a
// blocking primitive would deadlock there), io::pool and io::threaded.
// Also: cancelling a unit blocked in recv, await_for timing out, a mutex
// wait that gives up on cancel.
// expect-out: tasks: mutex 800 chan 5050 sem ok cancel ok timeout ok lockcancel ok
// expect-out: pool: mutex 800 chan 5050 sem ok cancel ok timeout ok lockcancel ok
// expect-out: threaded: mutex 800 chan 5050 sem ok cancel ok timeout ok lockcancel ok
// flags: -C internals
use[std::io];
use[std::sync::atomic];
use[std::alloc::page];
use[std::alloc::general];

// the runtime at address ra of kind k (0 tasks, 1 pool, 2 threaded)
isolated @unsafe func rt_of[k: i64, ra: i64] return[io::runtime] {
    if[k == 0] {
        return bitcast[ra, ptr[io::tasks]];
    };
    if[k == 1] {
        return bitcast[ra, ptr[io::pool]];
    };
    return bitcast[ra, ptr[io::threaded]];
}

isolated @unsafe func bump[k: i64, ra: i64, ma: i64, cell: i64] return[i64] {
    expr rt = rt_of[k, ra];
    expr m = bitcast[ma, ptr[io::mutex]];
    over[i = 0 until 50] {
        m.lock[rt];
        expr v = deref[bitcast[cell, rawptr], i64];
        rt.yield_now[];
        set deref[bitcast[cell, rawptr], i64] = v + 1;
        m.unlock[rt];
    };
    return 0;
}

isolated @unsafe func producer[k: i64, ra: i64, ca: i64] return[i64] {
    expr rt = rt_of[k, ra];
    expr ch = bitcast[ca, ptr[io::channel[i64]]];
    over[i = 1 until 101] {
        ch.send[rt, i] catch[e] { false };
    };
    ch.close[rt];
    return 0;
}

isolated @unsafe func consumer[k: i64, ra: i64, ca: i64] return[i64] {
    expr rt = rt_of[k, ra];
    expr ch = bitcast[ca, ptr[io::channel[i64]]];
    mut sum: i64 = 0;
    limit {
        match ch.recv[rt] {
            Ok[v] => { set sum += v; },
            Err[e] => { break; },
        };
    };
    return sum;
}

// 1 when recv on the (empty) channel ended with Canceled
isolated @unsafe func blocked_recv[k: i64, ra: i64, ca: i64] return[i64] {
    expr rt = rt_of[k, ra];
    expr ch = bitcast[ca, ptr[io::channel[i64]]];
    match ch.recv[rt] {
        Ok[v] => { return 0 - v; },
        Err[e] => {
            if[e == io::ChannelError.Canceled] {
                return 1;
            };
            return 2;
        },
    };
}

// hold one of the semaphore's permits for 5 ms; track the most holders seen
isolated @unsafe func holder[k: i64, ra: i64, sa: i64, cur: i64, peak: i64] return[i64] {
    expr rt = rt_of[k, ra];
    expr s = bitcast[sa, ptr[io::semaphore]];
    s.acquire[rt];
    expr n = atomic::fetch_add64[cur, 1] + 1;
    limit {
        expr p = atomic::load64[peak];
        if[n <= p || atomic::cas64[peak, p, n] == p] {
            break;
        };
    };
    rt.sleep[5000000];
    atomic::fetch_add64[cur, 0 - 1];
    s.release[rt];
    return 0;
}

isolated @unsafe func napper[k: i64, ra: i64] return[i64] {
    rt_of[k, ra].sleep[150000000];
    return 7;
}

// 1 when lock_cancelable gave up (the mutex stays held by the caller)
isolated @unsafe func locker[k: i64, ra: i64, ma: i64] return[i64] {
    expr rt = rt_of[k, ra];
    expr m = bitcast[ma, ptr[io::mutex]];
    if[m.lock_cancelable[rt]] {
        m.unlock[rt];
        return 0;
    };
    return 1;
}

func run[name: str, k: i64, ra: i64] {
    @unsafe {
        expr rt = rt_of[k, ra];
        io::print[name, ": "];

        mut m = io::mutex_new[];
        mut cell: i64 = 0;
        expr ma = bitcast[addr[m], i64];
        expr ce = bitcast[addr[cell], i64];
        mut fs: array[io::future[i64], 16];
        over[i = 0 until 16] {
            set fs[i] = io::async[i64][rt, closure[value[k], value[ra], value[ma], value[ce]][] return[i64] { @unsafe { return bump[k, ra, ma, ce]; }; }];
        };
        over[i = 0 until 16] { io::await[i64][rt, fs[i]]; };
        io::print["mutex ", cell];

        mut g = general::general_new[page::page_allocator[]];
        expr ga = general::general_allocator[bitcast[addr[g], i64]];
        match io::channel_new[i64][ga, 4] {
            Err[e] => { io::print[" no channel"]; },
            Ok[c0] => {
                mut ch = c0;
                expr ca = bitcast[addr[ch], i64];
                expr c = io::async[i64][rt, closure[value[k], value[ra], value[ca]][] return[i64] { @unsafe { return consumer[k, ra, ca]; }; }];
                expr p = io::async[i64][rt, closure[value[k], value[ra], value[ca]][] return[i64] { @unsafe { return producer[k, ra, ca]; }; }];
                io::await[i64][rt, p];
                io::print[" chan ", io::await[i64][rt, c]];
                addr[ch].deinit[];
            },
        };

        mut sem = io::semaphore_new[2];
        mut cur: i64 = 0;
        mut peak: i64 = 0;
        expr sa = bitcast[addr[sem], i64];
        expr cu = bitcast[addr[cur], i64];
        expr pk = bitcast[addr[peak], i64];
        mut hs: array[io::future[i64], 8];
        over[i = 0 until 8] {
            set hs[i] = io::async[i64][rt, closure[value[k], value[ra], value[sa], value[cu], value[pk]][] return[i64] { @unsafe { return holder[k, ra, sa, cu, pk]; }; }];
        };
        over[i = 0 until 8] { io::await[i64][rt, hs[i]]; };
        if[peak >= 1 && peak <= 2 && addr[sem].available[] == 2] {
            io::print[" sem ok"];
        } else {
            io::print[" sem bad ", peak];
        };

        match io::channel_new[i64][ga, 2] {
            Err[e] => { io::print[" no channel"]; },
            Ok[c0] => {
                mut ch = c0;
                expr ca = bitcast[addr[ch], i64];
                expr b = io::async[i64][rt, closure[value[k], value[ra], value[ca]][] return[i64] { @unsafe { return blocked_recv[k, ra, ca]; }; }];
                rt.sleep[10000000];
                if[io::cancel[i64][rt, b] == 1] {
                    io::print[" cancel ok"];
                } else {
                    io::print[" cancel bad"];
                };
                addr[ch].deinit[];
            },
        };

        expr n = io::async[i64][rt, closure[value[k], value[ra]][] return[i64] { @unsafe { return napper[k, ra]; }; }];
        match io::await_for[i64][rt, n, 10000000] {
            Ok[v] => { io::print[" timeout early ", v]; },
            Err[e] => {
                if[io::await[i64][rt, n] == 7] {
                    io::print[" timeout ok"];
                };
            },
        };

        mut m2 = io::mutex_new[];
        expr m2a = bitcast[addr[m2], i64];
        addr[m2].lock[rt];
        expr l = io::async[i64][rt, closure[value[k], value[ra], value[m2a]][] return[i64] { @unsafe { return locker[k, ra, m2a]; }; }];
        rt.sleep[10000000];
        if[io::cancel[i64][rt, l] == 1] {
            io::print[" lockcancel ok\n"];
        } else {
            io::print[" lockcancel bad\n"];
        };
        addr[m2].unlock[rt];
    };
}

func main[] {
    mut tk = io::tasks_new[];
    mut pl = io::pool_new[4];
    mut th = io::threaded_new[];
    @unsafe {
        run["tasks", 0, bitcast[addr[tk], i64]];
        run["pool", 1, bitcast[addr[pl], i64]];
        run["threaded", 2, bitcast[addr[th], i64]];
    };
    tk.deinit[];
    pl.deinit[];
}
