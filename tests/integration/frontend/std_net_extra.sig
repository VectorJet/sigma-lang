// std/net: Rust-style address classification, socket option read-back,
// SO_LINGER, take_error, read_exact and UDP multicast options.
// expect-out: v4 true true true true true true true true true
// expect-out: v4 global true false false false
// expect-out: v4 to v6 ::ffff:192.0.2.1 / ::c000:201
// expect-out: v6 true true true true true 2 14
// expect-out: v6 global true false false false
// expect-out: v6 global ref true true false true false false true false
// expect-out: v6 bits true true true true
// expect-out: v4 6a44 false
// expect-out: hostname true
// expect-out: v6 to v4 true true false
// expect-out: ip true true true true
// expect-out: sockaddr eq true false
// expect-out: tcp opts true true 1500 64 true -1 3 0
// expect-out: tcp exact true
// expect-out: tcp incoming true true
// expect-out: udp opts true 7 true
// expect-out: udp v6 9 4 ok
use[std::io];
use[std::fs::error];
use[std::net];

func p[a: str] return[net::Ipv4Addr] {
    match net::ipv4_parse[a] {
        Ok[v] => { return v; },
        Err[e] => { return net::ipv4_unspecified[]; },
    };
}

func q[a: str] return[net::Ipv6Addr] {
    match net::ipv6_parse[a] {
        Ok[v] => { return v; },
        Err[e] => { return net::ipv6_unspecified[]; },
    };
}

func b[v: bool] return[str] {
    if[v] { return "true"; };
    return "false";
}

func tcp_test[] return[bool!error::IOError] {
    mut l = net::tcp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]]?;
    expr bound = l.local_addr[]?;
    mut c = net::tcp_connect[bound]?;
    mut peer = net::socket_addr_unspecified[];
    mut s = l.accept_from[addr[peer]]?;
    expr cl = c.local_addr[]?;
    c.set_nodelay[true]?;
    c.set_keepalive[true]?;
    c.set_read_timeout[1500]?;
    c.set_ttl[64]?;
    expr nd = c.nodelay[]?;
    expr ka = c.keepalive[]?;
    // qemu-user cannot read SO_RCVTIMEO back (optlen 0); accept Unsupported there
    mut rt: i64 = 1500;
    match c.read_timeout[] {
        Ok[v] => { set rt = v; },
        Err[e] => {
            match e {
                Unsupported => {},
                _ => { set rt = 0 - 2; },
            };
        },
    };
    expr ttl = c.ttl[]?;
    expr lg0 = c.linger[]?;
    c.set_linger[3]?;
    expr lg1 = c.linger[]?;
    expr err = c.take_error[]?;
    io::print["tcp opts ", b[nd], " ", b[ka], " ", rt, " ", ttl, " ",
              b[net::socket_addr_equal[peer, cl]], " ", lg0, " ", lg1, " ", err, "\n"];
    c.write_all["abcdef" as slice[u8]]?;
    mut buf: array[u8, 6];
    expr n = s.read_exact[buf[..]]?;
    io::print["tcp exact ", b[n == 6 && buf[5] == 102], "\n"];
    c.close[];
    s.close[];
    mut c2 = net::tcp_connect[bound]?;
    mut it = l.incoming[];
    mut s2 = it.next[]?;
    expr p2 = s2.peer_addr[]?;
    expr l2 = c2.local_addr[]?;
    c2.close[];
    s2.close[];
    mut owned = l.into_incoming[];
    mut c3 = net::tcp_connect[bound]?;
    mut s3 = owned.next[]?;
    io::print["tcp incoming ", b[net::socket_addr_equal[p2, l2]], " ", b[true], "\n"];
    c3.close[];
    s3.close[];
    owned.close[];
    return Ok[true];
}

func udp_test[] return[bool!error::IOError] {
    mut u = net::udp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]]?;
    u.set_broadcast[true]?;
    u.set_multicast_ttl_v4[7]?;
    u.set_multicast_loop_v4[true]?;
    expr bc = u.broadcast[]?;
    expr mt = u.multicast_ttl_v4[]?;
    expr ml = u.multicast_loop_v4[]?;
    io::print["udp opts ", b[bc], " ", mt, " ", b[ml], "\n"];
    u.close[];
    mut u6 = net::udp_bind[net::socket_addr_v6[net::ipv6_loopback[], 0, 0, 0]]?;
    u6.set_hop_limit_v6[9]?;
    u6.set_multicast_hop_limit_v6[4]?;
    expr h = u6.hop_limit_v6[]?;
    expr mh = u6.multicast_hop_limit_v6[]?;
    u6.only_v6[]?;   // default follows the host bindv6only sysctl
    io::print["udp v6 ", h, " ", mh, " ok\n"];
    u6.close[];
    return Ok[true];
}

