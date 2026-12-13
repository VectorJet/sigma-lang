// Linux abstract-namespace Unix sockets: blocking and runtime-backed
// connect, echo, exclusive names (a second bind fails while the first is
// live, and the name is free again after close), embedded NUL bytes, no
// filesystem entry, and length validation.
// expect-out: abstract echo 5 hello | in use | rebound | nul name ok | no file | too long | empty
// flags: -C internals
use[std::io];
use[handle from std::io::concurrency];
use[std::net];
use[std::fs::stat];
use[std::fs::error];
use[std::platform::syscall::calls];

// Unique per process: the three target runs share one network namespace.
func make_name[buf: mut slice[u8], tag: str] return[u64] {
    expr prefix = "sigma-abstract-" as slice[u8];
    mut n: u64 = 0;
    over[i = 0 until prefix.len] { set buf[n] = prefix[i]; set n += 1; };
    over[i = 0 until tag.len] { set buf[n] = tag[i]; set n += 1; };
    set buf[n] = 45;
    set n += 1;
    mut pid = calls::sys_getpid[];
    mut digits: array[u8, 20];
    mut d: u64 = 0;
    limit[pid > 0 || d == 0] {
        set digits[d] = (48 + pid % 10) as u8;
        set d += 1;
        set pid = pid / 10;
    };
    limit[d > 0] { set d -= 1; set buf[n] = digits[d]; set n += 1; };
    return n;
}

func server[h: handle, listener_p: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut listener = deref[bitcast[listener_p, ptr[net::UnixListener]]];
        mut stream = listener.accept_on[rt] catch[e] { return 0 - 1; };
        mut buf: array[u8, 16];
        expr n = stream.read_on[rt, buf[..]] catch[e] { return 0 - 2; };
        stream.write_all_on[rt, buf[0 until (n as u64)]] catch[e] { return 0 - 3; };
        stream.close[];
        return n;
    };
}

func client[h: handle, name_p: i64, name_len: i64, out: i64] return[i64] {
    expr rt = h.runtime[];
    mut stream: net::UnixStream;
    @unsafe {
        expr name = view[bitcast[name_p, ptr[u8]], name_len] as str;
        set stream = net::unix_connect_abstract_deadline[rt, name, 0] catch[e] { return 0 - 1; };
    };
    stream.write_all_on[rt, "hello"] catch[e] { return 0 - 2; };
    mut buf: array[u8, 16];
    expr n = net::read_exact[addr[stream], rt, buf[0 until 5], 0] catch[e] { return 0 - 3; };
    @unsafe {
        over[i = 0 until n] { set deref[bitcast[out + i, rawptr], u8] = buf[i]; };
    };
    stream.close[];
    return n;
}

func main[] {
    mut nb: array[u8, 64];
    expr name_len = make_name[nb[..], "echo"];
    expr name = nb[0 until name_len] as str;
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr h = io::handle_of[rt];

    mut listener = net::unix_bind_abstract[name] catch[e] { io::print["bind failed\n"]; return; };
    mut out: array[u8, 16];
    @unsafe {
        expr lp = bitcast[addr[listener], i64];
        expr dst = bitcast[addr[out[0]], i64];
        expr s = io::async_local[i64][addr[tk], closure[value[h], value[lp]][] return[i64] {
            return server[h, lp];
        }];
        expr np = bitcast[addr[nb[0]], i64];
        expr nl = name_len as i64;
        expr c = io::async_local[i64][addr[tk], closure[value[h], value[np], value[nl], value[dst]][] return[i64] {
            return client[h, np, nl, dst];
        }];
        expr got = io::await[i64][rt, c];
        io::await[i64][rt, s];
        io::print["abstract echo ", got, " "];
        over[i = 0 until got] { io::print[out[i] as char]; };
    };

    // The name is exclusive while bound.
    match net::unix_bind_abstract[name] {
        Ok[l] => { io::print[" | rebind allowed?"]; l.close[]; },
        Err[e] => { io::print[" | in use"]; },
    };
    // A blocking connect reaches the still-bound listener's backlog.
    mut queued = net::unix_connect_abstract[name] catch[e] { io::print[" | connect failed\n"]; return; };
    queued.close[];
    listener.close[];
    // Closing the last socket releases the name at once; nothing to unlink.
    match net::unix_connect_abstract[name] {
        Ok[s] => { io::print[" | stale name"]; s.close[]; },
        Err[e] => {},
    };
    mut again = net::unix_bind_abstract[name] catch[e] { io::print[" | rebind failed\n"]; return; };
    io::print[" | rebound"];
    again.close[];

    // Abstract names are byte strings: an embedded NUL is part of the name,
    // and "a\0b" differs from "a".
    mut nul: array[u8, 64];
    expr blen = make_name[nul[..], "nul"];
    expr base = nul[0 until blen] as str;
    set nul[blen] = 0;
    set nul[blen + 1] = 120;
    expr with_nul = nul[0 until (blen + 2)] as str;
    mut l1 = net::unix_bind_abstract[with_nul] catch[e] { io::print[" | nul bind failed\n"]; return; };
    mut l2 = net::unix_bind_abstract[base] catch[e] { io::print[" | prefix bind failed\n"]; return; };
    mut s1 = net::unix_connect_abstract[with_nul] catch[e] { io::print[" | nul connect failed\n"]; return; };
    io::print[" | nul name ok"];
    s1.close[];
    l1.close[];
    l2.close[];

    // No filesystem entry is created under the name.
    if[stat::exists[name]] { io::print[" | file exists"]; } else { io::print[" | no file"]; };

    mut long: array[u8, 108];
    over[i = 0 until 108] { set long[i] = 97; };
    match net::unix_bind_abstract[long[..] as str] {
        Ok[l] => { io::print[" | long accepted"]; l.close[]; },
        Err[e] => {
            if[e == error::IOError.InvalidInput] { io::print[" | too long"]; } else { io::print[" | long wrong error"]; };
        },
    };
    match net::unix_connect_abstract[""] {
        Ok[s] => { io::print[" | empty accepted\n"]; s.close[]; },
        Err[e] => {
            if[e == error::IOError.InvalidInput] { io::print[" | empty\n"]; } else { io::print[" | empty wrong error\n"]; };
        },
    };
    tk.deinit[];
}
