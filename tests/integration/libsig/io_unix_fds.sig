// Unix socket peer credentials and SCM_RIGHTS descriptor passing: blocking
// and runtime-backed send/recv, a passed descriptor still reaching its
// socket, truncation (extra descriptors closed, nothing leaked), a deadline
// on an idle recv_fds, and argument validation.
// expect-out: cred ok | passed 1 fd 4 bytes | via fd z | async 2 fds | truncated 1 kept | fds ok | timeout | empty rejected
// flags: -C internals
use[std::io];
use[handle from std::io::concurrency];
use[std::net];
use[std::fs::dir];
use[std::fs::file];
use[std::fs::error];
use[std::collections::text];
use[std::platform::syscall::calls];

func open_fds[] return[i64] {
    match dir::list["/proc/self/fd"] {
        Ok[s] => {
            mut n: i64 = 0;
            over[i = 0 until s.len] { if[s[i] == 10] { set n += 1; }; };
            if[s.len > 0 && s[s.len - 1] != 10] { set n += 1; };
            text::free[s];
            return n;
        },
        Err[e] => { return 0 - 1; },
    };
}

func async_sender[h: handle, sp: i64, f1: i64, f2: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut s = deref[bitcast[sp, ptr[net::UnixStream]]];
        mut fds: array[i64, 2] = [f1, f2];
        expr n = s.send_fds_deadline[rt, "ab" as slice[u8], fds[..], 0] catch[e] { return 0 - 1; };
        return n;
    };
}

func async_receiver[h: handle, sp: i64, out: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut s = deref[bitcast[sp, ptr[net::UnixStream]]];
        mut buf: array[u8, 8];
        mut fds: array[i64, 4];
        expr d = net::deadline_after_ms[5000] catch[e] { return 0 - 1; };
        expr r = s.recv_fds_deadline[rt, buf[..], fds[..], d] catch[e] { return 0 - 2; };
        over[i = 0 until (r.fds as u64)] { set deref[bitcast[out + (i as i64) * 8, rawptr], i64] = fds[i]; };
        return r.fds;
    };
}

func main[] {
    expr base = open_fds[];
    mut pair = net::unix_pair[] catch[e] { io::print["pair failed\n"]; return; };
    mut a = pair[0];
    mut b = pair[1];

    expr cred = a.peer_cred[] catch[e] { io::print["cred failed\n"]; return; };
    if[cred.pid == calls::sys_getpid[] && cred.uid == calls::sys_getuid[] && cred.gid == calls::sys_getgid[]] {
        io::print["cred ok"];
    } else {
        io::print["cred mismatch"];
    };

    // Pass one end of a second pair; writing through the received
    // descriptor must arrive at the other end.
    mut other = net::unix_pair[] catch[e] { io::print["pair failed\n"]; return; };
    mut o0 = other[0];
    mut o1 = other[1];
    mut send: array[i64, 1] = [o1.raw_fd[]];
    a.send_fds["data" as slice[u8], send[..]] catch[e] { io::print[" | send failed\n"]; return; };
    mut buf: array[u8, 16];
    mut got: array[i64, 4];
    expr r = b.recv_fds[buf[..], got[..]] catch[e] { io::print[" | recv failed\n"]; return; };
    io::print[" | passed ", r.fds, " fd ", r.bytes, " bytes"];
    file::write[got[0], "z" as slice[u8]] catch[e] { io::print[" | write failed\n"]; return; };
    mut one: array[u8, 1];
    o0.read[one[..]] catch[e] { io::print[" | read failed\n"]; return; };
    io::print[" | via fd ", one[0] as char];
    file::close[got[0]];

    // The same through the task runtime.
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr h = io::handle_of[rt];
    mut recvd: array[i64, 4];
    @unsafe {
        expr ap = bitcast[addr[a], i64];
        expr bp = bitcast[addr[b], i64];
        expr dst = bitcast[addr[recvd[0]], i64];
        expr f1 = o0.raw_fd[];
        expr f2 = o1.raw_fd[];
        expr rx = io::async_local[i64][addr[tk], closure[value[h], value[bp], value[dst]][] return[i64] {
            return async_receiver[h, bp, dst];
        }];
        expr tx = io::async_local[i64][addr[tk], closure[value[h], value[ap], value[f1], value[f2]][] return[i64] {
            return async_sender[h, ap, f1, f2];
        }];
        io::await[i64][rt, tx];
        expr n = io::await[i64][rt, rx];
        io::print[" | async ", n, " fds"];
        over[i = 0 until (n as u64)] { file::close[recvd[i]]; };
    };

    // Three descriptors into room for one: one kept, two closed for us.
    mut three: array[i64, 3] = [o0.raw_fd[], o1.raw_fd[], o0.raw_fd[]];
    a.send_fds["t" as slice[u8], three[..]] catch[e] { io::print[" | send3 failed\n"]; return; };
    mut room: array[i64, 1];
    expr t = b.recv_fds[buf[..], room[..]] catch[e] { io::print[" | recv3 failed\n"]; return; };
    if[t.truncated] { io::print[" | truncated ", t.fds, " kept"]; } else { io::print[" | not truncated"]; };
    file::close[room[0]];

    // An idle recv_fds hits its deadline.
    expr d = net::deadline_after_ms[20] catch[e] { 0 };
    match b.recv_fds_deadline[rt, buf[..], room[..], d] {
        Ok[x] => { io::print[" | no timeout"]; },
        Err[e] => {
            o0.close[];
            o1.close[];
            a.close[];
            b.close[];
            tk.deinit[];
            if[open_fds[] == base] { io::print[" | fds ok"]; } else { io::print[" | fds leaked ", base, " -> ", open_fds[]]; };
            if[e == error::IOError.Timeout] { io::print[" | timeout"]; } else { io::print[" | wrong error"]; };
        },
    };

    // A payload byte is required for stream ancillary data.
    mut p2 = net::unix_pair[] catch[e] { io::print["pair failed\n"]; return; };
    mut c0 = p2[0];
    mut c1 = p2[1];
    mut fd1: array[i64, 1] = [c1.raw_fd[]];
    match c0.send_fds["" as slice[u8], fd1[..]] {
        Ok[n] => { io::print[" | empty accepted\n"]; },
        Err[e] => {
            if[e == error::IOError.InvalidInput] { io::print[" | empty rejected\n"]; } else { io::print[" | empty wrong\n"]; };
        },
    };
    c0.close[];
    c1.close[];
}
