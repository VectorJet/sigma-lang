// Cancellation tokens through io::cancelable: one token cancels several
// tasks parked in socket reads and a sleep; a fired token makes TLS connect
// and DNS lookup return Canceled; another OS thread cancels a blocking read
// on the threaded runtime; the wrapped runtime still runs uncanceled work.
// expect-out: plain ok | tasks canceled 2 sleep early | tls canceled | dns canceled | thread canceled | clone ok
// flags: -C internals
use[std::io];
use[handle from std::io::concurrency];
use[std::net];
use[std::net::resolve];
use[std::thread];
use[std::fs::error];
use[std::io::threaded];

func reader[h: handle, sp: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut s = deref[bitcast[sp, ptr[net::UdpSocket]]];
        mut buf: array[u8, 8];
        match s.recv_on[rt, buf[..]] {
            Ok[n] => { return 0 - 1; },
            Err[e] => {
                if[e == error::IOError.Canceled] { return 1; };
                return 0 - 2;
            },
        };
    };
}

func sleeper[h: handle] return[i64] {
    expr rt = h.runtime[];
    expr t0 = io::now_ns[];
    rt.sleep[2000000000];
    if[io::now_ns[] - t0 < 1000000000] { return 1; };
    return 0;
}

func main[] {
    mut tk = io::tasks_new[];
    expr base: io::runtime = addr[tk];
    mut tok = io::cancel_token_new[] catch[e] { io::print["token failed\n"]; return; };
    mut crt = io::cancelable[base, tok];
    expr rt: io::runtime = addr[crt];
    expr h = io::handle_of[rt];
    expr lo = net::socket_addr_v4[net::ipv4_loopback[], 0];

    // Uncanceled work runs normally through the wrapper.
    mut a = net::udp_bind[lo] catch[e] { io::print["bind failed\n"]; return; };
    expr aa = a.local_addr[] catch[e] { return; };
    a.send_to_on[rt, "x" as slice[u8], aa] catch[e] { io::print["send failed\n"]; return; };
    mut one: array[u8, 4];
    expr got = a.recv_on[rt, one[..]] catch[e] { io::print["recv failed\n"]; return; };
    if[got == 1] { io::print["plain ok"]; };

    mut b = net::udp_bind[lo] catch[e] { io::print["bind failed\n"]; return; };
    @unsafe {
        expr ap = bitcast[addr[a], i64];
        expr bp = bitcast[addr[b], i64];
        expr r1 = io::async_local[i64][addr[tk], closure[value[h], value[ap]][] return[i64] { return reader[h, ap]; }];
        expr r2 = io::async_local[i64][addr[tk], closure[value[h], value[bp]][] return[i64] { return reader[h, bp]; }];
        expr s1 = io::async_local[i64][addr[tk], closure[value[h]][] return[i64] { return sleeper[h]; }];
        base.yield_now[];
        base.yield_now[];
        tok.cancel[];
        expr c = io::await[i64][base, r1] + io::await[i64][base, r2];
        expr early = io::await[i64][base, s1];
        io::print[" | tasks canceled ", c];
        if[early == 1] { io::print[" sleep early"]; } else { io::print[" sleep full"]; };
    };

    match net::tls_connect_with_roots_on[rt, "localhost", "1", 0, ""] {
        Ok[t] => { mut tt = t; tt.close[]; io::print[" | tls connected?"]; },
        Err[e] => { if[e == net::TlsError.Canceled] { io::print[" | tls canceled"]; } else { io::print[" | tls ", @tagName[e]]; }; },
    };
    match resolve::lookup_host_on[rt, "no-such-host.invalid", 80, 0] {
        Ok[l] => { io::print[" | dns resolved?"]; },
        Err[e] => { if[e == resolve::ResolveError.Canceled] { io::print[" | dns canceled"]; } else { io::print[" | dns ", @tagName[e]]; }; },
    };
    a.close[];
    b.close[];
    tok.close[];
    tk.deinit[];

    // Another OS thread fires the token while this thread blocks in a read.
    mut th = io::threaded_new[];
    expr tbase: io::runtime = addr[th];
    mut tok2 = io::cancel_token_new[] catch[e] { io::print["token failed\n"]; return; };
    mut tcrt = io::cancelable[tbase, tok2];
    expr trt: io::runtime = addr[tcrt];
    mut s = net::udp_bind[lo] catch[e] { io::print["bind failed\n"]; return; };
    expr shared = tok2.clone[];
    expr t = thread::spawn[closure[value[shared]][] {
        threaded::sleep_ns[20000000];
        shared.cancel[];
        shared.close[];
    }];
    mut buf: array[u8, 8];
    match s.recv_on[trt, buf[..]] {
        Ok[n] => { io::print[" | thread read data?"]; },
        Err[e] => { if[e == error::IOError.Canceled] { io::print[" | thread canceled"]; } else { io::print[" | thread wrong"]; }; },
    };
    thread::join[t];
    if[tok2.is_canceled[]] { io::print[" | clone ok\n"]; } else { io::print[" | clone lost\n"]; };
    s.close[];
    tok2.close[];
}
