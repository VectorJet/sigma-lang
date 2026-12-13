// std::net Go essentials, driven by go/src/net tables: TestSplitHostPort,
// parseMACTests, parseCIDRTests and the CIDR rows of ipNetContainsTests;
// plus JoinHostPort, LookupPort, and Dial/Listen over loopback.
// expect-out: split 18 16 0
// expect-out: join [::1]:80 example.com:http
// expect-out: mac 28 0
// expect-out: cidr 28 0
// expect-out: contains 6 0
// expect-out: overlaps true false 8 24 -1
// expect-out: port 443 53 8080 true true 22
// expect-out: services 4242 4243 -1
// expect-out: dial true true true
// expect-out: dial udp true
// expect-out: dial errors true true true
use[std::io];
use[std::core::strings];
use[std::core::result];
use[std::fs::error];
use[std::net];

func sv[buf: slice[u8], n: i64] return[str] {
    return buf[0 until (n as u64)] as str;
}

func split_ok[hp: str, host: str, port: str] return[i64] {
    match net::split_host_port[hp] {
        Ok[v] => {
            if[strings::equal[v.host, host] && strings::equal[v.port, port]] { return 0; };
            io::print["split mismatch ", hp, " -> ", v.host, " ", v.port, "\n"];
        },
        Err[e] => { io::print["split error ", hp, "\n"]; },
    };
    return 1;
}

func split_bad[hp: str] return[i64] {
    match net::split_host_port[hp] {
        Ok[v] => { io::print["split accepted ", hp, "\n"]; return 1; },
        Err[e] => { return 0; },
    };
}

func mac_ok[s: str, want: str] return[i64] {
    mut b: array[u8, 64];
    match net::parse_mac[s] {
        Ok[hw] => {
            expr n = net::mac_write[hw, b[..]];
            if[strings::equal[sv[b[..], n], want]] { return 0; };
            io::print["mac mismatch ", s, " -> ", sv[b[..], n], "\n"];
        },
        Err[e] => { io::print["mac error ", s, "\n"]; },
    };
    return 1;
}

func mac_bad[s: str] return[i64] {
    match net::parse_mac[s] {
        Ok[hw] => { io::print["mac accepted ", s, "\n"]; return 1; },
        Err[e] => { return 0; },
    };
}

func cidr_ok[s: str, ip: str, network: str] return[i64] {
    mut b: array[u8, 64];
    mut c: array[u8, 64];
    match net::parse_cidr[s] {
        Ok[v] => {
            expr n1 = net::ip_addr_write[v.ip, b[..]];
            expr n2 = net::ip_net_write[v.net, c[..]];
            if[strings::equal[sv[b[..], n1], ip] && strings::equal[sv[c[..], n2], network]] { return 0; };
            io::print["cidr mismatch ", s, " -> ", sv[b[..], n1], " ", sv[c[..], n2], "\n"];
        },
        Err[e] => { io::print["cidr error ", s, "\n"]; },
    };
    return 1;
}

func cidr_bad[s: str] return[i64] {
    match net::parse_cidr[s] {
        Ok[v] => { io::print["cidr accepted ", s, "\n"]; return 1; },
        Err[e] => { return 0; },
    };
}

func contains[ip: str, network: str, want: bool] return[i64] {
    match net::parse_cidr[network] {
        Ok[c] => {
            match net::ip_addr_parse[ip] {
                Ok[a] => {
                    if[net::ip_net_contains[c.net, a] == want] { return 0; };
                },
                Err[e] => {},
            };
        },
        Err[e] => {},
    };
    io::print["contains mismatch ", ip, " ", network, "\n"];
    return 1;
}

func net_of[s: str] return[net::IpNet] {
    match net::parse_cidr[s] {
        Ok[c] => { return c.net; },
        Err[e] => { return net::IpNet[ip = net::ip_addr_v4[net::ipv4_unspecified[]], bits = 0]; },
    };
}

func is_err[r: i64!net::NetError] return[bool] {
    match r {
        Ok[v] => { return false; },
        Err[e] => { return true; },
    };
}

