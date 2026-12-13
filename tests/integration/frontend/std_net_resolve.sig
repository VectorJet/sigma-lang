// std/net/resolve: /etc/hosts and resolv.conf parsing, DNS query building and
// a captured-response A/AAAA parser; numeric lookup and to_socket_addrs.
// No network is used.
// expect-out: hosts localhost 2 127.0.0.1:8080 [::1]:8080
// expect-out: hosts alias 1 10.0.0.5:81
// expect-out: hosts case true
// expect-out: resolv 2 2000 3 2
// expect-out: resolv default 1 5000 3
// expect-out: ns 10.0.0.53:53 [2001:db8::53]:53
// expect-out: query 30 7
// expect-out: a 1 93.184.216.34:8080
// expect-out: aaaa 1 [2001:db8::1]:8080
// expect-out: malformed true true true true
// expect-out: numeric 1 127.0.0.1:80
// expect-out: numeric v6 1 [::1]:443
// expect-out: missing port true
// expect-out: lookup 1 127.0.0.1:81
use[std::io];
use[std::core::strings];
use[std::net::address];
use[std::net::resolve];

func show[a: address::SocketAddr, sep: str] {
    mut b: array[u8, 128];
    expr n = address::socket_addr_write[a, b[..]];
    io::print[sep, b[0 until (n as u64)] as str];
}

func show_list[l: resolve::AddrList] {
    io::print[l.count[]];
    over[i = 0 until l.count[]] {
        show[l.get[i], " "];
    };
}

func put16[buf: mut slice[u8], at: i64, v: i64] {
    set buf[at] = ((v >> 8) & 255) as u8;
    set buf[at + 1] = (v & 255) as u8;
}

func put32[buf: mut slice[u8], at: i64, v: i64] {
    set buf[at] = ((v >> 24) & 255) as u8;
    set buf[at + 1] = ((v >> 16) & 255) as u8;
    set buf[at + 2] = ((v >> 8) & 255) as u8;
    set buf[at + 3] = (v & 255) as u8;
}

// one DNS response: example.test A 93.184.216.34 and AAAA 2001:db8::1
func dns_fixture[] return[i64] {
    mut pkt: array[u8, 128];
    set pkt[0] = 18;
    set pkt[1] = 52;
    set pkt[2] = 129;
    set pkt[3] = 128;
    put16[pkt[..], 4, 1];
    put16[pkt[..], 6, 2];

    set pkt[12] = 7;
    mut i: i64 = 0;
    limit[i < 7][i += 1] {
        set pkt[13 + i] = "example"[i];
    };
    set pkt[20] = 4;
    limit[i < 4][i += 1] {
        set pkt[21 + (i - 7)] = "test"[i - 7];
    };
    set pkt[25] = 0;
    put16[pkt[..], 26, 1];
    put16[pkt[..], 28, 1];

    // answer 1 at 30: name -> 12, A, IN, ttl 60, rdlength 4
    set pkt[30] = 192;
    set pkt[31] = 12;
    put16[pkt[..], 32, 1];
    put16[pkt[..], 34, 1];
    put32[pkt[..], 36, 60];
    put16[pkt[..], 40, 4];
    set pkt[42] = 93;
    set pkt[43] = 184;
    set pkt[44] = 216;
    set pkt[45] = 34;

    // answer 2 at 46: name -> 12, AAAA, IN, ttl 60, rdlength 16
    set pkt[46] = 192;
    set pkt[47] = 12;
    put16[pkt[..], 48, 28];
    put16[pkt[..], 50, 1];
    put32[pkt[..], 52, 60];
    put16[pkt[..], 56, 16];
    set pkt[58] = 32;
    set pkt[59] = 1;
    set pkt[60] = 13;
    set pkt[61] = 184;
    set pkt[73] = 1;

    mut b: array[u8, 512];
    expr qlen = resolve::dns_build_query["example.test", 4370, 1, b[..]];
    io::print["query ", qlen, " ", b[12], "\n"];

    match resolve::dns_parse_addresses[pkt[0 until 74], 1, 8080] {
        Ok[l] => { io::print["a "]; show_list[l]; io::print["\n"]; },
        Err[e] => { io::print["a failed\n"]; },
    };
    match resolve::dns_parse_addresses[pkt[0 until 74], 28, 8080] {
        Ok[l] => { io::print["aaaa "]; show_list[l]; io::print["\n"]; },
        Err[e] => { io::print["aaaa failed\n"]; },
    };
    mut bad: array[u8, 5];
    mut malformed = false;
    match resolve::dns_parse_addresses[bad[..], 1, 80] {
        Ok[l] => {},
        Err[e] => { set malformed = true; },
    };
    mut bad_qd = false;
    set pkt[5] = 0;
    match resolve::dns_parse_addresses[pkt[0 until 74], 1, 80] {
        Ok[l] => {},
        Err[e] => { set bad_qd = true; },
    };
    mut bad_opcode = false;
    set pkt[5] = 1;
    set pkt[2] = 137;
    match resolve::dns_parse_addresses[pkt[0 until 74], 1, 80] {
        Ok[l] => {},
        Err[e] => { set bad_opcode = true; },
    };
    mut truncated = false;
    set pkt[2] = 131;
    match resolve::dns_parse_addresses[pkt[0 until 74], 1, 80] {
        Ok[l] => {},
        Err[e] => {
            match e {
                Truncated => { set truncated = true; },
                _ => {},
            };
        },
    };
    io::print["malformed ", malformed, " ", bad_qd, " ", bad_opcode, " ", truncated, "\n"];
    return 0;
}

