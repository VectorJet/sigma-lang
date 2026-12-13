// End-to-end async TLS 1.3: a minimal in-test TLS 1.3 server (X25519,
// TLS_AES_128_GCM_SHA256, Ed25519 leaf under a private Ed25519 CA) runs as a
// task beside the client on one task runtime. The client handshakes with
// tls_connect_with_roots_on (every record suspends through the runtime),
// exchanges application data through the AsyncStream helpers, and sees the
// server's close_notify as EOF. Then: a handshake against a silent peer hits
// its deadline, a parked handshake is canceled, and a wrong trust root fails
// certificate validation. Last, the same server on a thread answers an HTTP
// request, read through http::do_stream and do_stream_wait over HTTPS.
// expect-out: tls echo 11 hello async | eof 0 | handshake timeout | handshake canceled | bad root rejected
// expect-out: https stream 200 hello-https | https wait 200 hello-https
// flags: -C internals
use[std::io];
use[handle from std::io::concurrency];
use[std::net];
use[std::http];
use[std::thread];
use[std::fs::error];
use[std::crypto::tls13];
use[std::crypto::hex];
use[std::crypto::hash];
use[std::crypto::x25519];
use[std::crypto::ed25519];
use[std::crypto::random];

// Private test PKI (Ed25519, valid 2020-2120). The leaf has SAN
// DNS:localhost + IP:127.0.0.1, EKU serverAuth, and is issued by CA_PEM.
const CA_PEM: str = "-----BEGIN CERTIFICATE-----\nMIIBVzCCAQmgAwIBAgIUUTnnhSkWOZq+zHaXsFsTu5fsqQIwBQYDK2VwMBgxFjAU\nBgNVBAMMDXNpZ21hLXRlc3QtY2EwIBcNMjAwMTAxMDAwMDAwWhgPMjEyMDAxMDEw\nMDAwMDBaMBgxFjAUBgNVBAMMDXNpZ21hLXRlc3QtY2EwKjAFBgMrZXADIQCWaM5/\nYRrk2Ao48TMx0/h/+ui6tvDBJ4cBXI7vlekpWKNjMGEwHQYDVR0OBBYEFEF9WxM+\nw74M816D1V7mzxZAl2UeMB8GA1UdIwQYMBaAFEF9WxM+w74M816D1V7mzxZAl2Ue\nMA8GA1UdEwEB/wQFMAMBAf8wDgYDVR0PAQH/BAQDAgEGMAUGAytlcANBACTn/IYW\n6Bk0L3tiyIsj309jrVemk0ES2qMkWWx+vmECdd9fB6BTY01z2VDw9WXQG51ZKv+P\nUYtyK6sB5knNAAc=\n-----END CERTIFICATE-----\n";

const LEAF_DER_HEX: str = "3082018330820135a0030201020214356f4bf578e4dffcb678d6b983b9aa1e09df66fb300506032b657030183116301406035504030c0d7369676d612d746573742d63613020170d3230303130313030303030305a180f32313230303130313030303030305a30143112301006035504030c096c6f63616c686f7374302a300506032b65700321009d93b64c498046f69c51ce5b7232a948eac62894e2cc82ddb453687d9da8e83da3819230818f300c0603551d130101ff04023000300e0603551d0f0101ff04040302078030130603551d25040c300a06082b06010505070301301a0603551d110413301182096c6f63616c686f737487047f000001301d0603551d0e0416041423be5910a9c7d1a0a60d1c0608639b0075838f36301f0603551d23041830168014417d5b133ec3be0cf35e83d55ee6cf164097651e300506032b6570034100003c0dddf8267abee680d430335428a6b429d4f0aad16feb94a66ac62d0d2953c802c155451b2aada205c99c2480b8f0fb16461e90cf227a3876b89364719a0f";

const LEAF_SEED_HEX: str = "ae5de40ac9d8035d3eb4d7370653b380ed7d9a68b3b80e2a6a126dd2fb823fff";