func dial_test[] return[bool!error::IOError] {
    mut l = net::listen_tcp["tcp", "127.0.0.1:0"]?;
    expr la = l.local_addr[]?;
    mut pb: array[u8, 8];
    expr pn = strings::write_i64[pb[..], net::socket_addr_port[la] as i64];
    mut hb: array[u8, 64];
    expr hn = result::unwrap_or[net::join_host_port["localhost", sv[pb[..], pn], hb[..]], 0];
    mut c = net::dial_tcp["tcp", sv[hb[..], hn]]?;
    mut s = l.accept[]?;
    expr hn4 = result::unwrap_or[net::join_host_port["127.0.0.1", sv[pb[..], pn], hb[..]], 0];
    mut c2 = net::dial_tcp_timeout["tcp4", sv[hb[..], hn4], 3000]?;
    mut s2 = l.accept[]?;
    c.write_all["x" as slice[u8]]?;
    mut one: array[u8, 1];
    expr got = s.read[one[..]]?;
    io::print["dial ", got == 1 && one[0] == 120, " ",
              net::socket_addr_is_v4[c2.peer_addr[]?], " ",
              net::socket_addr_port[c2.peer_addr[]?] == net::socket_addr_port[la], "\n"];
    c.close[];
    s.close[];
    c2.close[];
    s2.close[];
    l.close[];

    mut u = net::listen_udp["udp", "127.0.0.1:0"]?;
    expr ua = u.local_addr[]?;
    expr upn = strings::write_i64[pb[..], net::socket_addr_port[ua] as i64];
    expr uhn = result::unwrap_or[net::join_host_port["127.0.0.1", sv[pb[..], upn], hb[..]], 0];
    mut uc = net::dial_udp["udp", sv[hb[..], uhn]]?;
    uc.send["ping" as slice[u8]]?;
    mut ubuf: array[u8, 16];
    mut src_addr = net::socket_addr_unspecified[];
    expr un = u.recv_from[ubuf[..], addr[src_addr]]?;
    io::print["dial udp ", un == 4 && net::socket_addr_equal[src_addr, uc.local_addr[]?], "\n"];
    uc.close[];
    u.close[];
    return Ok[true];
}

func dial_err[network: str, hp: str] return[bool] {
    match net::dial_tcp[network, hp] {
        Ok[s] => { s.close[]; return false; },
        Err[e] => { return true; },
    };
}

