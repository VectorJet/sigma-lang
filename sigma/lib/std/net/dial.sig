/*
 * std/net/dial — Go's net.Dial / DialTimeout / Listen / ListenPacket over
 * "host:port" strings (go/src/net/dial.go), on top of net/tcp, net/udp
 * and net/resolve.
 *
 *   mut c = net::dial_tcp["tcp", "example.com:http"]?;
 *   mut l = net::listen_tcp["tcp", ":8080"]?;
 *   mut u = net::listen_udp["udp", "127.0.0.1:0"]?;
 *
 * Networks: "tcp", "tcp4", "tcp6", "udp", "udp4", "udp6". Ports may be
 * numbers or service names (lookup_port). Host names resolve through
 * lookup_host and each address is tried in order until one connects, as Go's
 * dialSerial; the first failure is reported if none does. Go's
 * Happy-Eyeballs racing is not done.
 */

mode[functional];

use[std::core::strings];
use[std::fs::error];
use[std::time::clock];
use[std::net::address];
use[std::net::resolve];
use[std::net::ipnet];
use[std::net::tcp];
use[std::net::udp];
use[std::io::concurrency];
use[std::io::threaded];

// 4, 6, 0 (either) for a tcp*/udp* network; -1 when the network is not
// of the given kind ("tcp" or "udp").
private func family_filter[network: str, kind: str] return[i64] {
    if[strings::equal[network, kind]] {
        return 0;
    };
    if[!strings::starts_with[network, kind] || network.len != kind.len + 1] {
        return 0 - 1;
    };
    expr c = network[kind.len];
    if[c == 52] { return 4; };
    if[c == 54] { return 6; };
    return 0 - 1;
}

private func family_ok[a: address::SocketAddr, fam: i64] return[bool] {
    if[fam == 4] { return address::socket_addr_is_v4[a]; };
    if[fam == 6] { return address::socket_addr_is_v6[a]; };
    return true;
}

private func resolve_error[e: resolve::ResolveError] return[error::IOError] {
    match e {
        NotFound => { return error::IOError.NotFound; },
        Timeout => { return error::IOError.Timeout; },
        Canceled => { return error::IOError.Canceled; },
        InvalidName => { return error::IOError.InvalidInput; },
        InvalidSocketAddr => { return error::IOError.InvalidInput; },
        _ => { return error::IOError.Other; },
    };
}

// Resolve "host:port" for network into candidate addresses (Go's
// resolveAddrList). An empty host means the local system: loopback for
// dialing, the unspecified address for listening.
func resolve_addrs[network: str, kind: str, hostport: str, listening: bool] return[resolve::AddrList!error::IOError] {
    mut blocking                  = threaded::threaded_new[];
    expr rt: concurrency::runtime = addr[blocking];
    return resolve_addrs_on[rt, network, kind, hostport, listening, 0];
}

// resolve_addrs with DNS through rt under an absolute deadline (0: none).
func resolve_addrs_on[
    rt: noescape concurrency::runtime,
    network: str,
    kind: str,
    hostport: str,
    listening: bool,
    deadline_ns: i64,
] return[resolve::AddrList!error::IOError] {
    expr fam = family_filter[network, kind];
    if[fam < 0] {
        return Err[error::IOError.Unsupported];
    };
    mut hp = ipnet::HostPort[host = "", port = ""];
    match ipnet::split_host_port[hostport] {
        Ok[v] => { set hp = v; },
        Err[e] => { return Err[error::IOError.InvalidInput]; },
    };
    mut port: i64 = 0;
    match ipnet::lookup_port[kind, hp.port] {
        Ok[p] => { set port = p; },
        Err[e] => { return Err[error::IOError.InvalidInput]; },
    };
    mut out = resolve::addr_list_new[];
    if[hp.host.len == 0] {
        mut ip = address::ip_addr_v4[address::ipv4_loopback[]];
        if[listening] {
            set ip = address::ip_addr_v4[address::ipv4_unspecified[]];
        };
        if[fam == 6] {
            if[listening] {
                set ip = address::ip_addr_v6[address::ipv6_unspecified[]];
            } else {
                set ip = address::ip_addr_v6[address::ipv6_loopback[]];
            };
        };
        out.push[address::socket_addr_from_ip[ip, port as u16]];
        return Ok[out];
    };
    mut all = resolve::addr_list_new[];
    match resolve::lookup_host_on[rt, hp.host, port as u16, deadline_ns] {
        Ok[list] => { set all = list; },
        Err[e] => { return Err[resolve_error[e]]; },
    };
    over[i = 0 until (all.count[] as u64)] {
        expr a = all.get[i as i64];
        if[family_ok[a, fam]] {
            out.push[a];
        };
    };
    if[out.count[] == 0] {
        return Err[error::IOError.NotFound];
    };
    return Ok[out];
}