func put16[b: mut slice[u8], at: i64, v: i64] {
    set b[at]     = ((v >> 8) & 255) as u8;
    set b[at + 1] = (v & 255) as u8;
}

func put24[b: mut slice[u8], at: i64, v: i64] {
    set b[at]     = ((v >> 16) & 255) as u8;
    set b[at + 1] = ((v >> 8) & 255) as u8;
    set b[at + 2] = (v & 255) as u8;
}

func append[out: mut slice[u8], used: i64, data: slice[u8]] return[i64] {
    over[i = 0 until data.len] { set out[(used as u64) + i] = data[i]; };
    return used + (data.len as i64);
}

func sha256[data: slice[u8], out: mut slice[u8]] {
    hash::digest[hash::Algorithm.Sha256, data, out];
}

// Read one TLS record (header + body) into rec; the record length.
func read_record[
    rt: noescape io::runtime,
    s: mut net::TcpStream,
    rec: mut slice[u8],
] return[i64!error::IOError] {
    net::read_exact[addr[s], rt, rec[0 until 5], 0]?;
    expr len = ((rec[3] as i64) << 8) | (rec[4] as i64);
    if[len < 1 || len + 5 > (rec.len as i64)] { return Err[error::IOError.InvalidInput]; };
    net::read_exact[addr[s], rt, rec[5 until ((len + 5) as u64)], 0]?;
    return Ok[len + 5];
}

// Seal one handshake message under key and send it; appends it to the transcript.
func send_hs[
    rt: noescape io::runtime,
    s: mut net::TcpStream,
    key: mut tls13::TrafficKey,
    msg: slice[u8],
    transcript: mut slice[u8],
    tlen: i64,
] return[i64] {
    mut rec: array[u8, 1024];
    expr n = tls13::record_seal[key, 22, msg, rec[..]] catch[e] { return 0 - 1; };
    net::write_all[addr[s], rt, rec[0 until (n as u64)], 0] catch[e] { return 0 - 1; };
    return append[transcript, tlen, msg];
}

