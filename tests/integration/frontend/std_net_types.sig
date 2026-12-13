// std/net (book 25.5.9): typed IPv4/IPv6 addresses, parsing and Display-style
// printing, plus TCP and UDP loopback over the safe net/tcp and net/udp layer.
// expect-out: 127.0.0.1:8080
// expect-out: [2001:db8::1]:443
// expect-out: [fe80::1%2]:80
// expect-out: [::ffff:192.0.2.1]:9
// expect-out: v6 compress 2001:db8::1:0:0:1 / 1:2:3:4:5:6:7:8 / :: / 1::
// expect-out: invalid true true true true true
// expect-out: tcp ping true v4 true
// expect-out: udp datagram true v4 true
use[std::io];
use[std::core::strings];
use[std::fs::error];
use[std::net];

// Keep the last fallible UDP operation visible when a runner reports a socket
// error. This test intentionally covers several datagram edge cases, so a
// single generic "udp error" hides which syscall failed.
mut G_udp_stage: str = "not started";

func show[s: net::SocketAddr] {
    mut b: array[u8, 128];
    expr n = net::socket_addr_write[s, b[..]];
    io::print[b[0 until (n as u64)] as str, "\n"];
}

func show_parse[s: str] {
    match net::socket_addr_parse[s] {
        Ok[a] => { show[a]; },
        Err[e] => { io::print["parse error\n"]; },
    };
}

func show_v6[s: str] {
    match net::ipv6_parse[s] {
        Ok[a] => {
            mut b: array[u8, 128];
            expr n = net::ipv6_write[a, b[..]];
            io::print[b[0 until (n as u64)] as str];
        },
        Err[e] => { io::print["v6 error"]; },
    };
}

func tcp_test[] return[bool!error::IOError] {
    mut l = net::tcp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]]?;
    l.set_accept_timeout[1000]?;
    mut bound = l.local_addr[]?;
    mut lclone = l.try_clone[]?;
    lclone.close[];
    mut zero_timeout_rejected = false;
    match net::tcp_connect_timeout[bound, 0] {
        Ok[unexpected] => { unexpected.close[]; },
        Err[e] => {
            match e {
                InvalidInput => { set zero_timeout_rejected = true; },
                _ => {},
            };
        },
    };
    mut c = net::tcp_connect_timeout[bound, 1000]?;
    mut cclone = c.try_clone[]?;
    cclone.close[];
    mut s = l.accept[]?;
    mut sclone = s.try_clone[]?;
    sclone.close[];
    s.set_read_timeout[1000]?;
    s.set_write_timeout[1000]?;
    s.set_keepalive[true]?;
    s.set_keepalive[false]?;
    c.write_all["ping" as slice[u8]]?;
    mut buf: array[u8, 16];
    expr peek_n = s.peek[buf[..]]?;
    expr peek_ok = peek_n == 4 && strings::equal[buf[0 until (peek_n as u64)] as str, "ping"];
    expr n = s.read[buf[..]]?;
    mut ok = peek_ok && n == 4 && strings::equal[buf[0 until (n as u64)] as str, "ping"];

    // A completed writable event must still surface the pending SO_ERROR.
    mut closed_listener = net::tcp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]]?;
    expr closed_addr = closed_listener.local_addr[]?;
    closed_listener.close[];
    mut refused = false;
    match net::tcp_connect_timeout[closed_addr, 1000] {
        Ok[unexpected] => { unexpected.close[]; },
        Err[e] => {
            match e {
                Other => { set refused = true; },
                _ => {},
            };
        },
    };
    set ok = ok && zero_timeout_rejected && refused;
    expr lp = l.local_addr[]?;
    expr sp = s.peer_addr[]?;
    io::print["tcp ", buf[0 until (n as u64)] as str, " ", ok,
              " v4 ", net::socket_addr_is_v4[lp] && net::socket_addr_is_v4[sp], "\n"];
    s.close[];
    c.close[];
    l.close[];
    return Ok[ok];
}