// Go's net.Dial for TCP networks.
func dial_tcp[network: str, hostport: str] return[own tcp::TcpStream!error::IOError] {
    expr addrs    = resolve_addrs[network, "tcp", hostport, false]?;
    mut first_err = error::IOError.NotFound;
    over[i = 0 until (addrs.count[] as u64)] {
        match tcp::tcp_connect[addrs.get[i as i64]] {
            Ok[s] => { return Ok[s]; },
            Err[e] => {
                if[i == 0] {
                    set first_err = e;
                };
            },
        };
    };
    return Err[first_err];
}

// Go's net.DialTimeout: one overall deadline, split across the candidate
// addresses with Go's partialDeadline (each gets remaining/left, at least
// 2 s when that much remains).
func dial_tcp_timeout[network: str, hostport: str, timeout_ms: i64] return[own tcp::TcpStream!error::IOError] {
    if[timeout_ms <= 0] {
        return Err[error::IOError.InvalidInput];
    };
    expr deadline = clock::clock[] + timeout_ms;
    expr addrs    = resolve_addrs[network, "tcp", hostport, false]?;
    expr n        = addrs.count[];
    mut first_err = error::IOError.Timeout;
    over[i = 0 until (n as u64)] {
        expr remaining = deadline - clock::clock[];
        if[remaining <= 0] {
            if[i == 0] {
                return Err[error::IOError.Timeout];
            };
            return Err[first_err];
        };
        mut part = remaining / (n - (i as i64));
        if[part < 2000] {
            if[remaining < 2000] {
                set part = remaining;
            } else {
                set part = 2000;
            };
        };
        match tcp::tcp_connect_timeout[addrs.get[i as i64], part] {
            Ok[s] => { return Ok[s]; },
            Err[e] => {
                if[i == 0] {
                    set first_err = e;
                };
            },
        };
    };
    return Err[first_err];
}

// Runtime-backed dial: candidates are tried in order under one absolute
// monotonic deadline (0: none); the connect suspends through rt.
func dial_tcp_deadline_on[
    rt: noescape concurrency::runtime,
    network: str,
    hostport: str,
    deadline_ns: i64,
] return[own tcp::TcpStream!error::IOError] {
    expr addrs    = resolve_addrs_on[rt, network, "tcp", hostport, false, deadline_ns]?;
    mut first_err = error::IOError.NotFound;
    over[i = 0 until (addrs.count[] as u64)] {
        match tcp::tcp_connect_deadline_on[rt, addrs.get[i as i64], deadline_ns] {
            Ok[s] => { return Ok[s]; },
            Err[e] => {
                if[e == error::IOError.Timeout || e == error::IOError.Canceled] { return Err[e]; };
                if[i == 0] { set first_err = e; };
            },
        };
    };
    return Err[first_err];
}

// Go's net.Listen for TCP networks: the first resolved address is bound.
func listen_tcp[network: str, hostport: str] return[own tcp::TcpListener!error::IOError] {
    expr addrs = resolve_addrs[network, "tcp", hostport, true]?;
    return tcp::tcp_bind[addrs.get[0]];
}

// Go's net.Dial("udp", ...): an unbound socket of the right family,
// connected to the first resolved address.
func dial_udp[network: str, hostport: str] return[own udp::UdpSocket!error::IOError] {
    expr addrs  = resolve_addrs[network, "udp", hostport, false]?;
    expr target = addrs.get[0];
    mut local   = address::socket_addr_v4[address::ipv4_unspecified[], 0];
    if[address::socket_addr_is_v6[target]] {
        set local = address::socket_addr_v6[address::ipv6_unspecified[], 0, 0, 0];
    };
    mut s = udp::udp_bind[local]?;
    match s.connect[target] {
        Ok[k] => { return Ok[s]; },
        Err[e] => {
            s.close[];
            return Err[e];
        },
    };
}

// Go's net.ListenPacket / ListenUDP.
func listen_udp[network: str, hostport: str] return[own udp::UdpSocket!error::IOError] {
    expr addrs = resolve_addrs[network, "udp", hostport, true]?;
    return udp::udp_bind[addrs.get[0]];
}