func main[] return[i64] {
    expr hosts = "127.0.0.1 localhost\n::1\tlocalhost ip6-localhost\n10.0.0.5 example.test alias\n# comment 10.9.9.9 nope\n";
    mut local = resolve::parse_hosts_text[hosts, "localhost", 8080];
    io::print["hosts localhost "];
    show_list[local];
    io::print["\n"];

    mut alias = resolve::parse_hosts_text[hosts, "alias", 81];
    io::print["hosts alias "];
    show_list[alias];
    io::print["\n"];

    mut upper = resolve::parse_hosts_text[hosts, "LOCALHOST", 8080];
    io::print["hosts case ", upper.count[] == 2, "\n"];

    expr conf_text = "nameserver 10.0.0.53\nnameserver 2001:db8::53\noptions timeout:2 attempts:3 ndots:2\n";
    expr conf = resolve::parse_resolv_text[conf_text];
    io::print["resolv ", conf.nns, " ", conf.timeout_ms, " ", conf.attempts, " ", conf.ndots, "\n"];

    expr bare = resolve::parse_resolv_text["# no nameservers here\noptions ndots:3\n"];
    io::print["resolv default ", bare.nns, " ", bare.timeout_ms, " ", bare.ndots, "\n", "ns"];
    show[conf.ns[0], " "];
    show[conf.ns[1], " "];
    io::print["\n"];

    dns_fixture[];

    match resolve::to_socket_addrs["127.0.0.1:80"] {
        Ok[l] => { io::print["numeric "]; show_list[l]; io::print["\n"]; },
        Err[e] => { io::print["numeric failed\n"]; },
    };
    match resolve::to_socket_addrs["[::1]:443"] {
        Ok[l] => { io::print["numeric v6 "]; show_list[l]; io::print["\n"]; },
        Err[e] => { io::print["numeric v6 failed\n"]; },
    };
    match resolve::to_socket_addrs["127.0.0.1"] {
        Ok[l] => { io::print["missing port resolved\n"]; },
        Err[e] => { io::print["missing port true\n"]; },
    };
    match resolve::lookup_host["127.0.0.1", 81] {
        Ok[l] => { io::print["lookup "]; show_list[l]; io::print["\n"]; },
        Err[e] => { io::print["lookup failed\n"]; },
    };
    return 0;
}