// Server side of one TLS 1.3 connection: handshake, answer one application
// record (echo it, or send reply when non-empty), then close_notify. Returns
// the received length, or a negative step. Buffers are sized for this test's
// small client records.
func tls_server_conn[rt: noescape io::runtime, s: mut net::TcpStream, reply: slice[u8]] return[i64] {
    mut rec: array[u8, 2048];
    mut transcript: array[u8, 4096];
    mut tlen: i64 = 0;

    // ClientHello: legacy_session_id and the trailing X25519 key share.
    expr chlen = read_record[rt, s, rec[..]] catch[e] { return 0 - 1; };
    if[rec[0] != 22 || rec[5] != 1] { return 0 - 2; };
    expr ch = rec[5 until (chlen as u64)];
    if[ch[38] != 32] { return 0 - 3; };
    mut sid: array[u8, 32];
    over[i = 0 until 32] { set sid[i] = ch[39 + i]; };
    mut client_pub: array[u8, 32];
    over[i = 0 until 32] { set client_pub[i] = ch[ch.len - 32 + (i as u64)]; };
    set tlen = append[transcript[..], tlen, ch];

    // ServerHello.
    mut sk: array[u8, 32];
    mut pk: array[u8, 32];
    x25519::keypair[sk[..], pk[..]] catch[e] { return 0 - 4; };
    mut sh: array[u8, 128];
    set sh[0] = 2;
    put16[sh[..], 4, 0x0303];
    random::fill[sh[6 until 38]] catch[e] { return 0 - 4; };
    set sh[38] = 32;
    over[i = 0 until 32] { set sh[39 + i] = sid[i]; };
    put16[sh[..], 71, 0x1301];
    set sh[73] = 0;
    put16[sh[..], 74, 46];
    put16[sh[..], 76, 43];
    put16[sh[..], 78, 2];
    put16[sh[..], 80, 0x0304];
    put16[sh[..], 82, 51];
    put16[sh[..], 84, 36];
    put16[sh[..], 86, 0x001d];
    put16[sh[..], 88, 32];
    over[i = 0 until 32] { set sh[90 + i] = pk[i]; };
    expr shlen: i64 = 122;
    put24[sh[..], 1, shlen - 4];
    mut shrec: array[u8, 160];
    set shrec[0] = 22;
    put16[shrec[..], 1, 0x0303];
    put16[shrec[..], 3, shlen];
    over[i = 0 until (shlen as u64)] { set shrec[5 + i] = sh[i]; };
    net::write_all[addr[s], rt, shrec[0 until ((shlen + 5) as u64)], 0] catch[e] { return 0 - 5; };
    set tlen = append[transcript[..], tlen, sh[0 until (shlen as u64)]];

    // Handshake keys.
    mut shared: array[u8, 32];
    x25519::shared[sk[..], client_pub[..], shared[..]] catch[e] { return 0 - 6; };
    mut sched = tls13::key_schedule[];
    tls13::handshake_key_schedule[shared[..], transcript[0 until (tlen as u64)], sched] catch[e] { return 0 - 6; };
    mut server_hs = tls13::traffic_key[];
    mut client_hs = tls13::traffic_key[];
    tls13::derive_traffic_key[sched.server_handshake[..], server_hs] catch[e] { return 0 - 6; };
    tls13::derive_traffic_key[sched.client_handshake[..], client_hs] catch[e] { return 0 - 6; };

    // EncryptedExtensions (empty).
    mut ee: array[u8, 6] = [8, 0, 0, 2, 0, 0];
    set tlen = send_hs[rt, s, server_hs, ee[..], transcript[..], tlen];
    if[tlen < 0] { return 0 - 7; };

    // Certificate: one leaf entry, no extensions.
    mut der: array[u8, 512];
    expr der_len = hex::decode[LEAF_DER_HEX, der[..]] catch[e] { return 0 - 8; };
    mut cert: array[u8, 600];
    expr body = 1 + 3 + 3 + der_len + 2;
    set cert[0] = 11;
    put24[cert[..], 1, body];
    set cert[4] = 0;
    put24[cert[..], 5, der_len + 5];
    put24[cert[..], 8, der_len];
    over[i = 0 until (der_len as u64)] { set cert[11 + i] = der[i]; };
    put16[cert[..], 11 + der_len, 0];
    set tlen = send_hs[rt, s, server_hs, cert[0 until ((body + 4) as u64)], transcript[..], tlen];
    if[tlen < 0] { return 0 - 9; };

    // CertificateVerify: Ed25519 over the RFC 8446 4.4.3 signed content.
    mut th: array[u8, 32];
    sha256[transcript[0 until (tlen as u64)], th[..]];
    mut signed: array[u8, 160];
    expr signed_len = tls13::certificate_verify_input[th[..], signed[..]] catch[e] { return 0 - 10; };
    mut seed: array[u8, 32];
    hex::decode[LEAF_SEED_HEX, seed[..]] catch[e] { return 0 - 10; };
    mut cv: array[u8, 72];
    set cv[0] = 15;
    put24[cv[..], 1, 68];
    put16[cv[..], 4, 0x0807];
    put16[cv[..], 6, 64];
    ed25519::sign[seed[..], signed[0 until (signed_len as u64)], cv[8 until 72]] catch[e] { return 0 - 10; };
    set tlen = send_hs[rt, s, server_hs, cv[..], transcript[..], tlen];
    if[tlen < 0] { return 0 - 11; };

    // Server Finished.
    sha256[transcript[0 until (tlen as u64)], th[..]];
    mut fin: array[u8, 36];
    set fin[0] = 20;
    put24[fin[..], 1, 32];
    tls13::finished_verify_data[sched.server_handshake[..], th[..], fin[4 until 36]] catch[e] { return 0 - 12; };
    set tlen = send_hs[rt, s, server_hs, fin[..], transcript[..], tlen];
    if[tlen < 0] { return 0 - 12; };

    // Application keys from the transcript through server Finished.
    tls13::application_key_schedule[sched, transcript[0 until (tlen as u64)]] catch[e] { return 0 - 13; };
    mut server_app = tls13::traffic_key[];
    mut client_app = tls13::traffic_key[];
    tls13::derive_traffic_key[sched.server_application[..], server_app] catch[e] { return 0 - 13; };
    tls13::derive_traffic_key[sched.client_application[..], client_app] catch[e] { return 0 - 13; };

    // Client Finished must verify under the client handshake secret.
    sha256[transcript[0 until (tlen as u64)], th[..]];
    expr cflen = read_record[rt, s, rec[..]] catch[e] { return 0 - 14; };
    mut plain: array[u8, 2048];
    mut kind: array[u8, 1];
    expr pn = tls13::record_open[client_hs, rec[0 until (cflen as u64)], plain[..], kind[..]] catch[e] { return 0 - 15; };
    if[kind[0] != 22 || pn != 36 || plain[0] != 20] { return 0 - 16; };
    if[!tls13::verify_finished[sched.client_handshake[..], th[..], plain[4 until 36]]] { return 0 - 17; };

    // Echo one application-data record, then close_notify.
    expr alen = read_record[rt, s, rec[..]] catch[e] { return 0 - 18; };
    expr an = tls13::record_open[client_app, rec[0 until (alen as u64)], plain[..], kind[..]] catch[e] { return 0 - 19; };
    if[kind[0] != 23] { return 0 - 20; };
    mut out: array[u8, 2048];
    mut on: i64 = 0;
    if[reply.len > 0] {
        set on = tls13::record_seal[server_app, 23, reply, out[..]] catch[e] { return 0 - 21; };
    } else {
        set on = tls13::record_seal[server_app, 23, plain[0 until (an as u64)], out[..]] catch[e] { return 0 - 21; };
    };
    net::write_all[addr[s], rt, out[0 until (on as u64)], 0] catch[e] { return 0 - 21; };
    mut alert: array[u8, 2] = [1, 0];
    expr cn = tls13::record_seal[server_app, 21, alert[..], out[..]] catch[e] { return 0 - 22; };
    net::write_all[addr[s], rt, out[0 until (cn as u64)], 0] catch[e] { return 0 - 22; };
    return an;
}

