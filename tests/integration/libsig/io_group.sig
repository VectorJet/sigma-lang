// std::io handle + group: a task body reaches its runtime through a
// sendable io::handle (no address, no bitcast); a group launches many
// units, waits for them all, or cancels them all (sleeping units wake at
// once on cancel). Same code on io::tasks, io::pool and io::threaded.
// expect-out: tasks: ran 20 overlapped | canceled 10 fast | reuse 3
// expect-out: pool: ran 20 overlapped | canceled 10 fast | reuse 3
// expect-out: threaded: ran 20 overlapped | canceled 10 fast | reuse 3
// flags: -C internals
use[std::io];
use[std::sync::atomic];

isolated func nap_and_count[h: io::handle, ctr: i64, ns: i64] return[i64] {
    expr rt = h.runtime[];
    rt.sleep[ns];
    if[rt.cancel_requested[]] {
        @unsafe { atomic::fetch_add64[ctr + 8, 1]; };
    } else {
        @unsafe { atomic::fetch_add64[ctr, 1]; };
    };
    return 0;
}

func run[name: str, rt: noescape io::runtime] {
    expr h = io::handle_of[rt];
    mut counts: array[i64, 2];
    set counts[0] = 0;
    set counts[1] = 0;
    @unsafe {
        expr ctr = bitcast[addr[counts[0]], i64];
        mut g = io::group_new[];
        expr t0 = io::now_ns[];
        over[i = 0 until 20] {
            io::group_async[i64][addr[g], rt, closure[value[h], value[ctr]][] return[i64] { return nap_and_count[h, ctr, 60000000]; }];
        };
        addr[g].wait[rt];
        expr took = io::now_ns[] - t0;
        io::print[name, ": ran ", atomic::load64[ctr]];
        // 20 naps of 60 ms: 1.2 s one after another; overlapped is far under
        // the half of that this allows, even on a loaded machine
        if[took < 600000000] {
            io::print[" overlapped"];
        } else {
            io::print[" serial ", took / 1000000, "ms"];
        };

        expr t1 = io::now_ns[];
        over[i = 0 until 10] {
            io::group_async[i64][addr[g], rt, closure[value[h], value[ctr]][] return[i64] { return nap_and_count[h, ctr, 10000000000]; }];
        };
        rt.sleep[5000000];
        addr[g].cancel[rt];
        expr took2 = io::now_ns[] - t1;
        io::print[" | canceled ", atomic::load64[ctr + 8]];
        if[took2 < 2000000000] {
            io::print[" fast"];
        };

        set counts[0] = 0;
        over[i = 0 until 3] {
            io::group_async[i64][addr[g], rt, closure[value[h], value[ctr]][] return[i64] { return nap_and_count[h, ctr, 1000000]; }];
        };
        addr[g].wait[rt];
        io::print[" | reuse ", atomic::load64[ctr], "\n"];
        addr[g].deinit[];
    };
}

func main[] {
    mut tk = io::tasks_new[];
    mut pl = io::pool_new[4];
    mut th = io::threaded_new[];
    run["tasks", addr[tk]];
    run["pool", addr[pl]];
    run["threaded", addr[th]];
    tk.deinit[];
    pl.deinit[];
}