func main[] return[i64] {
    io::print["v4 ", b[net::ipv4_is_loopback[p["127.1.2.3"]]], " ",
              b[net::ipv4_is_private[p["172.20.0.1"]]], " ",
              b[net::ipv4_is_link_local[p["169.254.9.9"]]], " ",
              b[net::ipv4_is_multicast[p["239.255.255.250"]]], " ",
              b[net::ipv4_is_broadcast[p["255.255.255.255"]]], " ",
              b[net::ipv4_is_documentation[p["203.0.113.7"]]], " ",
              b[net::ipv4_is_shared[p["100.127.0.1"]]], " ",
              b[net::ipv4_is_benchmarking[p["198.19.0.1"]]], " ",
              b[net::ipv4_is_reserved[p["240.0.0.1"]]], "\n"];
    io::print["v4 global ", b[net::ipv4_is_global[p["8.8.8.8"]]], " ",
              b[net::ipv4_is_global[p["10.0.0.1"]]], " ",
              b[net::ipv4_is_global[p["192.0.0.1"]]], " ",
              b[net::ipv4_is_private[p["172.32.0.1"]]], "\n"];
    mut w: array[u8, 64];
    expr n1 = net::ipv6_write[net::ipv4_to_ipv6_mapped[p["192.0.2.1"]], w[..]];
    io::print["v4 to v6 ", w[0 until (n1 as u64)] as str, " / "];
    expr n2 = net::ipv6_write[net::ipv4_to_ipv6_compatible[p["192.0.2.1"]], w[..]];
    io::print[w[0 until (n2 as u64)] as str, "\n"];
    io::print["v6 ", b[net::ipv6_is_loopback[q["::1"]]], " ",
              b[net::ipv6_is_multicast[q["ff02::1"]]], " ",
              b[net::ipv6_is_unique_local[q["fd12::1"]]], " ",
              b[net::ipv6_is_unicast_link_local[q["fe80::1"]]], " ",
              b[net::ipv6_is_documentation[q["2001:db8::5"]]], " ",
              net::ipv6_multicast_scope[q["ff02::1"]], " ",
              net::ipv6_multicast_scope[q["ff0e::1"]], "\n"];
    io::print["v6 global ", b[net::ipv6_is_global[q["2606:4700::1111"]]], " ",
              b[net::ipv6_is_global[q["fe80::1"]]], " ",
              b[net::ipv6_is_global[q["::ffff:8.8.8.8"]]], " ",
              b[net::ipv6_is_global[q["2001:db8::1"]]], "\n"];
    io::print["v6 global ref ", b[net::ipv6_is_global[q["ff02::1"]]], " ",
              b[net::ipv6_is_global[q["2001:1::3"]]], " ",
              b[net::ipv6_is_global[q["2001:1::4"]]], " ",
              b[net::ipv6_is_global[q["2001:20::1"]]], " ",
              b[net::ipv6_is_global[q["5f00::1"]]], " ",
              b[net::ipv6_is_global[q["100:0:0:1::1"]]], " ",
              b[net::ipv6_is_unicast_global[q["2606:4700::1"]]], " ",
              b[net::ipv6_is_ipv4_mapped[q["::1.2.3.4"]]], "\n"];
    expr x = q["2001:db8:1:2:3:4:5:6"];
    expr bits = net::ipv6_to_bits[x];
    io::print["v6 bits ", b[net::ipv6_equal[net::ipv6_from_bits[bits], x]], " ",
              b[(bits >> 112) == (8193 as u128)], " ",
              b[net::ipv6_equal[net::ipv6_from_octets[net::ipv6_octets[x]], x]], " ",
              b[net::ip_addr_is_v4[net::ipv6_to_canonical[q["::ffff:1.2.3.4"]]]], "\n"];
    io::print["v4 6a44 ", b[net::ipv4_is_global[p["192.88.99.2"]]], "\n"];
    mut hb: array[u8, 64];
    mut hn_ok = false;
    match net::hostname_write[hb[..]] {
        Ok[n] => { set hn_ok = n > 0 && net::ipv6_multicast_scope[q["ff0e::1"]] == net::MCAST_GLOBAL; },
        Err[e] => {},
    };
    io::print["hostname ", b[hn_ok], "\n"];
    mut ok_m = false;
    match net::ipv6_to_ipv4[q["::ffff:1.2.3.4"]] {
        Ok[v] => { set ok_m = net::ipv4_equal[v, net::ipv4_addr[1, 2, 3, 4]]; },
        Err[e] => {},
    };
    mut ok_c = false;
    match net::ipv6_to_ipv4[q["::1.2.3.4"]] {
        Ok[v] => { set ok_c = true; },
        Err[e] => {},
    };
    mut bad = false;
    match net::ipv6_to_ipv4[q["2001::1"]] {
        Ok[v] => { set bad = true; },
        Err[e] => {},
    };
    io::print["v6 to v4 ", b[ok_m], " ", b[ok_c], " ", b[bad], "\n"];
    expr mapped = net::ip_addr_v6[q["::ffff:127.0.0.1"]];
    expr canon = net::ip_addr_to_canonical[mapped];
    io::print["ip ", b[net::ip_addr_is_v4[canon]], " ",
              b[net::ip_addr_is_loopback[canon]], " ",
              b[net::ip_addr_equal[canon, net::ip_addr_v4[net::ipv4_loopback[]]]], " ",
              b[net::ip_addr_is_multicast[net::ip_addr_v6[q["ff05::2"]]]], "\n"];
    expr sa = net::socket_addr_v4[net::ipv4_loopback[], 80];
    io::print["sockaddr eq ", b[net::socket_addr_equal[sa, net::socket_addr_v4[net::ipv4_loopback[], 80]]], " ",
              b[net::socket_addr_equal[sa, net::socket_addr_v4[net::ipv4_loopback[], 81]]], "\n"];
    match tcp_test[] {
        Ok[v] => {},
        Err[e] => { io::print["tcp error\n"]; },
    };
    match udp_test[] {
        Ok[v] => {},
        Err[e] => { io::print["udp error\n"]; },
    };
    return 0;
}