func server_task[h: handle, lp: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut listener = deref[bitcast[lp, ptr[net::TcpListener]]];
        mut s = listener.accept_on[rt] catch[e] { return 0 - 100; };
        expr r = tls_server_conn[rt, s, "" as slice[u8]];
        // Drain the client's close_notify (or EOF) before closing.
        mut sink: array[u8, 64];
        s.read_deadline[rt, sink[..], net::deadline_after_ms[2000] catch[e] { 0 }] catch[e] { 0 };
        s.close[];
        return r;
    };
}

// Client: async handshake, write, read_exact, EOF. Stores the echo at out.
func client_task[h: handle, pp: i64, pl: i64, out: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        expr port = view[bitcast[pp, ptr[u8]], pl] as str;
        expr deadline = net::deadline_after_ms[20000] catch[e] { return 0 - 1; };
        mut tls = net::tls_connect_with_roots_on[rt, "localhost", port, deadline, CA_PEM] catch[e] { return 0 - 2; };
        expr msg = "hello async" as slice[u8];
        net::write_all[addr[tls], rt, msg, deadline] catch[e] { tls.close[]; return 0 - 3; };
        mut buf: array[u8, 32];
        expr n = net::read_exact[addr[tls], rt, buf[0 until msg.len], deadline] catch[e] { tls.close[]; return 0 - 4; };
        over[i = 0 until n] { set deref[bitcast[out + i, rawptr], u8] = buf[i]; };
        // close_notify from the server is an orderly EOF (0), not truncation.
        expr eof = tls.read_deadline[rt, buf[..], deadline] catch[e] { tls.close[]; return 0 - 5; };
        tls.close[];
        if[eof != 0] { return 0 - 6; };
        return n;
    };
}

