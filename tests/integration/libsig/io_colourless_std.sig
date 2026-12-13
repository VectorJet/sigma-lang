// std::net, std::fs and std::process through a runtime: on io::tasks (one
// thread) a TCP server task and a client task echo through loopback, a
// pipe reader task waits for a writer task, and a task waits for a child
// process while another task keeps counting; every wait suspends only its
// task. A canceled accept_on gives IOError.Canceled.
// expect-out: tcp echo 5 hello | pipe 3 abc | child 7 ticks ok | accept canceled
// flags: -C internals
use[std::io];
use[std::net];
use[std::fs::file];
use[std::fs::error];
use[std::process::cmd];
use[std::platform::syscall::calls];

func server[h: io::handle, port_cell: i64] return[i64] {
    expr rt = h.runtime[];
    mut l = net::tcp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]] catch[e] { return 0 - 1; };
    expr bound = l.local_addr[] catch[e] { return 0 - 2; };
    @unsafe { set deref[bitcast[port_cell, rawptr], i64] = net::socket_addr_port[bound] as i64; };
    mut s = l.accept_on[rt] catch[e] { return 0 - 3; };
    mut buf: array[u8, 16];
    expr n = s.read_on[rt, buf[0 until 16]] catch[e] { return 0 - 4; };
    s.write_all_on[rt, buf[0 until (n as u64)]] catch[e] { 0 };
    s.close[];
    l.close[];
    return n;
}

func client[h: io::handle, port_cell: i64, out: i64] return[i64] {
    expr rt = h.runtime[];
    mut port: i64 = 0;
    limit[port == 0] {
        rt.yield_now[];
        @unsafe { set port = deref[bitcast[port_cell, rawptr], i64]; };
    };
    expr deadline = net::deadline_after_ms[5000] catch[e] { return 0 - 1; };
    mut c = net::tcp_connect_deadline_on[rt, net::socket_addr_v4[net::ipv4_loopback[], port as u16], deadline] catch[e] { return 0 - 1; };
    c.write_all_on[rt, "hello"] catch[e] { 0 };
    mut buf: array[u8, 16];
    expr n = c.read_on[rt, buf[0 until 16]] catch[e] { return 0 - 2; };
    @unsafe {
        over[i = 0 until n] { set deref[bitcast[out + i, rawptr], u8] = buf[i]; };
    };
    c.close[];
    return n;
}

func pipe_reader[h: io::handle, fd: i64, out: i64] return[i64] {
    expr rt = h.runtime[];
    mut buf: array[u8, 8];
    expr n = file::read_on[rt, fd, buf[0 until 8]] catch[e] { return 0 - 1; };
    @unsafe {
        over[i = 0 until n] { set deref[bitcast[out + i, rawptr], u8] = buf[i]; };
    };
    return n;
}

func pipe_writer[h: io::handle, fd: i64] return[i64] {
    expr rt = h.runtime[];
    rt.sleep[10000000];
    return file::write_all_on[rt, fd, "abc"] catch[e] { 0 - 1 };
}

func child_waiter[h: io::handle] return[i64] {
    expr rt = h.runtime[];
    mut c = cmd::new[];
    c.arg["/bin/sh"];
    c.arg["-c"];
    c.arg["sleep 0.05; exit 7"];
    expr pid = c.spawn[] catch[e] { return 0 - 1; };
    c.deinit[];
    return cmd::wait_code_on[rt, pid] catch[e] { 0 - 2 };
}

func ticker[h: io::handle] return[i64] {
    expr rt = h.runtime[];
    mut n: i64 = 0;
    over[i = 0 until 5] {
        rt.sleep[5000000];
        set n += 1;
    };
    return n;
}

func lonely_accept[h: io::handle] return[i64] {
    expr rt = h.runtime[];
    mut l = net::tcp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]] catch[e] { return 0 - 1; };
    match l.accept_on[rt] {
        Ok[s] => { s.close[]; l.close[]; return 0; },
        Err[e] => {
            l.close[];
            if[e == error::IOError.Canceled] { return 1; };
            return 2;
        },
    };
}

func main[] {
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr h = io::handle_of[rt];
    mut port: i64 = 0;
    mut got: array[u8, 16];
    @unsafe {
        expr pc = bitcast[addr[port], i64];
        expr ga = bitcast[addr[got[0]], i64];
        expr sv = io::async_local[i64][addr[tk], closure[value[h], value[pc]][] return[i64] { return server[h, pc]; }];
        expr cl = io::async_local[i64][addr[tk], closure[value[h], value[pc], value[ga]][] return[i64] { return client[h, pc, ga]; }];
        io::await[i64][rt, sv];
        expr n = io::await[i64][rt, cl];
        io::print["tcp echo ", n, " "];
        over[i = 0 until n] { io::print[got[i] as char]; };

        mut fds: array[i32, 2];
        calls::sys_pipe2[bitcast[addr[fds[0]], i64], 0];
        expr rfd = fds[0] as i64;
        expr wfd = fds[1] as i64;
        expr pr = io::async_local[i64][addr[tk], closure[value[h], value[rfd], value[ga]][] return[i64] { return pipe_reader[h, rfd, ga]; }];
        expr pw = io::async_local[i64][addr[tk], closure[value[h], value[wfd]][] return[i64] { return pipe_writer[h, wfd]; }];
        io::await[i64][rt, pw];
        expr pn = io::await[i64][rt, pr];
        io::print[" | pipe ", pn, " "];
        over[i = 0 until pn] { io::print[got[i] as char]; };
        calls::sys_close[rfd];
        calls::sys_close[wfd];

        expr cw = io::async_local[i64][addr[tk], closure[value[h]][] return[i64] { return child_waiter[h]; }];
        expr tc = io::async_local[i64][addr[tk], closure[value[h]][] return[i64] { return ticker[h]; }];
        io::print[" | child ", io::await[i64][rt, cw]];
        if[io::await[i64][rt, tc] == 5] { io::print[" ticks ok"]; };

        expr la = io::async_local[i64][addr[tk], closure[value[h]][] return[i64] { return lonely_accept[h]; }];
        rt.sleep[5000000];
        if[io::cancel[i64][rt, la] == 1] {
            io::print[" | accept canceled\n"];
        } else {
            io::print[" | accept not canceled\n"];
        };
    };
    tk.deinit[];
}
