// io::endpoint + io::async_local: a pipe used through the task runtime as a
// writer and a reader by plain (non-isolated) task closures; the reading
// task suspends on the empty pipe while the writing task (same thread)
// sleeps, then writes lines with the writer API. Tasks may print.
// expect-out: [producer sleeping]
// expect-out: got 3 lines: alpha|beta|gamma|
use[std::io];
use[std::io::reader];
use[std::io::writer];
use[std::platform::syscall::calls];

// the runtime at address a
func unsafe_tasks[a: i64] return[io::runtime] {
    @unsafe {
        return bitcast[a, ptr[io::tasks]];
    };
}

func main[] {
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    mut fds: array[i32, 2];
    @unsafe { calls::sys_pipe2[bitcast[addr[fds[0]], i64], 0]; };
    expr rfd = fds[0] as i64;
    expr wfd = fds[1] as i64;
    mut buf: array[u8, 256];
    mut n: i64 = 0;
    // task closures outlive this statement (they run when awaited), so they
    // capture addresses by value rather than borrowing
    mut ta: i64 = 0;
    mut ba: i64 = 0;
    @unsafe {
        set ta = bitcast[addr[tk], i64];
        set ba = bitcast[addr[buf[0]], i64];
    };
    expr c = io::async_local[i64][addr[tk], closure[value[ta], value[ba], value[rfd]][] return[i64] {
        expr t = unsafe_tasks[ta];
        mut ep = io::endpoint_new[t, rfd];
        expr r = io::endpoint_reader[addr[ep]];
        mut got: i64 = 0;
        limit {
            mut k: i64 = 0;
            @unsafe {
                match r.read_some[ba + got, 64] {
                    Ok[m] => { set k = m; },
                    Err[e] => { set k = 0; },
                };
            };
            if[k == 0] { break; };
            set got += k;
        };
        return got;
    }];
    expr p = io::async_local[i64][addr[tk], closure[value[ta], value[wfd]][] return[i64] {
        expr t = unsafe_tasks[ta];
        mut ep = io::endpoint_new[t, wfd];
        expr w = io::endpoint_writer[addr[ep]];
        io::print["[producer sleeping]\n"];
        t.sleep[10000000];
        @unsafe {
            w.write_all[bitcast[addr["alpha\nbeta\n"[0]], i64], 11];
            t.sleep[5000000];
            w.write_all[bitcast[addr["gamma\n"[0]], i64], 6];
            calls::sys_close[wfd];
        };
        return 0;
    }];
    set n = io::await[i64][rt, c];
    io::await[i64][rt, p];
    mut lines: i64 = 0;
    over[i = 0 until n] { if[buf[i] == 10 as u8] { set lines += 1; }; };
    io::print["got ", lines, " lines: "];
    over[i = 0 until n] {
        if[buf[i] == 10 as u8] { io::print["|"]; } else { io::print[buf[i] as char]; };
    };
    io::print["\n"];
    @unsafe { calls::sys_close[rfd]; };
}