// A TCP peer that accepts and then stays silent for a while.
func silent_task[h: handle, lp: i64, ns: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        mut listener = deref[bitcast[lp, ptr[net::TcpListener]]];
        mut s = listener.accept_on[rt] catch[e] { return 0 - 1; };
        rt.sleep[ns];
        s.close[];
        return 1;
    };
}

func timeout_client[h: handle, pp: i64, pl: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        expr port = view[bitcast[pp, ptr[u8]], pl] as str;
        expr deadline = net::deadline_after_ms[30] catch[e] { return 0 - 1; };
        match net::tls_connect_with_roots_on[rt, "localhost", port, deadline, CA_PEM] {
            Ok[t] => { mut tt = t; tt.close[]; return 0 - 2; },
            Err[e] => {
                if[e == net::TlsError.Timeout] { return 1; };
                return 0 - 3;
            },
        };
    };
}

func cancel_client[h: handle, pp: i64, pl: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        expr port = view[bitcast[pp, ptr[u8]], pl] as str;
        match net::tls_connect_with_roots_on[rt, "localhost", port, 0, CA_PEM] {
            Ok[t] => { mut tt = t; tt.close[]; return 0 - 2; },
            Err[e] => {
                if[e == net::TlsError.Canceled] { return 1; };
                return 0 - 3;
            },
        };
    };
}

func write_port[a: net::SocketAddr, buf: mut slice[u8]] return[i64] {
    mut p = net::socket_addr_port[a] as i64;
    mut digits: array[u8, 8];
    mut d: i64 = 0;
    limit[p > 0 || d == 0] { set digits[d] = (48 + p % 10) as u8; set d += 1; set p = p / 10; };
    mut n: i64 = 0;
    limit[d > 0] { set d -= 1; set buf[n] = digits[d]; set n += 1; };
    return n;
}

func bind_local[] return[own net::TcpListener!error::IOError] {
    return net::tcp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]];
}

