// io::pool: stackful tasks on worker threads. Many tasks each await child
// tasks (a task blocked on a future gives its worker up), yield and sleep;
// counters prove every task ran once; a pipe reader task waits while a
// writer task sleeps; tasks overlap their sleeps across workers.
// expect-out: sum 2016 count 64 tree 1023
// expect-out: pipe hi from writer | overlap ok
// flags: -C internals
use[std::io];
use[std::io::pool];
use[std::io::tasks];
use[std::sync::atomic];
use[std::platform::syscall::calls];

isolated @unsafe func rt_at[pa: i64] return[io::runtime] {
    return bitcast[pa, ptr[io::pool]];
}

// counts a task, yields, returns i
isolated @unsafe func leaf[pa: i64, ctr: i64, i: i64] return[i64] {
    expr rt = rt_at[pa];
    atomic::fetch_add64[ctr, 1];
    rt.yield_now[];
    return i;
}

// a binary tree of tasks of depth d: how many nodes (each awaits its children)
isolated @unsafe func tree[pa: i64, d: i64] return[i64] {
    if[d == 0] {
        return 1;
    };
    expr rt = rt_at[pa];
    expr a = io::async[i64][rt, closure[value[pa], value[d]][] return[i64] { @unsafe { return tree[pa, d - 1]; }; }];
    expr b = io::async[i64][rt, closure[value[pa], value[d]][] return[i64] { @unsafe { return tree[pa, d - 1]; }; }];
    return 1 + io::await[i64][rt, a] + io::await[i64][rt, b];
}

isolated @unsafe func reader[pa: i64, fd: i64, buf: i64] return[i64] {
    return rt_at[pa].read[fd, buf, 32];
}

isolated @unsafe func writer[pa: i64, fd: i64] return[i64] {
    expr rt = rt_at[pa];
    rt.sleep[20000000];
    mut msg: array[u8, 14];
    expr text = "hi from writer";
    over[i = 0 until 14] { set msg[i] = text[i]; };
    return rt.write[fd, bitcast[addr[msg[0]], i64], 14];
}

isolated @unsafe func nap[pa: i64] return[i64] {
    rt_at[pa].sleep[60000000];
    return 1;
}

func main[] {
    mut p = io::pool_new[4];
    @unsafe {
        expr pa = bitcast[addr[p], i64];
        expr rt: io::runtime = addr[p];
        mut counter: i64 = 0;
        expr ca = bitcast[addr[counter], i64];
        mut futs: array[io::future[i64], 64];
        over[i = 0 until 64] {
            set futs[i] = io::async[i64][rt, closure[value[pa], value[ca], value[i]][] return[i64] { @unsafe { return leaf[pa, ca, i]; }; }];
        };
        mut sum: i64 = 0;
        over[i = 0 until 64] { set sum += io::await[i64][rt, futs[i]]; };
        expr t = io::await[i64][rt, io::async[i64][rt, closure[value[pa]][] return[i64] { @unsafe { return tree[pa, 9]; }; }]];
        io::print["sum ", sum, " count ", atomic::load64[ca], " tree ", t, "\n"];

        mut fds: array[i32, 2];
        calls::sys_pipe2[bitcast[addr[fds[0]], i64], 0];
        expr rfd = fds[0] as i64;
        expr wfd = fds[1] as i64;
        mut buf: array[u8, 32];
        expr ba = bitcast[addr[buf[0]], i64];
        expr r = io::async[i64][rt, closure[value[pa], value[rfd], value[ba]][] return[i64] { @unsafe { return reader[pa, rfd, ba]; }; }];
        expr w = io::async[i64][rt, closure[value[pa], value[wfd]][] return[i64] { @unsafe { return writer[pa, wfd]; }; }];
        expr n = io::await[i64][rt, r];
        io::await[i64][rt, w];
        io::print["pipe "];
        over[i = 0 until n] { io::print[buf[i] as char]; };

        expr t0 = tasks::now_ns[];
        mut naps: array[io::future[i64], 8];
        over[i = 0 until 8] {
            set naps[i] = io::async[i64][rt, closure[value[pa]][] return[i64] { @unsafe { return nap[pa]; }; }];
        };
        over[i = 0 until 8] { io::await[i64][rt, naps[i]]; };
        expr ms = (tasks::now_ns[] - t0) / 1000000;
        if[ms >= 60 && ms < 200] {
            io::print[" | overlap ok\n"];
        } else {
            io::print[" | overlap took ", ms, " ms\n"];
        };
        calls::sys_close[rfd];
        calls::sys_close[wfd];
    };
    p.deinit[];
}