func main[] return[i64] {
    mut bad: i64 = 0;
    set bad += split_ok["localhost:http", "localhost", "http"];
    set bad += split_ok["localhost:80", "localhost", "80"];
    set bad += split_ok["localhost%lo0:http", "localhost%lo0", "http"];
    set bad += split_ok["localhost%lo0:80", "localhost%lo0", "80"];
    set bad += split_ok["[localhost%lo0]:http", "localhost%lo0", "http"];
    set bad += split_ok["[localhost%lo0]:80", "localhost%lo0", "80"];
    set bad += split_ok["127.0.0.1:http", "127.0.0.1", "http"];
    set bad += split_ok["127.0.0.1:80", "127.0.0.1", "80"];
    set bad += split_ok["[::1]:http", "::1", "http"];
    set bad += split_ok["[::1]:80", "::1", "80"];
    set bad += split_ok["[::1%lo0]:http", "::1%lo0", "http"];
    set bad += split_ok["[::1%lo0]:80", "::1%lo0", "80"];
    set bad += split_ok[":http", "", "http"];
    set bad += split_ok[":80", "", "80"];
    set bad += split_ok["golang.org:", "golang.org", ""];
    set bad += split_ok["127.0.0.1:", "127.0.0.1", ""];
    set bad += split_ok["[::1]:", "::1", ""];
    set bad += split_ok["golang.org:https%foo", "golang.org", "https%foo"];
    set bad += split_bad["golang.org"];
    set bad += split_bad["127.0.0.1"];
    set bad += split_bad["[::1]"];
    set bad += split_bad["[fe80::1%lo0]"];
    set bad += split_bad["[localhost%lo0]"];
    set bad += split_bad["localhost%lo0"];
    set bad += split_bad["::1"];
    set bad += split_bad["fe80::1%lo0"];
    set bad += split_bad["fe80::1%lo0:80"];
    set bad += split_bad["[foo:bar]"];
    set bad += split_bad["[foo:bar]baz"];
    set bad += split_bad["[foo]bar:baz"];
    set bad += split_bad["[foo]:[bar]:baz"];
    set bad += split_bad["[foo]:[bar]baz"];
    set bad += split_bad["foo[bar]:baz"];
    set bad += split_bad["foo]bar:baz"];
    io::print["split 18 16 ", bad, "\n"];
    mut jb: array[u8, 64];
    expr j1 = result::unwrap_or[net::join_host_port["::1", "80", jb[..]], 0];
    io::print["join ", sv[jb[..], j1], " "];
    expr j2 = result::unwrap_or[net::join_host_port["example.com", "http", jb[..]], 0];
    io::print[sv[jb[..], j2], "\n"];
    set bad = 0;
    set bad += mac_ok["00:00:5e:00:53:01", "00:00:5e:00:53:01"];
    set bad += mac_ok["00-00-5e-00-53-01", "00:00:5e:00:53:01"];
    set bad += mac_ok["0000.5e00.5301", "00:00:5e:00:53:01"];
    set bad += mac_ok["00005e005301", "00:00:5e:00:53:01"];
    set bad += mac_ok["02:00:5e:10:00:00:00:01", "02:00:5e:10:00:00:00:01"];
    set bad += mac_ok["02-00-5e-10-00-00-00-01", "02:00:5e:10:00:00:00:01"];
    set bad += mac_ok["0200.5e10.0000.0001", "02:00:5e:10:00:00:00:01"];
    set bad += mac_ok["02005e1000000001", "02:00:5e:10:00:00:00:01"];
    set bad += mac_ok["00:00:00:00:fe:80:00:00:00:00:00:00:02:00:5e:10:00:00:00:01", "00:00:00:00:fe:80:00:00:00:00:00:00:02:00:5e:10:00:00:00:01"];
    set bad += mac_ok["00-00-00-00-fe-80-00-00-00-00-00-00-02-00-5e-10-00-00-00-01", "00:00:00:00:fe:80:00:00:00:00:00:00:02:00:5e:10:00:00:00:01"];
    set bad += mac_ok["0000.0000.fe80.0000.0000.0000.0200.5e10.0000.0001", "00:00:00:00:fe:80:00:00:00:00:00:00:02:00:5e:10:00:00:00:01"];
    set bad += mac_ok["00000000fe8000000000000002005e1000000001", "00:00:00:00:fe:80:00:00:00:00:00:00:02:00:5e:10:00:00:00:01"];
    set bad += mac_ok["ab:cd:ef:AB:CD:EF", "ab:cd:ef:ab:cd:ef"];
    set bad += mac_ok["ab:cd:ef:AB:CD:EF:ab:cd", "ab:cd:ef:ab:cd:ef:ab:cd"];
    set bad += mac_ok["ab:cd:ef:AB:CD:EF:ab:cd:ef:AB:CD:EF:ab:cd:ef:AB:CD:EF:ab:cd", "ab:cd:ef:ab:cd:ef:ab:cd:ef:ab:cd:ef:ab:cd:ef:ab:cd:ef:ab:cd"];
    set bad += mac_bad["01.02.03.04.05.06"];
    set bad += mac_bad["01:02:03:04:05:06:"];
    set bad += mac_bad["x1:02:03:04:05:06"];
    set bad += mac_bad["01002:03:04:05:06"];
    set bad += mac_bad["01:02003:04:05:06"];
    set bad += mac_bad["01:02:03004:05:06"];
    set bad += mac_bad["01:02:03:04005:06"];
    set bad += mac_bad["01:02:03:04:05006"];
    set bad += mac_bad["01-02:03:04:05:06"];
    set bad += mac_bad["01:02-03-04-05-06"];
    set bad += mac_bad["0123:4567:89AF"];
    set bad += mac_bad["0123-4567-89AF"];
    set bad += mac_bad["0123456789AF0"];
    io::print["mac 28 ", bad, "\n"];
    set bad = 0;
    set bad += cidr_ok["135.104.0.0/32", "135.104.0.0", "135.104.0.0/32"];
    set bad += cidr_ok["0.0.0.0/24", "0.0.0.0", "0.0.0.0/24"];
    set bad += cidr_ok["135.104.0.0/24", "135.104.0.0", "135.104.0.0/24"];
    set bad += cidr_ok["135.104.0.1/32", "135.104.0.1", "135.104.0.1/32"];
    set bad += cidr_ok["135.104.0.1/24", "135.104.0.1", "135.104.0.0/24"];
    set bad += cidr_ok["::1/128", "::1", "::1/128"];
    set bad += cidr_ok["abcd:2345::/127", "abcd:2345::", "abcd:2345::/127"];
    set bad += cidr_ok["abcd:2345::/65", "abcd:2345::", "abcd:2345::/65"];
    set bad += cidr_ok["abcd:2345::/64", "abcd:2345::", "abcd:2345::/64"];
    set bad += cidr_ok["abcd:2345::/63", "abcd:2345::", "abcd:2345::/63"];
    set bad += cidr_ok["abcd:2345::/33", "abcd:2345::", "abcd:2345::/33"];
    set bad += cidr_ok["abcd:2345::/32", "abcd:2345::", "abcd:2345::/32"];
    set bad += cidr_ok["abcd:2344::/31", "abcd:2344::", "abcd:2344::/31"];
    set bad += cidr_ok["abcd:2300::/24", "abcd:2300::", "abcd:2300::/24"];
    set bad += cidr_ok["abcd:2345::/24", "abcd:2345::", "abcd:2300::/24"];
    set bad += cidr_ok["2001:DB8::/48", "2001:db8::", "2001:db8::/48"];
    set bad += cidr_ok["2001:DB8::1/48", "2001:db8::1", "2001:db8::/48"];
    set bad += cidr_bad["192.168.1.1/255.255.255.0"];
    set bad += cidr_bad["192.168.1.1/35"];
    set bad += cidr_bad["2001:db8::1/-1"];
    set bad += cidr_bad["2001:db8::1/-0"];
    set bad += cidr_bad["-0.0.0.0/32"];
    set bad += cidr_bad["0.-1.0.0/32"];
    set bad += cidr_bad["0.0.-2.0/32"];
    set bad += cidr_bad["0.0.0.-3/32"];
    set bad += cidr_bad["0.0.0.0/-0"];
    set bad += cidr_bad["127.000.000.001/32"];
    set bad += cidr_bad[""];
    io::print["cidr 28 ", bad, "\n"];
    set bad = 0;
    set bad += contains["172.16.1.1", "172.16.0.0/12", true];
    set bad += contains["172.24.0.1", "172.16.0.0/13", false];
    set bad += contains["2001:db8:1:2::1", "2001:db8:1::/47", true];
    set bad += contains["2001:db8:1:2::1", "2001:db8:2::/47", false];
    set bad += contains["::ffff:10.1.2.3", "10.0.0.0/8", true];
    set bad += contains["10.1.2.3", "::/0", false];
    io::print["contains 6 ", bad, "\n"];
    io::print["overlaps ", net::ip_net_overlaps[net_of["10.0.0.0/8"], net_of["10.20.0.0/16"]], " ",
              net::ip_net_overlaps[net_of["10.0.0.0/8"], net_of["11.0.0.0/8"]], " ",
              net::default_prefix_len[net::ip_addr_v4[net::ipv4_addr[10, 0, 0, 1]]], " ",
              net::default_prefix_len[net::ip_addr_v4[net::ipv4_addr[192, 168, 0, 1]]], " ",
              net::default_prefix_len[net::ip_addr_v6[net::ipv6_loopback[]]], "\n"];
    io::print["port ", result::unwrap_or[net::lookup_port["tcp", "https"], 0], " ",
              result::unwrap_or[net::lookup_port["udp", "domain"], 0], " ",
              result::unwrap_or[net::lookup_port["tcp", "8080"], 0], " ",
              is_err[net::lookup_port["tcp", "no-such-service-x"]], " ",
              is_err[net::lookup_port["tcp", "70000"]], " ",
              result::unwrap_or[net::lookup_port["tcp", "ssh"], 0], "\n"];
    expr svc = "# comment\nfoo\t4242/tcp  bar baz # x\nfoo 4243/udp\n";
    io::print["services ", net::parse_services_text[svc, "tcp", "baz"], " ",
              net::parse_services_text[svc, "udp", "foo"], " ",
              net::parse_services_text[svc, "udp", "bar"], "\n"];
    match dial_test[] {
        Ok[v] => {},
        Err[e] => { io::print["dial failed\n"]; },
    };
    io::print["dial errors ", dial_err["tcp", "127.0.0.1"], " ", dial_err["sctp", "127.0.0.1:1"], " ",
              dial_err["tcp6", "127.0.0.1:80"], "\n"];
    return 0;
}
