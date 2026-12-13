// io::tasks on the GBA (freestanding): stackful tasks switch on the arm32
// context code; a channel (io::sync) passes values between tasks; a sleeping
// task lets another one run (the clock is timer 3); 2000 tasks launched and
// awaited one after another reuse the runtime heap (__sigma_free). Results
// land in the EWRAM assets window (this program packs no assets):
//   +0 interleaving 123123123, +4 channel sum 210, +8 slept >= 50 ms (1),
//   +12 the other task ran meanwhile (1), +16 tasks run 2000, +20 sentinel 7
use[gba];
use[std::io::concurrency];
use[std::io::tasks];
use[std::io::sync];
use[gba::alloc];

const RESULTS: u32 = 33619968;   // 0x02010000

isolated @unsafe func tick[h: concurrency::handle, log: i64, id: i64] return[i64] {
    expr rt = h.runtime[];
    over[i = 0 until 3] {
        expr n = deref[bitcast[log, rawptr], i64];
        set deref[bitcast[log, rawptr], i64] = n * 10 + id;
        rt.yield_now[];
    };
    return 0;
}

isolated @unsafe func produce[h: concurrency::handle, ca: i64] return[i64] {
    expr rt = h.runtime[];
    expr ch = bitcast[ca, ptr[sync::channel[i64]]];
    over[i = 1 until 21] {
        ch.send[rt, i] catch[e] { false };
    };
    ch.close[rt];
    return 0;
}

isolated @unsafe func consume[h: concurrency::handle, ca: i64] return[i64] {
    expr rt = h.runtime[];
    expr ch = bitcast[ca, ptr[sync::channel[i64]]];
    mut sum: i64 = 0;
    limit {
        match ch.recv[rt] {
            Ok[v] => { set sum += v; },
            Err[e] => { break; },
        };
    };
    return sum;
}

isolated func napper[h: concurrency::handle] return[i64] {
    h.runtime[].sleep[50000000];
    return 1;
}

isolated @unsafe func busy[h: concurrency::handle, flag: i64] return[i64] {
    expr rt = h.runtime[];
    mut n: i64 = 0;
    limit[deref[bitcast[flag, rawptr], i64] == 0] {
        set n += 1;
        rt.yield_now[];
    };
    return n;
}

isolated func one[k: i64] return[i64] {
    return k + 1;
}

func main[] {
    mut tk = tasks::tasks_new[];
    expr rt: concurrency::runtime = addr[tk];
    expr h = concurrency::handle_of[rt];
    @unsafe {
        mut log: i64 = 0;
        expr la = bitcast[addr[log], i64];
        expr a = concurrency::async[i64][rt, closure[value[h], value[la]][] return[i64] { @unsafe { return tick[h, la, 1]; }; }];
        expr b = concurrency::async[i64][rt, closure[value[h], value[la]][] return[i64] { @unsafe { return tick[h, la, 2]; }; }];
        expr c = concurrency::async[i64][rt, closure[value[h], value[la]][] return[i64] { @unsafe { return tick[h, la, 3]; }; }];
        concurrency::await[i64][rt, a];
        concurrency::await[i64][rt, b];
        concurrency::await[i64][rt, c];
        gba::write32[RESULTS + 0, log as u32];

        match sync::channel_new[i64][alloc::default_allocator[], 4] {
            Err[e] => { gba::write32[RESULTS + 4, 0xdead as u32]; },
            Ok[c0] => {
                mut ch = c0;
                expr ca = bitcast[addr[ch], i64];
                expr co = concurrency::async[i64][rt, closure[value[h], value[ca]][] return[i64] { @unsafe { return consume[h, ca]; }; }];
                expr pr = concurrency::async[i64][rt, closure[value[h], value[ca]][] return[i64] { @unsafe { return produce[h, ca]; }; }];
                concurrency::await[i64][rt, pr];
                gba::write32[RESULTS + 4, concurrency::await[i64][rt, co] as u32];
                addr[ch].deinit[];
            },
        };

        mut flag: i64 = 0;
        expr fa = bitcast[addr[flag], i64];
        expr t0 = concurrency::now_ns[];
        expr bz = concurrency::async[i64][rt, closure[value[h], value[fa]][] return[i64] { @unsafe { return busy[h, fa]; }; }];
        expr np = concurrency::async[i64][rt, closure[value[h]][] return[i64] { return napper[h]; }];
        concurrency::await[i64][rt, np];
        expr took = concurrency::now_ns[] - t0;
        set flag = 1;
        expr spins = concurrency::await[i64][rt, bz];
        if[took >= 50000000] {
            gba::write32[RESULTS + 8, 1];
        } else {
            gba::write32[RESULTS + 8, (took / 1000000) as u32 + 100];
        };
        if[spins > 0] {
            gba::write32[RESULTS + 12, 1];
        };

        mut total: i64 = 0;
        over[i = 0 until 2000] {
            expr k = i as i64;
            expr f = concurrency::async[i64][rt, closure[value[k]][] return[i64] { return one[k]; }];
            if[concurrency::await[i64][rt, f] == k + 1] {
                set total += 1;
            };
        };
        gba::write32[RESULTS + 16, total as u32];
        gba::write32[RESULTS + 20, 7];
    };
    tk.deinit[];
}
