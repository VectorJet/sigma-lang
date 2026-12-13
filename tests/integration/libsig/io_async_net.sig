// Shared AsyncStream over Unix sockets: nonblocking retry, exact deadline
// retention, and the task runtime's cancellation-aware readiness waits.
// expect-out: unix echo 5 hello | deadline timeout | read canceled
// flags: -C internals
use[std::io];
use[handle from std::io::concurrency];
use[std::net];
use[std::fs::dir];
use[std::fs::error];

const ECHO_PATH: str = "/tmp/sigma-async-net-echo.sock";
const TIMEOUT_PATH: str = "/tmp/sigma-async-net-timeout.sock";
const CANCEL_PATH: str = "/tmp/sigma-async-net-cancel.sock";

func unix_server[h: handle, path: str] return[i64] {
    expr rt = h.runtime[];
    mut listener = net::unix_bind[path] catch[e] { return 0 - 1; };
    mut stream = listener.accept_on[rt] catch[e] { return 0 - 2; };
    mut buf: array[u8, 16];
    expr n = stream.read_on[rt, buf[..]] catch[e] { return 0 - 3; };
    stream.write_all_on[rt, buf[0 until (n as u64)]] catch[e] { return 0 - 4; };
    stream.close[];
    listener.close[];
    return n;
}

func unix_client[h: handle, path: str, out: i64] return[i64] {
    expr rt = h.runtime[];
    mut stream = net::unix_connect_deadline[rt, path, 0] catch[e] { return 0 - 1; };
    stream.write_all_on[rt, "hello"] catch[e] { return 0 - 2; };
    mut buf: array[u8, 16];
    expr n = net::read_exact[addr[stream], rt, buf[0 until 5], 0] catch[e] { return 0 - 3; };
    @unsafe {
        over[i = 0 until n] { set deref[bitcast[out + i, rawptr], u8] = buf[i]; };
    };
    stream.close[];
    return n;
}

func timeout_server[h: handle, path: str] return[i64] {
    expr rt = h.runtime[];
    mut listener = net::unix_bind[path] catch[e] { return 0 - 1; };
    mut stream = listener.accept_on[rt] catch[e] { return 0 - 2; };
    // Keep the peer open without sending data past the client's deadline.
    rt.sleep[100000000];
    stream.close[];
    listener.close[];
    return 1;
}

func timeout_client[h: handle, path: str] return[i64] {
    expr rt = h.runtime[];
    mut stream = net::unix_connect_deadline[rt, path, 0] catch[e] { return 0 - 1; };
    expr deadline = net::deadline_after_ms[20] catch[e] { return 0 - 2; };
    mut buf: array[u8, 8];
    match net::read_exact[addr[stream], rt, buf[..], deadline] {
        Ok[n] => { stream.close[]; return 0 - 3; },
        Err[e] => {
            stream.close[];
            if[e == error::IOError.Timeout] { return 1; };
            return 0 - 4;
        },
    };
}

func cancel_server[h: handle, path: str] return[i64] {
    expr rt = h.runtime[];
    mut listener = net::unix_bind[path] catch[e] { return 0 - 1; };
    mut stream = listener.accept_on[rt] catch[e] { return 0 - 2; };
    rt.sleep[100000000];
    stream.close[];
    listener.close[];
    return 1;
}

func cancel_client[h: handle, path: str] return[i64] {
    expr rt = h.runtime[];
    mut stream = net::unix_connect_deadline[rt, path, 0] catch[e] { return 0 - 1; };
    mut buf: array[u8, 8];
    match stream.read_on[rt, buf[..]] {
        Ok[n] => { stream.close[]; return 0 - 2; },
        Err[e] => {
            stream.close[];
            if[e == error::IOError.Canceled] { return 1; };
            return 0 - 3;
        },
    };
}

func main[] {
    dir::remove_file[ECHO_PATH] catch[e] { 0 };
    dir::remove_file[TIMEOUT_PATH] catch[e] { 0 };
    dir::remove_file[CANCEL_PATH] catch[e] { 0 };
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr h = io::handle_of[rt];
    mut out: array[u8, 16];
    @unsafe {
        expr dst = bitcast[addr[out[0]], i64];
        expr echo = io::async_local[i64][addr[tk], closure[value[h], value[ECHO_PATH]][] return[i64] {
            return unix_server[h, ECHO_PATH];
        }];
        expr client = io::async_local[i64][addr[tk], closure[value[h], value[ECHO_PATH], value[dst]][] return[i64] {
            return unix_client[h, ECHO_PATH, dst];
        }];
        io::await[i64][rt, echo];
        expr got = io::await[i64][rt, client];
        io::print["unix echo ", got, " "];
        over[i = 0 until got] { io::print[out[i] as char]; };

        expr server = io::async_local[i64][addr[tk], closure[value[h], value[TIMEOUT_PATH]][] return[i64] {
            return timeout_server[h, TIMEOUT_PATH];
        }];
        expr reader = io::async_local[i64][addr[tk], closure[value[h], value[TIMEOUT_PATH]][] return[i64] {
            return timeout_client[h, TIMEOUT_PATH];
        }];
        expr timed = io::await[i64][rt, reader];
        io::await[i64][rt, server];
        if[timed == 1] { io::print[" | deadline timeout | "]; } else { io::print[" | deadline failed ", timed, "\n"]; };

        expr cserver = io::async_local[i64][addr[tk], closure[value[h], value[CANCEL_PATH]][] return[i64] {
            return cancel_server[h, CANCEL_PATH];
        }];
        expr creader = io::async_local[i64][addr[tk], closure[value[h], value[CANCEL_PATH]][] return[i64] {
            return cancel_client[h, CANCEL_PATH];
        }];
        // Outside a task, sleep blocks the scheduler thread; advance the
        // ready queue until the client is parked in its socket read.
        rt.yield_now[];
        rt.yield_now[];
        expr canceled = io::cancel[i64][rt, creader];
        io::await[i64][rt, cserver];
        if[canceled == 1] { io::print["read canceled\n"]; } else { io::print["read cancellation failed\n"]; };

    };
    tk.deinit[];
    dir::remove_file[ECHO_PATH] catch[e] { 0 };
    dir::remove_file[TIMEOUT_PATH] catch[e] { 0 };
    dir::remove_file[CANCEL_PATH] catch[e] { 0 };
}