func main[] {
    mut tk = io::tasks_new[];
    expr rt: io::runtime = addr[tk];
    expr h = io::handle_of[rt];
    mut portbuf: array[u8, 8];
    mut out: array[u8, 32];

    // 1. Full handshake + echo + close_notify.
    mut listener = bind_local[] catch[e] { io::print["bind failed\n"]; return; };
    expr la = listener.local_addr[] catch[e] { io::print["addr failed\n"]; return; };
    expr pl = write_port[la, portbuf[..]];
    @unsafe {
        expr lp = bitcast[addr[listener], i64];
        expr pp = bitcast[addr[portbuf[0]], i64];
        expr dst = bitcast[addr[out[0]], i64];
        expr s = io::async_local[i64][addr[tk], closure[value[h], value[lp]][] return[i64] {
            return server_task[h, lp];
        }];
        expr c = io::async_local[i64][addr[tk], closure[value[h], value[pp], value[pl], value[dst]][] return[i64] {
            return client_task[h, pp, pl, dst];
        }];
        expr got = io::await[i64][rt, c];
        expr served = io::await[i64][rt, s];
        if[got > 0] {
            io::print["tls echo ", got, " "];
            over[i = 0 until got] { io::print[out[i] as char]; };
            io::print[" | eof 0"];
        } else {
            io::print["tls failed client ", got, " server ", served, "\n"];
        };
    };
    listener.close[];

    // 2. Handshake deadline against a silent peer.
    mut quiet = bind_local[] catch[e] { io::print["bind failed\n"]; return; };
    expr qa = quiet.local_addr[] catch[e] { io::print["addr failed\n"]; return; };
    expr ql = write_port[qa, portbuf[..]];
    @unsafe {
        expr lp = bitcast[addr[quiet], i64];
        expr pp = bitcast[addr[portbuf[0]], i64];
        expr s = io::async_local[i64][addr[tk], closure[value[h], value[lp]][] return[i64] {
            return silent_task[h, lp, 200000000];
        }];
        expr c = io::async_local[i64][addr[tk], closure[value[h], value[pp], value[ql]][] return[i64] {
            return timeout_client[h, pp, ql];
        }];
        expr timed = io::await[i64][rt, c];
        io::await[i64][rt, s];
        if[timed == 1] { io::print[" | handshake timeout"]; } else { io::print[" | timeout failed ", timed]; };

        // 3. Cancel a handshake parked waiting for ServerHello.
        expr s2 = io::async_local[i64][addr[tk], closure[value[h], value[lp]][] return[i64] {
            return silent_task[h, lp, 200000000];
        }];
        expr c2 = io::async_local[i64][addr[tk], closure[value[h], value[pp], value[ql]][] return[i64] {
            return cancel_client[h, pp, ql];
        }];
        over[i = 0 until 8] { rt.yield_now[]; };
        expr canceled = io::cancel[i64][rt, c2];
        io::await[i64][rt, s2];
        if[canceled == 1] { io::print[" | handshake canceled"]; } else { io::print[" | cancel failed ", canceled]; };
    };
    quiet.close[];

    // 4. The same server under an unrelated trust root fails validation.
    mut l3 = bind_local[] catch[e] { io::print["bind failed\n"]; return; };
    expr a3 = l3.local_addr[] catch[e] { io::print["addr failed\n"]; return; };
    expr p3 = write_port[a3, portbuf[..]];
    @unsafe {
        expr lp = bitcast[addr[l3], i64];
        expr pp = bitcast[addr[portbuf[0]], i64];
        expr s = io::async_local[i64][addr[tk], closure[value[h], value[lp]][] return[i64] {
            return server_task[h, lp];
        }];
        expr c = io::async_local[i64][addr[tk], closure[value[h], value[pp], value[p3]][] return[i64] {
            return bad_root_client[h, pp, p3];
        }];
        expr r = io::await[i64][rt, c];
        io::await[i64][rt, s];
        if[r == 1] { io::print[" | bad root rejected\n"]; } else { io::print[" | bad root ", r, "\n"]; };
    };
    l3.close[];
    tk.deinit[];
    https_cases[];
}

const HTTP_REPLY: str = "HTTP/1.1 200 OK\r\nContent-Length: 11\r\nConnection: close\r\n\r\nhello-https";

// Serve n connections on a blocking runtime; the HTTP client blocks too.
func https_server[lp: i64, n: i64] return[i64] {
    mut th = io::threaded_new[];
    expr rt: io::runtime = addr[th];
    @unsafe {
        mut listener = deref[bitcast[lp, ptr[net::TcpListener]]];
        over[i = 0 until n] {
            mut s = listener.accept_on[rt] catch[e] { return 0 - 1; };
            tls_server_conn[rt, s, HTTP_REPLY as slice[u8]];
            mut sink: array[u8, 64];
            s.read_deadline[rt, sink[..], net::deadline_after_ms[2000] catch[e] { 0 }] catch[e] { 0 };
            s.close[];
        };
    };
    return 0;
}

store BodySink {
    mut len: i64;
    at:      i64; // 32 bytes
}

func collect[ctx: i64, chunk: slice[u8]] return[bool] {
    @unsafe {
        expr b = bitcast[ctx, ptr[BodySink]];
        over[i = 0 until chunk.len] {
            if[b.len < 32] { set deref[bitcast[b.at + b.len, rawptr], u8] = chunk[i]; set b.len += 1; };
        };
    };
    return true;
}

func always_ready[ctx: i64, fd: i64] return[bool] { return true; }

func report[label: str, r: http::Response!http::HttpError, sink: BodySink] {
    match r {
        Ok[resp] => {
            io::print[label, " ", resp.status, " "];
            @unsafe { over[i = 0 until sink.len] { io::print[deref[bitcast[sink.at + i, rawptr], u8] as char]; }; };
        },
        Err[e] => { io::print[label, " failed"]; },
    };
}

