// std::io concurrency: async / concurrent / await / cancel through the
// runtime interface, on the threaded runtime and on stackful tasks. The same
// generic code runs on both; the task runtime's interleaving is deterministic.
// expect-out: threaded 163 7 cancel ok
// expect-out: tasks 163 7 cancel ok
// expect-out: trace abcabcabc nested 55 conc 9
// flags: -C internals
use[std::io];
use[std::io::concurrency];
use[async, concurrent, await, cancel from std::io::concurrency];
use[std::io::threaded];
use[std::io::tasks];
use[std::sync::atomic];

store pair {
    a: i64;
    b: i64;
}

func work[rt: noescape concurrency::runtime, k: i64] return[i64] {
    expr a = async[i64][rt, closure[value[k]][] return[i64] { return k * 2; }];
    expr b = async[i64][rt, closure[value[k]][] return[i64] { return k + 100; }];
    return await[i64][rt, a] + await[i64][rt, b];
}

func two[rt: noescape concurrency::runtime] return[i64] {
    expr f = async[pair][rt, closure[][] return[pair] { return pair[a = 3, b = 4]; }];
    expr p = await[pair][rt, f];
    return p.a + p.b;
}

// spins (yielding) until asked to cancel; the runtime is at ra, of kind kind
isolated @unsafe func spin[ra: i64, kind: i64] return[i64] {
    mut n: i64 = 0;
    limit {
        mut stop = false;
        if[kind == 0] {
            expr rt: concurrency::runtime = bitcast[ra, ptr[threaded::threaded]];
            set stop = rt.cancel_requested[];
            if[!stop] { rt.yield_now[]; };
        } else {
            expr rt: concurrency::runtime = bitcast[ra, ptr[tasks::tasks]];
            set stop = rt.cancel_requested[];
            if[!stop] { rt.yield_now[]; };
        };
        if[stop] { break; };
        set n += 1;
    };
    return n;
}

func check_cancel[rt: noescape concurrency::runtime, ra: i64, kind: i64] return[bool] {
    expr f = async[i64][rt, closure[value[ra], value[kind]][] return[i64] { @unsafe { return spin[ra, kind]; }; }];
    rt.yield_now[];
    expr n = cancel[i64][rt, f];
    return n >= 0;
}

func run[name: str, rt: noescape concurrency::runtime, ra: i64, kind: i64] {
    expr s = work[rt, 21];
    expr p = two[rt];
    mut c = "cancel bad";
    if[check_cancel[rt, ra, kind]] { set c = "cancel ok"; };
    io::print[name, " ", s, " ", p, " ", c, "\n"];
}

// a task that appends ch to the log three times, yielding in between
isolated @unsafe func step[ra: i64, log: i64, ch: i64] return[i64] {
    expr rt: concurrency::runtime = bitcast[ra, ptr[tasks::tasks]];
    over[i = 0 until 3] {
        expr at = atomic::fetch_add64[log, 1];
        set deref[bitcast[log + 8 + at, rawptr], u8] = ch as u8;
        rt.yield_now[];
    };
    return 0;
}

// a task that launches a child task and awaits it
isolated @unsafe func parent[ra: i64] return[i64] {
    expr rt: concurrency::runtime = bitcast[ra, ptr[tasks::tasks]];
    expr kid = async[i64][rt, closure[][] return[i64] {
        mut s: i64 = 0;
        over[i = 1 until 11] { set s += i; };
        return s;
    }];
    return await[i64][rt, kid];
}

func main[] {
    mut th = threaded::threaded_new[];
    mut tk = tasks::tasks_new[];
    @unsafe {
        expr tha = bitcast[addr[th], i64];
        expr tka = bitcast[addr[tk], i64];
        run["threaded", addr[th], tha, 0];
        run["tasks", addr[tk], tka, 1];

        mut log: array[u8, 24];
        set deref[bitcast[addr[log[0]], rawptr], i64] = 0;
        expr la = bitcast[addr[log[0]], i64];
        expr rt: concurrency::runtime = addr[tk];
        expr a = async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return step[tka, la, 97]; }; }];
        expr b = async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return step[tka, la, 98]; }; }];
        expr c = async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return step[tka, la, 99]; }; }];
        await[i64][rt, a] + await[i64][rt, b] + await[i64][rt, c];
        expr nl = deref[bitcast[la, rawptr], i64];
        io::print["trace "];
        over[i = 0 until nl] { io::print[deref[bitcast[la + 8 + i, rawptr], u8] as char]; };

        expr n = await[i64][rt, async[i64][rt, closure[value[tka]][] return[i64] { @unsafe { return parent[tka]; }; }]];
        io::print[" nested ", n];

        match concurrent[i64][rt, closure[][] return[i64] { return 9; }] {
            Ok[f] => { io::print[" conc ", await[i64][rt, f], "\n"]; },
            Err[e] => { io::print[" conc failed\n"]; },
        };
    };
}
