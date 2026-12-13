// std::io colourless I/O: read / write / sleep through the runtime. On the
// task runtime a read of an empty pipe suspends only its task (the writer
// task runs on the same thread), sleepers wake in deadline order, and three
// 100 ms sleeps overlap (80 ms apart deadlines and a 250 ms bound keep a
// loaded machine from reordering or serializing them); the same code runs on the threaded runtime.
// expect-out: tasks: hi from writer | sleep order bca | overlap ok
// expect-out: threaded: hi from writer
// flags: -C internals
use[std::io];
use[std::io::concurrency];
use[std::io::tasks];
use[std::sync::atomic];
use[std::platform::syscall::calls];

// read up to 32 bytes from fd; returned as a count, the bytes left at buf
isolated @unsafe func reader[ra: i64, kind: i64, fd: i64, buf: i64] return[i64] {
    if[kind == 0] {
        expr rt: io::runtime = bitcast[ra, ptr[io::tasks]];
        return rt.read[fd, buf, 32];
    };
    expr rt: io::runtime = bitcast[ra, ptr[io::threaded]];
    return rt.read[fd, buf, 32];
}

isolated @unsafe func writer[ra: i64, kind: i64, fd: i64] return[i64] {
    mut msg: array[u8, 14];
    expr text = "hi from writer";
    over[i = 0 until 14] { set msg[i] = text[i]; };
    if[kind == 0] {
        expr rt: io::runtime = bitcast[ra, ptr[io::tasks]];
        rt.sleep[20000000];
        return rt.write[fd, bitcast[addr[msg[0]], i64], 14];
    };
    expr rt: io::runtime = bitcast[ra, ptr[io::threaded]];
    rt.sleep[20000000];
    return rt.write[fd, bitcast[addr[msg[0]], i64], 14];
}

func pipe_test[name: str, rt: noescape io::runtime, ra: i64, kind: i64] {
    @unsafe {
        mut fds: array[i32, 2];
        calls::sys_pipe2[bitcast[addr[fds[0]], i64], 0];
        expr rfd = fds[0] as i64;
        expr wfd = fds[1] as i64;
        mut buf: array[u8, 32];
        expr ba = bitcast[addr[buf[0]], i64];
        // the reader starts first and finds the pipe empty
        expr r = io::async[i64][rt, closure[value[ra], value[kind], value[rfd], value[ba]][] return[i64] { @unsafe { return reader[ra, kind, rfd, ba]; }; }];
        expr w = io::async[i64][rt, closure[value[ra], value[kind], value[wfd]][] return[i64] { @unsafe { return writer[ra, kind, wfd]; }; }];
        expr n = io::await[i64][rt, r];
        io::await[i64][rt, w];
        io::print[name, ": "];
        over[i = 0 until n] { io::print[buf[i] as char]; };
        calls::sys_close[rfd];
        calls::sys_close[wfd];
    };
}

// sleep ms milliseconds, then append ch to the log
isolated @unsafe func sleeper[ra: i64, log: i64, ms: i64, ch: i64] return[i64] {
    expr rt: io::runtime = bitcast[ra, ptr[io::tasks]];
    rt.sleep[ms * 1000000];
    expr at = atomic::fetch_add64[log, 1];
    set deref[bitcast[log + 8 + at, rawptr], u8] = ch as u8;
    return 0;
}

func main[] {
    mut tk = io::tasks_new[];
    mut th = io::threaded_new[];
    @unsafe {
        expr tka = bitcast[addr[tk], i64];
        expr rt: io::runtime = addr[tk];
        pipe_test["tasks", rt, tka, 0];

        mut log: array[u8, 16];
        set deref[bitcast[addr[log[0]], rawptr], i64] = 0;
        expr la = bitcast[addr[log[0]], i64];
        expr a = io::async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return sleeper[tka, la, 240, 97]; }; }];
        expr b = io::async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return sleeper[tka, la, 80, 98]; }; }];
        expr c = io::async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return sleeper[tka, la, 160, 99]; }; }];
        io::await[i64][rt, a] + io::await[i64][rt, b] + io::await[i64][rt, c];
        io::print[" | sleep order "];
        over[i = 0 until 3] { io::print[deref[bitcast[la + 8 + i, rawptr], u8] as char]; };

        expr t0 = tasks::now_ns[];
        expr x = io::async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return sleeper[tka, la, 100, 120]; }; }];
        expr y = io::async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return sleeper[tka, la, 100, 121]; }; }];
        expr z = io::async[i64][rt, closure[value[tka], value[la]][] return[i64] { @unsafe { return sleeper[tka, la, 100, 122]; }; }];
        io::await[i64][rt, x] + io::await[i64][rt, y] + io::await[i64][rt, z];
        expr ms = (tasks::now_ns[] - t0) / 1000000;
        if[ms >= 100 && ms < 250] {
            io::print[" | overlap ok\n"];
        } else {
            io::print[" | overlap took ", ms, " ms\n"];
        };

        pipe_test["threaded", addr[th], bitcast[addr[th], i64], 1];
        io::print["\n"];
    };
}