func udp_test[] return[bool!error::IOError] {
    set G_udp_stage = "bind primary socket";
    mut u = net::udp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]]?;
    set G_udp_stage = "clone primary socket";
    mut uclone = u.try_clone[]?;
    uclone.close[];
    set G_udp_stage = "get primary local address";
    mut local = u.local_addr[]?;
    set G_udp_stage = "set primary read timeout";
    u.set_read_timeout[1000]?;
    set G_udp_stage = "set primary write timeout";
    u.set_write_timeout[1000]?;
    set G_udp_stage = "send nonempty unconnected datagram";
    u.send_to["datagram" as slice[u8], local]?;
    mut src = net::socket_addr_unspecified[];
    mut buf: array[u8, 32];
    set G_udp_stage = "peek nonempty unconnected datagram";
    expr peek_n = u.peek_from[buf[..], addr[src]]?;
    expr peek_ok = peek_n == 8 && strings::equal[buf[0 until (peek_n as u64)] as str, "datagram"] &&
                   net::socket_addr_port[src] == net::socket_addr_port[local];
    set G_udp_stage = "receive nonempty unconnected datagram";
    expr n = u.recv_from[buf[..], addr[src]]?;
    mut ok = peek_ok && n == 8 && strings::equal[buf[0 until (n as u64)] as str, "datagram"];

    // Empty UDP datagrams are real messages: peek must report the peer and
    // leave the message queued; a zero-capacity receive must then consume it.
    set G_udp_stage = "send empty unconnected datagram";
    u.send_to["" as slice[u8], local]?;
    mut empty_peer = net::socket_addr_unspecified[];
    set G_udp_stage = "peek empty unconnected datagram";
    expr empty_peek = u.peek_from[buf[..], addr[empty_peer]]?;
    mut empty_src = net::socket_addr_unspecified[];
    set G_udp_stage = "consume empty datagram with zero-capacity receive";
    expr empty_recv = u.recv_from[buf[0 until 0], addr[empty_src]]?;
    expr empty_ok = empty_peek == 0 && empty_recv == 0 &&
                    net::socket_addr_port[empty_peer] == net::socket_addr_port[local] &&
                    net::socket_addr_port[empty_src] == net::socket_addr_port[local];

    // The empty receive above must not leave a phantom datagram in the queue.
    set G_udp_stage = "send datagram after empty receive";
    u.send_to["next" as slice[u8], local]?;
    set G_udp_stage = "receive datagram after empty receive";
    expr next_n = u.recv_from[buf[..], addr[src]]?;
    expr next_ok = next_n == 4 && strings::equal[buf[0 until (next_n as u64)] as str, "next"];
    set ok = ok && empty_ok && next_ok;

    // Connected UDP must preserve empty sends and zero-capacity receives too.
    set G_udp_stage = "bind connected UDP sender";
    mut sender = net::udp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]]?;
    set G_udp_stage = "bind connected UDP receiver";
    mut receiver = net::udp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]]?;
    set G_udp_stage = "get connected UDP receiver address";
    expr receiver_addr = receiver.local_addr[]?;
    set G_udp_stage = "get connected UDP sender address";
    expr sender_addr = sender.local_addr[]?;
    set G_udp_stage = "connect UDP sender";
    sender.connect[receiver_addr]?;
    set G_udp_stage = "connect UDP receiver";
    receiver.connect[sender_addr]?;
    set G_udp_stage = "set connected UDP read timeout";
    receiver.set_read_timeout[250]?;
    set G_udp_stage = "send empty connected datagram";
    sender.send["" as slice[u8]]?;
    mut connected_peer = net::socket_addr_unspecified[];
    mut connected_empty_ok = false;
    set G_udp_stage = "receive empty connected datagram";
    match receiver.recv_from[buf[..], addr[connected_peer]] {
        Ok[zero] => {
            set connected_empty_ok = zero == 0 &&
                net::socket_addr_port[connected_peer] == net::socket_addr_port[sender_addr];
        },
        Err[e] => {},
    };
    set G_udp_stage = "send discard connected datagram";
    sender.send["discard" as slice[u8]]?;
    set G_udp_stage = "send next connected datagram";
    sender.send["next" as slice[u8]]?;
    set G_udp_stage = "consume connected datagram with zero-capacity receive";
    expr discarded = receiver.recv[buf[0 until 0]]?;
    set G_udp_stage = "receive connected datagram after zero-capacity receive";
    expr connected_n = receiver.recv[buf[..]]?;
    expr connected_ok = connected_empty_ok && discarded == 0 && connected_n == 4 &&
        strings::equal[buf[0 until (connected_n as u64)] as str, "next"];
    set ok = ok && connected_ok;
    sender.close[];
    receiver.close[];
    io::print["udp datagram ", ok,
              " v4 ", net::socket_addr_is_v4[src], "\n"];
    u.close[];
    return Ok[ok];
}

func main[] return[i64] {
    show_parse["127.0.0.1:8080"];
    show_parse["[2001:db8::1]:443"];
    show_parse["[fe80::1%2]:80"];
    show_parse["[::ffff:192.0.2.1]:9"];

    io::print["v6 compress "];
    show_v6["2001:db8:0:0:1:0:0:1"];
    io::print[" / "];
    show_v6["1:2:3:4:5:6:7:8"];
    io::print[" / "];
    show_v6["::"];
    io::print[" / "];
    show_v6["1::"];
    io::print["\n"];

    mut bad_v4: bool = false;
    match net::ipv4_parse["256.0.0.1"] {
        Ok[a] => {},
        Err[e] => { set bad_v4 = true; },
    };
    mut bad_octal: bool = false;
    match net::ipv4_parse["010.0.0.1"] {
        Ok[a] => {},
        Err[e] => { set bad_octal = true; },
    };
    mut bad_v6: bool = false;
    match net::ipv6_parse["1:2:3"] {
        Ok[a] => {},
        Err[e] => { set bad_v6 = true; },
    };
    mut bad_port: bool = false;
    match net::socket_addr_parse["127.0.0.1:99999"] {
        Ok[a] => {},
        Err[e] => { set bad_port = true; },
    };
    mut short_v6: bool = false;
    match net::ipv6_parse["::1:"] {
        Ok[a] => {},
        Err[e] => { set short_v6 = true; },
    };
    io::print["invalid ", bad_v4, " ", bad_octal, " ", bad_v6, " ", bad_port, " ", short_v6, "\n"];

    match tcp_test[] {
        Ok[ok] => {},
        Err[e] => { io::print["tcp error\n"]; },
    };
    match udp_test[] {
        Ok[ok] => {},
        Err[e] => { io::print["udp error at ", G_udp_stage, ": ", error::describe[e], "\n"]; },
    };
    return 0;
}