func https_cases[] {
    mut listener = bind_local[] catch[e] { io::print["bind failed\n"]; return; };
    expr la = listener.local_addr[] catch[e] { io::print["addr failed\n"]; return; };
    mut portbuf: array[u8, 8];
    expr pl = write_port[la, portbuf[..]];
    mut urlbuf: array[u8, 64];
    expr prefix = "https://localhost:";
    over[i = 0 until prefix.len] { set urlbuf[i] = prefix[i]; };
    over[i = 0 until (pl as u64)] { set urlbuf[prefix.len + i] = portbuf[i]; };
    set urlbuf[prefix.len + (pl as u64)] = 47;
    expr target = urlbuf[0 until (prefix.len + (pl as u64) + 1)] as str;
    mut lp: i64 = 0;
    @unsafe { set lp = bitcast[addr[listener], i64]; };
    // The server's crypto calls are not declared isolated; this thread shares
    // only the listener with the client, so call it through an isolated cast.
    mut serve: i64 = 0;
    @unsafe { set serve = bitcast[https_server, i64]; };
    expr t = thread::spawn[closure[value[serve], value[lp]][] {
        @unsafe { bitcast[serve, isolated func[i64, i64] return[i64]][lp, 2]; };
    }];
    expr client = http::client_new_with_roots[CA_PEM];
    mut wbuf: array[u8, 1024];
    mut rbuf: array[u8, 4096];
    mut body: array[u8, 32];
    mut sink: BodySink;
    mut ctx: i64 = 0;
    @unsafe {
        set sink = BodySink[len = 0, at = bitcast[addr[body[0]], i64]];
        set ctx  = bitcast[addr[sink], i64];
    };
    report["https stream", http::do_stream[client, http::request_new["GET"], target, wbuf[..], rbuf[..], ctx, collect], sink];
    set sink.len = 0;
    report[" | https wait", http::do_stream_wait[client, http::request_new["GET"], target, wbuf[..], rbuf[..], ctx, collect, always_ready], sink];
    io::print["\n"];
    thread::join[t];
    listener.close[];
}

// An unrelated self-signed Ed25519 CA: a valid root that did not issue the leaf.
const OTHER_PEM: str = "-----BEGIN CERTIFICATE-----\nMIIBVjCCAQigAwIBAgITXOSDuJI+LNy6FMHQczZZ/zcT2TAFBgMrZXAwGDEWMBQG\nA1UEAwwNb3RoZXItdGVzdC1jYTAgFw0yMDAxMDEwMDAwMDBaGA8yMTIwMDEwMTAw\nMDAwMFowGDEWMBQGA1UEAwwNb3RoZXItdGVzdC1jYTAqMAUGAytlcAMhAGnBge7c\n0abcEOLfZB7klumEeKCCEds4tra1xkphe7a9o2MwYTAdBgNVHQ4EFgQU30+QI42s\nSpVCr9V8IPzYUK9PBi0wHwYDVR0jBBgwFoAU30+QI42sSpVCr9V8IPzYUK9PBi0w\nDwYDVR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8EBAMCAQYwBQYDK2VwA0EAT6a0sAhB\n+E6cYXTFsIPbYKDIvsrhJ4zL1HSI6MQujVClqju+Zx61Y3x26kKK9H9aYmcfFwnq\nHngBH/PF2fJtAQ==\n-----END CERTIFICATE-----\n";

func bad_root_client[h: handle, pp: i64, pl: i64] return[i64] {
    expr rt = h.runtime[];
    @unsafe {
        expr port = view[bitcast[pp, ptr[u8]], pl] as str;
        expr deadline = net::deadline_after_ms[20000] catch[e] { return 0 - 1; };
        match net::tls_connect_with_roots_on[rt, "localhost", port, deadline, OTHER_PEM] {
            Ok[t] => { mut tt = t; tt.close[]; return 0 - 2; },
            Err[e] => {
                if[e == net::TlsError.Certificate] { return 1; };
                return 0 - 3;
            },
        };
    };
}
