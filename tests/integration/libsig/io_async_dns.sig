// Runtime-backed DNS stub: a fake nameserver task answers an A query over
// UDP, then sets TC so the client retries over TCP on the same port; a
// silent nameserver hits the overall deadline; a parked lookup is canceled.
// expect-out: udp 10.1.2.3 | tcp fallback 10.4.5.6 | dns timeout | dns canceled
// flags: -C internals
use[std::io];
use[handle from std::io::concurrency];
use[std::net];
use[std::net::resolve];
use[std::fs::error];

// Echo the question and append one A answer (or set TC with no answer).
func build_reply[q: slice[u8], qn: i64, truncated: bool, ip: array[u8, 4], out: mut slice[u8]] return[i64] {
    over[i = 0 until (qn as u64)] { set out[i] = q[i]; };
    if[truncated] {
        set out[2] = 0x83;
        set out[3] = 0x80;
        return qn;
    };
    set out[2] = 0x81;
    set out[3] = 0x80;
    set out[6] = 0;
    set out[7] = 1;
    mut ans: array[u8, 16] = [0xc0, 0x0c, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, ip[0], ip[1], ip[2], ip[3]];
    over[i = 0 until 16] { set out[qn + (i as i64)] = ans[i]; };
    return qn + 16;
}

func udp_ns[h: handle, sp: i64, truncate: bool] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut s = deref[bitcast[sp, ptr[net::UdpSocket]]];
        mut q: array[u8, 512];
        mut out: array[u8, 600];
        mut peer = net::socket_addr_unspecified[];
        expr n = s.recv_from_on[rt, q[..], addr[peer]] catch[e] { return 0 - 1; };
        expr ip: array[u8, 4] = [10, 1, 2, 3];
        expr m = build_reply[q[..], n, truncate, ip, out[..]];
        s.send_to_on[rt, out[0 until (m as u64)], peer] catch[e] { return 0 - 2; };
        return 1;
    };
}

func tcp_ns[h: handle, lp: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut l = deref[bitcast[lp, ptr[net::TcpListener]]];
        mut c = l.accept_on[rt] catch[e] { return 0 - 1; };
        mut len: array[u8, 2];
        net::read_exact[addr[c], rt, len[..], 0] catch[e] { return 0 - 2; };
        expr qn = ((len[0] as i64) << 8) | (len[1] as i64);
        mut q: array[u8, 512];
        net::read_exact[addr[c], rt, q[0 until (qn as u64)], 0] catch[e] { return 0 - 3; };
        mut out: array[u8, 602];
        expr ip: array[u8, 4] = [10, 4, 5, 6];
        expr m = build_reply[q[0 until (qn as u64)], qn, false, ip, out[2 until 602]];
        set out[0] = ((m >> 8) & 255) as u8;
        set out[1] = (m & 255) as u8;
        net::write_all[addr[c], rt, out[0 until ((m + 2) as u64)], 0] catch[e] { return 0 - 4; };
        c.close[];
        return 1;
    };
}

func conf_for[ns: net::SocketAddr] return[resolve::ResolvConf] {
    mut conf = resolve::default_resolv[];
    set conf.ns[0] = ns;
    set conf.nns = 1;
    set conf.timeout_ms = 2000;
    set conf.attempts = 1;
    return conf;
}

func client[h: handle, ns: net::SocketAddr, deadline_ms: i64, out: i64] return[i64] {
    expr rt = h.runtime[];
    mut list = resolve::addr_list_new[];
    mut deadline: i64 = 0;
    if[deadline_ms > 0] { set deadline = net::deadline_after_ms[deadline_ms] catch[e] { return 0 - 9; }; };
    match resolve::dns_query_type_on[rt, deadline, conf_for[ns], ns, "svc.test", 80, 1, 0, addr[list]] {
        Ok[k] => {
            expr a = list.get[0];
            mut text: array[u8, 64];
            expr n = net::ip_addr_write[net::socket_addr_ip[a], text[..]];
            @unsafe { over[i = 0 until (n as u64)] { set deref[bitcast[out + (i as i64), rawptr], u8] = text[i]; }; };
            return n;
        },
        Err[e] => {
            if[e == resolve::ResolveError.Timeout] { return 0 - 100; };
            if[e == resolve::ResolveError.Canceled] { return 0 - 200; };
            return 0 - 1;
        },
    };
}

func show[label: str, n: i64, text: slice[u8]] {
    io::print[label];
    if[n > 0] { over[i = 0 until (n as u64)] { io::print[text[i] as char]; }; } else { io::print["failed ", n]; };
}

func main[] {
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr h = io::handle_of[rt];
    mut text: array[u8, 64];
    expr lo = net::socket_addr_v4[net::ipv4_loopback[], 0];

    mut udp = net::udp_bind[lo] catch[e] { io::print["bind failed\n"]; return; };
    expr ns = udp.local_addr[] catch[e] { io::print["addr failed\n"]; return; };
    mut tcp = net::tcp_bind[ns] catch[e] { io::print["tcp bind failed\n"]; return; };
    @unsafe {
        expr up = bitcast[addr[udp], i64];
        expr lp = bitcast[addr[tcp], i64];
        expr dst = bitcast[addr[text[0]], i64];
        expr s = io::async_local[i64][addr[tk], closure[value[h], value[up]][] return[i64] { return udp_ns[h, up, false]; }];
        expr c = io::async_local[i64][addr[tk], closure[value[h], value[ns], value[dst]][] return[i64] { return client[h, ns, 5000, dst]; }];
        expr n = io::await[i64][rt, c];
        io::await[i64][rt, s];
        show["udp ", n, text[..]];

        expr s2 = io::async_local[i64][addr[tk], closure[value[h], value[up]][] return[i64] { return udp_ns[h, up, true]; }];
        expr t2 = io::async_local[i64][addr[tk], closure[value[h], value[lp]][] return[i64] { return tcp_ns[h, lp]; }];
        expr c2 = io::async_local[i64][addr[tk], closure[value[h], value[ns], value[dst]][] return[i64] { return client[h, ns, 5000, dst]; }];
        expr n2 = io::await[i64][rt, c2];
        io::await[i64][rt, s2];
        io::await[i64][rt, t2];
        show[" | tcp fallback ", n2, text[..]];

        // Nobody answers: the overall 30 ms deadline wins over the 2 s timeout.
        expr c3 = io::async_local[i64][addr[tk], closure[value[h], value[ns], value[dst]][] return[i64] { return client[h, ns, 30, dst]; }];
        expr n3 = io::await[i64][rt, c3];
        if[n3 == 0 - 100] { io::print[" | dns timeout"]; } else { io::print[" | timeout failed ", n3]; };

        expr c4 = io::async_local[i64][addr[tk], closure[value[h], value[ns], value[dst]][] return[i64] { return client[h, ns, 0, dst]; }];
        rt.yield_now[];
        rt.yield_now[];
        expr n4 = io::cancel[i64][rt, c4];
        if[n4 == 0 - 200] { io::print[" | dns canceled\n"]; } else { io::print[" | cancel failed ", n4, "\n"]; };
    };
    tcp.close[];
    udp.close[];
    tk.deinit[];
}
