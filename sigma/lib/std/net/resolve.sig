/*
 * std/net/resolve — host name resolution (book 25.5.9), after musl's
 * lookup_name.c / name_from_hosts / name_from_dns and the DNS wire format of
 * res_mkquery.c, dns_parse.c and ns_parse.c.
 *
 *   mut addrs = net::lookup_host["example.com", 443]?;
 *   mut a = addrs.get[0];
 *   mut all = net::to_socket_addrs["localhost:8080"]?;
 *
 * The order matches musl: a numeric literal, then /etc/hosts, then DNS.
 * DNS is a UDP stub client (A and AAAA, CNAME following, one timeout per
 * nameserver); /etc/resolv.conf supplies nameservers, timeout, attempts and
 * ndots. Search domains are not applied yet.
 *
 * lookup_host_on / to_socket_addrs_on run the DNS exchanges through a
 * runtime (a task parks on the socket instead of blocking its thread) under
 * one absolute deadline (0: none); each exchange is still bounded by the
 * resolv.conf timeout. The blocking forms drive the same code through a
 * local threaded runtime. /etc/hosts and resolv.conf are small local files
 * and are read synchronously.
 *
 * An AddrList is a fixed array of 48 addresses (musl's MAXADDRS), so a result
 * owns no heap memory and needs no deinit.
 */

mode[functional];

use[std::core::strings];
use[std::core::bytes];
use[std::collections::text];
use[std::fs::file];
use[std::fs::error];
use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::net::address];
use[std::net::socket];
use[std::io::concurrency];
use[std::io::threaded];
use[std::platform::syscall::errno];

errset ResolveError {
    NotFound;
    InvalidName;
    InvalidSocketAddr;
    Timeout;
    ServerFailure;
    Malformed;
    NoNameserver;
    Truncated;
    Io;
    Canceled;
}

const MAX_ADDRS: i64 = 48;
const MAX_NS: i64    = 3;
const DNS_A: i64     = 1;
const DNS_CNAME: i64 = 5;
const DNS_AAAA: i64  = 28;
const DNS_PORT: i64  = 53;

// musl's MAXADDRS; no allocation, so the value can be returned and copied
store AddrList {
    mut addrs: array[address::SocketAddr, 48];
    mut len:   i64;

    op count[self: AddrList] return[i64] {
        return self.len;
    }

    op get[self: AddrList, i: i64] return[address::SocketAddr] {
        if[i < 0 || i >= self.len] {
            panic["address list index out of bounds"];
        };
        return self.addrs[i];
    }

    // append a, skipping duplicates; false when the list is full
    op push[self: AddrList, a: address::SocketAddr] return[bool] {
        over[i = 0 until self.len] {
            if[address::socket_addr_equal[self.addrs[i], a]] {
                return true;
            };
        };
        if[self.len >= MAX_ADDRS] {
            return false;
        };
        set self.addrs[self.len] = a;
        set self.len += 1;
        return true;
    }
}

func addr_list_new[] return[AddrList] {
    return AddrList[len = 0];
}

private func addr_add[list: noescape ptr[AddrList], a: address::SocketAddr] return[bool] {
    if[list.len >= MAX_ADDRS] {
        return false;
    };
    over[i = 0 until list.len] {
        if[socket_addr_equal[list.addrs[i], a]] {
            return true;
        };
    };
    set list.addrs[list.len] = a;
    set list.len += 1;
    return true;
}

func socket_addr_equal[a: address::SocketAddr, b: address::SocketAddr] return[bool] {
    if[a.family != b.family] {
        return false;
    };
    if[address::socket_addr_port[a] != address::socket_addr_port[b]] {
        return false;
    };
    if[a.family == (consts::AF_INET as u16)] {
        return address::ipv4_equal[a.v4.ip, b.v4.ip];
    };
    return address::ipv6_equal[a.v6.ip, b.v6.ip] &&
        a.v6.flowinfo == b.v6.flowinfo && a.v6.scope_id == b.v6.scope_id;
}

// ---- small text helpers -----------------------------------------------------------------------

private func strip_root[s: str] return[str] {
    if[s.len > 0 && s[s.len - 1] == 46] {
        return s[0 until (s.len - 1)];
    };
    return s;
}

private func skip_space[s: str, at: i64] return[i64] {
    mut p = at;
    limit[p < (s.len as i64) && strings::is_space[s[p]]][p += 1] {
    };
    return p;
}

private func token_end[s: str, at: i64] return[i64] {
    mut p = at;
    limit[p < (s.len as i64) && !strings::is_space[s[p]]][p += 1] {
    };
    return p;
}

// decimal 0..limit_v; -1 when invalid or over the limit
private func parse_dec[s: str, max_v: i64] return[i64] {
    if[s.len == 0 || s.len > 10] {
        return 0 - 1;
    };
    mut v: i64 = 0;
    over[i = 0 until s.len] {
        if[!strings::is_digit[s[i]]] {
            return 0 - 1;
        };
        set v = v * 10 + ((s[i] - 48) as i64);
        if[v > max_v] {
            return 0 - 1;
        };
    };
    return v;
}

private func parse_port[s: str] return[i64] {
    return parse_dec[s, 65535];
}

// suffix after "name:"; -1 if the prefix does not match
private func option_value[s: str, prefix: str] return[i64] {
    if[!strings::starts_with[s, prefix]] {
        return 0 - 1;
    };
    return parse_dec[s[prefix.len until s.len], 4294967295];
}

// ---- /etc/hosts -------------------------------------------------------------------------------

func parse_hosts_text[content: str, host: str, port: u16] return[AddrList] {
    mut out     = addr_list_new[];
    expr wanted = strip_root[host];
    if[wanted.len == 0] {
        return out;
    };
    mut line_start: i64 = 0;
    limit[line_start <= (content.len as i64)] {
        mut line_end = line_start;
        limit[line_end < (content.len as i64) && content[line_end] != 10][line_end += 1] {
        };
        mut line  = content[line_start until (line_end as u64)];
        expr hash = strings::find_byte[line, 35];
        if[hash >= 0] {
            set line = line[0 until (hash as u64)];
        };

        mut p        = skip_space[line, 0];
        expr ip_end  = token_end[line, p];
        expr ip_text = line[p until (ip_end as u64)];
        match address::ip_addr_parse[ip_text] {
            Ok[ip] => {
                mut matched = false;
                set p       = ip_end;
                limit[p < (line.len as i64)] {
                    set p = skip_space[line, p];
                    if[p >= (line.len as i64)] {
                        break;
                    };
                    expr e = token_end[line, p];
                    if[strings::equal_fold[line[p until (e as u64)], wanted]] {
                        set matched = true;
                        break;
                    };
                    set p = e;
                };
                if[matched] {
                    addr_add[addr[out], address::socket_addr_from_ip[ip, port]];
                };
            },
            Err[e] => {},
        };

        set line_start = line_end + 1;
        if[line_end >= (content.len as i64)] {
            break;
        };
    };
    return out;
}

func lookup_hosts[host: str, port: u16] return[AddrList] {
    mut out = addr_list_new[];
    match file::load["/etc/hosts"] {
        Ok[body] => {
            set out = parse_hosts_text[body, host, port];
            text::free[body];
        },
        Err[e] => {},
    };
    return out;
}

// ---- /etc/resolv.conf -------------------------------------------------------------------------

store ResolvConf {
    mut ns:         array[address::SocketAddr, 3];
    mut nns:        i64;
    mut timeout_ms: i64;
    mut attempts:   i64;
    mut ndots:      i64;
}

func default_resolv[] return[ResolvConf] {
    mut c       = ResolvConf[nns = 0, timeout_ms = 5000, attempts = 2, ndots = 1];
    set c.ns[0] = address::socket_addr_v4[address::ipv4_loopback[], DNS_PORT as u16];
    set c.nns   = 1;
    return c;
}

func parse_resolv_text[content: str] return[ResolvConf] {
    mut c               = default_resolv[];
    set c.nns           = 0;
    mut line_start: i64 = 0;
    limit[line_start <= (content.len as i64)] {
        mut line_end = line_start;
        limit[line_end < (content.len as i64) && content[line_end] != 10][line_end += 1] {
        };
        mut line  = content[line_start until (line_end as u64)];
        expr hash = strings::find_byte[line, 35];
        if[hash >= 0] {
            set line = line[0 until (hash as u64)];
        };
        mut p    = skip_space[line, 0];
        expr w   = token_end[line, p];
        expr key = line[p until (w as u64)];
        set p    = w;
        if[strings::equal[key, "nameserver"] && c.nns < MAX_NS && p < (line.len as i64)] {
            set p = skip_space[line, p];
            if[p < (line.len as i64)] {
                expr e = token_end[line, p];
                match address::ip_addr_parse[line[p until (e as u64)]] {
                    Ok[ip] => {
                        set c.ns[c.nns] = address::socket_addr_from_ip[ip, DNS_PORT as u16];
                        set c.nns += 1;
                    },
                    Err[e2] => {},
                };
            };
        } elif[strings::equal[key, "options"]] {
            limit[p < (line.len as i64)] {
                set p = skip_space[line, p];
                if[p >= (line.len as i64)] {
                    break;
                };
                expr e       = token_end[line, p];
                expr opt     = line[p until (e as u64)];
                expr timeout = option_value[opt, "timeout:"];
                if[timeout >= 0] {
                    set c.timeout_ms = timeout * 1000;
                };
                expr attempts = option_value[opt, "attempts:"];
                if[attempts >= 0] {
                    set c.attempts = attempts;
                };
                expr ndots = option_value[opt, "ndots:"];
                if[ndots >= 0] {
                    set c.ndots = ndots;
                };
                set p = e;
            };
        };
        set line_start = line_end + 1;
        if[line_end >= (content.len as i64)] {
            break;
        };
    };
    if[c.nns == 0] {
        // musl falls back to the loopback nameserver but keeps the options it
        // parsed, so only the nameserver list is filled in here.
        set c.ns[0] = address::socket_addr_v4[address::ipv4_loopback[], DNS_PORT as u16];
        set c.nns   = 1;
    };
    return c;
}

func load_resolv_conf[] return[ResolvConf] {
    match file::load["/etc/resolv.conf"] {
        Ok[body] => {
            expr c = parse_resolv_text[body];
            text::free[body];
            return c;
        },
        Err[e] => { return default_resolv[]; },
    };
}

// ---- DNS wire format --------------------------------------------------------------------------

// Build a recursive A/AAAA query. The returned length, or -1 for a bad name.
func dns_build_query[name: str, id: i64, qtype: i64, buf: mut slice[u8]] return[i64] {
    expr n = strip_root[name];
    if[n.len == 0 || n.len > 253] {
        return 0 - 1;
    };
    mut k: i64 = 0;
    limit[k < 12][k += 1] {
        set buf[k] = 0;
    };
    bytes::write_be16_at[buf, 0, id & 65535];
    bytes::write_be16_at[buf, 2, 256]; // RD
    bytes::write_be16_at[buf, 4, 1];   // QDCOUNT
    mut p: i64     = 12;
    mut start: i64 = 0;
    mut i: i64     = 0;
    limit[i <= (n.len as i64)] {
        if[i == (n.len as i64) || n[i] == 46] {
            expr label_len = i - start;
            if[label_len <= 0 || label_len > 63 || p + label_len + 1 > (buf.len as i64)] {
                return 0 - 1;
            };
            set buf[p] = (label_len & 255) as u8;
            set p += 1;
            mut j: i64 = 0;
            limit[j < label_len][j += 1] {
                set buf[p] = n[start + j];
                set p += 1;
            };
            set start = i + 1;
        };
        if[i == (n.len as i64)] {
            break;
        };
        set i += 1;
    };
    if[p + 5 > (buf.len as i64)] {
        return 0 - 1;
    };
    set buf[p] = 0;
    set p += 1;
    bytes::write_be16_at[buf, p, qtype];
    set p += 2;
    bytes::write_be16_at[buf, p, 1]; // IN
    set p += 2;
    return p;
}

// the wire length of the name at at (labels, or one compression pointer)
private func dns_name_len[pkt: slice[u8], at: i64] return[i64] {
    mut p = at;
    over[hop = 0 until 128] {
        if[p < 0 || p >= (pkt.len as i64)] {
            return 0 - 1;
        };
        expr c = pkt[p] as i64;
        if[c == 0] {
            return p + 1 - at;
        };
        if[(c & 192) == 192] {
            if[p + 1 >= (pkt.len as i64)] {
                return 0 - 1;
            };
            return p + 2 - at;
        };
        if[(c & 192) != 0 || p + 1 + c > (pkt.len as i64)] {
            return 0 - 1;
        };
        set p += 1 + c;
    };
    return 0 - 1;
}

// Expand a possibly compressed name; the dotted length, or -1.
private func dns_name_expand[pkt: slice[u8], at: i64, out: mut slice[u8]] return[i64] {
    mut p           = at;
    mut resume: i64 = 0;
    mut jumped      = false;
    mut o: i64      = 0;
    over[hop = 0 until 128] {
        if[p < 0 || p >= (pkt.len as i64)] {
            return 0 - 1;
        };
        expr c = pkt[p] as i64;
        if[c == 0] {
            return o;
        };
        if[(c & 192) == 192] {
            if[p + 1 >= (pkt.len as i64)] {
                return 0 - 1;
            };
            expr next = ((c & 63) << 8) | (pkt[p + 1] as i64);
            if[!jumped] {
                set resume = p + 2;
                set jumped = true;
            };
            set p = next;
        } else {
            if[(c & 192) != 0 || c == 0 || p + 1 + c > (pkt.len as i64)] {
                return 0 - 1;
            };
            if[o > 0] {
                if[o >= (out.len as i64)] {
                    return 0 - 1;
                };
                set out[o] = 46;
                set o += 1;
            };
            mut j: i64 = 0;
            limit[j < c][j += 1] {
                if[o >= (out.len as i64)] {
                    return 0 - 1;
                };
                set out[o] = pkt[p + 1 + j];
                set o += 1;
            };
            set p += 1 + c;
        };
    };
    return 0 - 1;
}

store DnsReply {
    mut addrs:     AddrList;
    mut cname:     array[u8, 256];
    mut cname_len: i64;
    mut rcode:     i64;
}

// Parse one response into reply; the number of addresses added.
private func dns_parse_response[
    pkt: slice[u8],
    want: i64,
    port: u16,
    question: str,
    reply: noescape ptr[DnsReply],
] return[i64!ResolveError] {
    if[pkt.len < 12] {
        return Err[ResolveError.Malformed];
    };
    expr flags = bytes::read_be16_at[pkt, 2];
    if[(flags & 32768) == 0] {
        return Err[ResolveError.Malformed];
    };
    // This resolver only emits a single standard IN question. Reject replies
    // for a different opcode/question instead of interpreting their answers.
    if[(flags & 30720) != 0] {
        return Err[ResolveError.Malformed];
    };
    if[(flags & 512) != 0] {
        return Err[ResolveError.Truncated];
    };
    set reply.rcode = flags & 15;
    mut p           = 12;
    expr qd         = bytes::read_be16_at[pkt, 4];
    expr an         = bytes::read_be16_at[pkt, 6];
    if[qd != 1] {
        return Err[ResolveError.Malformed];
    };
    expr qnl = dns_name_len[pkt, p];
    if[qnl < 0 || p + qnl + 4 > (pkt.len as i64)] {
        return Err[ResolveError.Malformed];
    };
    mut qname: array[u8, 256];
    expr qname_len = dns_name_expand[pkt, p, qname[..]];
    if[qname_len < 0] {
        return Err[ResolveError.Malformed];
    };
    if[question.len > 0 && !strings::equal_fold[qname[0 until (qname_len as u64)] as str, question]] {
        return Err[ResolveError.Malformed];
    };
    set p += qnl;
    if[bytes::read_be16_at[pkt, p + 2] != 1 ||
        (question.len > 0 && bytes::read_be16_at[pkt, p] != want)] {
        return Err[ResolveError.Malformed];
    };
    set p += 4;
    over[a = 0 until an] {
        expr nl = dns_name_len[pkt, p];
        if[nl < 0 || p + nl + 10 > (pkt.len as i64)] {
            return Err[ResolveError.Malformed];
        };
        mut owner: array[u8, 256];
        expr owner_len = dns_name_expand[pkt, p, owner[..]];
        if[owner_len < 0] {
            return Err[ResolveError.Malformed];
        };
        expr owner_matches = question.len == 0 ||
            strings::equal_fold[owner[0 until (owner_len as u64)] as str, question];
        set p += nl;
        expr rtype  = bytes::read_be16_at[pkt, p];
        expr rclass = bytes::read_be16_at[pkt, p + 2];
        expr rdlen  = bytes::read_be16_at[pkt, p + 8];
        set p += 10;
        if[rdlen < 0 || p + rdlen > (pkt.len as i64)] {
            return Err[ResolveError.Malformed];
        };
        if[owner_matches && rclass == 1 && rtype == want && want == DNS_A && rdlen == 4] {
            expr ip = address::ipv4_addr[pkt[p] as i64, pkt[p + 1] as i64, pkt[p + 2] as i64, pkt[p + 3] as i64];
            addr_add[addr[reply.addrs], address::socket_addr_v4[ip, port]];
        } elif[owner_matches && rclass == 1 && rtype == want && want == DNS_AAAA && rdlen == 16] {
            mut segs: array[u16, 8];
            mut s: i64 = 0;
            limit[s < 8][s += 1] {
                set segs[s] = (((pkt[p + s * 2] as u16) << 8) | (pkt[p + s * 2 + 1] as u16));
            };
            addr_add[
                addr[reply.addrs],
                address::socket_addr_v6[address::Ipv6Addr[segments = segs], port, 0, 0],
            ];
        } elif[owner_matches && rclass == 1 && rtype == DNS_CNAME && reply.cname_len == 0] {
            expr cname_wire_len = dns_name_len[pkt, p];
            if[cname_wire_len < 0 || cname_wire_len != rdlen] {
                return Err[ResolveError.Malformed];
            };
            expr clen = dns_name_expand[pkt, p, reply.cname[..]];
            if[clen <= 0] {
                return Err[ResolveError.Malformed];
            };
            set reply.cname_len = clen;
        };
        set p += rdlen;
    };
    return Ok[reply.addrs.len];
}

// Parse a captured DNS response into addresses (A or AAAA). This is the
// packet-level half of the resolver, exposed for tests and for callers that
// already have a reply; dns_query_type uses the CNAME-aware form below.
func dns_parse_addresses[pkt: slice[u8], want: i64, port: u16] return[AddrList!ResolveError] {
    mut reply = DnsReply[cname_len = 0, rcode = 0];
    match dns_parse_response[pkt, want, port, "", addr[reply]] {
        Ok[k] => {
            if[reply.rcode == 3] {
                return Err[ResolveError.NotFound];
            };
            if[reply.rcode != 0] {
                return Err[ResolveError.ServerFailure];
            };
            return Ok[reply.addrs];
        },
        Err[e] => { return Err[e]; },
    };
}

// ---- resolver ---------------------------------------------------------------------------------

mut g_dns_id: i64 = 0;

private func next_dns_id[] return[i64] {
    set g_dns_id = (g_dns_id + 1) & 65535;
    return (g_dns_id + (calls::sys_getpid[] * 31)) & 65535;
}

// Parse one validated response and either collect its addresses or follow
// its CNAME. Socket ownership remains with dns_query_type.
private func dns_process_reply[
    rt: noescape concurrency::runtime,
    deadline_ns: i64,
    conf: ResolvConf,
    ns: address::SocketAddr,
    pkt: slice[u8],
    name: str,
    qtype: i64,
    port: u16,
    depth: i64,
    out: noescape ptr[AddrList],
] return[i64!ResolveError] {
    mut reply = DnsReply[cname_len = 0, rcode = 0];
    match dns_parse_response[pkt, qtype, port, name, addr[reply]] {
        Ok[k] => {
            if[reply.rcode == 3] {
                return Err[ResolveError.NotFound];
            };
            if[reply.rcode != 0] {
                return Err[ResolveError.ServerFailure];
            };
            if[k > 0] {
                over[i = 0 until reply.addrs.len] {
                    addr_add[out, reply.addrs.addrs[i]];
                };
                return Ok[k];
            };
            if[reply.cname_len > 0] {
                expr target = reply.cname[0 until (reply.cname_len as u64)] as str;
                return dns_query_type_on[rt, deadline_ns, conf, ns, target, port, qtype, depth + 1, out];
            };
            return Err[ResolveError.NotFound];
        },
        Err[e] => { return Err[e]; },
    };
}

private func resolve_io_error[e: error::IOError] return[ResolveError] {
    match e {
        Timeout => { return ResolveError.Timeout; },
        WouldBlock => { return ResolveError.Timeout; },
        UnexpectedEof => { return ResolveError.Malformed; },
        _ => {},
    };
    return ResolveError.Io;
}

// The deadline for one exchange: the resolv.conf timeout, capped by the
// caller's overall deadline (0: none).
private func exchange_deadline[conf: ResolvConf, deadline_ns: i64] return[i64] {
    mut d = concurrency::now_ns[] + conf.timeout_ms * 1000000;
    if[deadline_ns != 0 && deadline_ns < d] { set d = deadline_ns; };
    return d;
}

private func wait_error[waited: i64] return[ResolveError] {
    if[waited == concurrency::FD_CANCELED] { return ResolveError.Canceled; };
    return ResolveError.Timeout;
}

// Wait until fd is ready for ev (readable when want_read) before deadline.
private func dns_wait[
    rt: noescape concurrency::runtime,
    fd: i64,
    want_read: bool,
    deadline: i64,
] return[i64!ResolveError] {
    mut waited: i64 = 0;
    if[want_read] {
        set waited = concurrency::wait_readable_until[rt, fd, deadline];
    } else {
        set waited = concurrency::wait_writable_until[rt, fd, deadline];
    };
    if[waited == concurrency::FD_READY] { return Ok[0]; };
    return Err[wait_error[waited]];
}

// Nonblocking stream transfer of all of buf (send when !read).
private func dns_stream_all[
    rt: noescape concurrency::runtime,
    fd: i64,
    buf: mut slice[u8],
    read: bool,
    deadline: i64,
] return[i64!ResolveError] {
    mut done: i64 = 0;
    expr total    = buf.len as i64;
    limit[done < total] {
        mut rc: i64 = 0;
        if[read] {
            set rc = socket::recv_stream_raw[fd, buf[(done as u64) until (total as u64)]];
        } else {
            set rc = socket::send_stream_raw[fd, buf[(done as u64) until (total as u64)]];
        };
        if[rc > 0] { set done += rc; continue; };
        if[rc == 0] {
            if[read] { return Err[ResolveError.Malformed]; };
            return Err[ResolveError.Io];
        };
        expr e = 0 - rc;
        if[e == errno::EINTR] { continue; };
        if[e != errno::EAGAIN && e != errno::EWOULDBLOCK] { return Err[ResolveError.Io]; };
        dns_wait[rt, fd, read, deadline]?;
    };
    return Ok[done];
}

// DNS over TCP uses a two-byte network-order length prefix. It is used when
// a UDP answer sets TC, as required by the DNS transport rules.
private func dns_exchange_tcp[
    rt: noescape concurrency::runtime,
    deadline_ns: i64,
    ns: address::SocketAddr,
    conf: ResolvConf,
    query: slice[u8],
    pkt: mut slice[u8],
] return[i64!ResolveError] {
    mut domain: i64 = consts::AF_INET;
    if[address::socket_addr_is_v6[ns]] {
        set domain = consts::AF_INET6;
    };
    expr deadline = exchange_deadline[conf, deadline_ns];
    mut fd: i64   = 0;
    match socket::open[domain, consts::SOCK_STREAM | consts::SOCK_CLOEXEC | consts::SOCK_NONBLOCK, 0] {
        Ok[f] => { set fd = f; },
        Err[e] => { return Err[ResolveError.Io]; },
    };
    expr rc = socket::connect_addr_raw[fd, ns];
    if[rc < 0] {
        expr e = 0 - rc;
        if[e != errno::EINPROGRESS && e != errno::EALREADY && e != errno::EINTR] {
            file::close[fd];
            return Err[ResolveError.Io];
        };
        match dns_wait[rt, fd, false, deadline] {
            Ok[n] => {},
            Err[we] => { file::close[fd]; return Err[we]; },
        };
        match socket::get_int_opt[fd, consts::SOL_SOCKET, consts::SO_ERROR] {
            Ok[so_error] => {
                if[so_error != 0] { file::close[fd]; return Err[ResolveError.Io]; };
            },
            Err[e2] => { file::close[fd]; return Err[ResolveError.Io]; },
        };
    };

    mut frame: array[u8, 514];
    bytes::write_be16_at[frame[..], 0, query.len as i64];
    mut i: i64 = 0;
    limit[i < (query.len as i64)][i += 1] {
        set frame[i + 2] = query[i];
    };
    expr frame_len = query.len as i64 + 2;
    match dns_stream_all[rt, fd, frame[0 until (frame_len as u64)], false, deadline] {
        Ok[n] => {},
        Err[e] => { file::close[fd]; return Err[e]; },
    };
    mut size_buf: array[u8, 2];
    match dns_stream_all[rt, fd, size_buf[..], true, deadline] {
        Ok[n] => {},
        Err[e] => { file::close[fd]; return Err[e]; },
    };
    expr body_len = bytes::read_be16_at[size_buf[..], 0];
    if[body_len < 12 || body_len > (pkt.len as i64)] {
        file::close[fd];
        return Err[ResolveError.Malformed];
    };
    match dns_stream_all[rt, fd, pkt[0 until (body_len as u64)], true, deadline] {
        Ok[n] => {},
        Err[e] => { file::close[fd]; return Err[e]; },
    };
    file::close[fd];
    if[(bytes::read_be16_at[pkt, 2] & 512) != 0] {
        return Err[ResolveError.Truncated];
    };
    return Ok[body_len];
}

// Receive one datagram from fd before deadline: its length, the source in peer.
private func dns_recv[
    rt: noescape concurrency::runtime,
    fd: i64,
    pkt: mut slice[u8],
    peer: noescape ptr[address::SocketAddr],
    deadline: i64,
] return[i64!ResolveError] {
    limit {
        expr rc = socket::recv_dgram_raw[fd, pkt, peer, true, 0];
        if[rc >= 0] { return Ok[rc]; };
        expr e = 0 - rc;
        if[e == errno::EINTR] { continue; };
        if[e != errno::EAGAIN && e != errno::EWOULDBLOCK] { return Err[ResolveError.Io]; };
        dns_wait[rt, fd, true, deadline]?;
    };
    return Err[ResolveError.Io];
}

// one A or AAAA exchange with one nameserver, following CNAMEs to depth 4
func dns_query_type[
    conf: ResolvConf,
    ns: address::SocketAddr,
    name: str,
    port: u16,
    qtype: i64,
    depth: i64,
    out: noescape ptr[AddrList],
] return[i64!ResolveError] {
    mut blocking                  = threaded::threaded_new[];
    expr rt: concurrency::runtime = addr[blocking];
    return dns_query_type_on[rt, 0, conf, ns, name, port, qtype, depth, out];
}

func dns_query_type_on[
    rt: noescape concurrency::runtime,
    deadline_ns: i64,
    conf: ResolvConf,
    ns: address::SocketAddr,
    name: str,
    port: u16,
    qtype: i64,
    depth: i64,
    out: noescape ptr[AddrList],
] return[i64!ResolveError] {
    if[depth > 4] {
        return Err[ResolveError.NotFound];
    };
    mut qbuf: array[u8, 512];
    expr id   = next_dns_id[];
    expr qlen = dns_build_query[name, id, qtype, qbuf[..]];
    if[qlen < 0] {
        return Err[ResolveError.InvalidName];
    };

    mut domain: i64 = consts::AF_INET;
    if[address::socket_addr_is_v6[ns]] {
        set domain = consts::AF_INET6;
    };
    mut fd: i64 = 0;
    match socket::open[domain, consts::SOCK_DGRAM | consts::SOCK_CLOEXEC, 0] {
        Ok[f] => { set fd = f; },
        Err[e] => { return Err[ResolveError.Io]; },
    };

    mut pkt: array[u8, 2048];
    mut err_code     = ResolveError.Timeout;
    mut attempt: i64 = 0;
    limit[attempt < conf.attempts] {
        if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] {
            set err_code = ResolveError.Timeout;
            break;
        };
        match socket::send_to[fd, qbuf[0 until (qlen as u64)], ns] {
            Ok[n] => {},
            Err[e] => {
                set err_code = ResolveError.Io;
                break;
            },
        };
        expr deadline = exchange_deadline[conf, deadline_ns];
        mut fatal     = false;
        // Keep reading until this attempt's deadline: stray datagrams from
        // other sources or with another ID are ignored, not answers.
        limit {
            mut peer = address::socket_addr_unspecified[];
            expr n = match dns_recv[rt, fd, pkt[..], addr[peer], deadline] {
                Ok[v] => v,
                Err[e] => {
                    set err_code = e;
                    if[e != ResolveError.Timeout] { set fatal = true; };
                    break;
                },
            };
            // Ignore packets that did not come from the configured
            // nameserver. A matching transaction ID alone is not
            // sufficient to accept a UDP DNS response.
            if[n < 12 || bytes::read_be16_at[pkt[..], 0] != (id & 65535) || !socket_addr_equal[peer, ns]] {
                continue;
            };
            expr flags = bytes::read_be16_at[pkt[..], 2];
            if[(flags & 512) != 0] {
                match dns_exchange_tcp[rt, deadline_ns, ns, conf, qbuf[0 until (qlen as u64)], pkt[..]] {
                    Ok[tn] => {
                        if[tn >= 12 && bytes::read_be16_at[pkt[..], 0] == (id & 65535)] {
                            match dns_process_reply[
                                rt,
                                deadline_ns,
                                conf,
                                ns,
                                pkt[0 until (tn as u64)],
                                name,
                                qtype,
                                port,
                                depth,
                                out,
                            ] {
                                Ok[k] => {
                                    file::close[fd];
                                    return Ok[k];
                                },
                                Err[e] => { set err_code = e; },
                            };
                        } else {
                            set err_code = ResolveError.Malformed;
                        };
                    },
                    Err[e] => { set err_code = e; },
                };
            } else {
                match dns_process_reply[
                    rt,
                    deadline_ns,
                    conf,
                    ns,
                    pkt[0 until (n as u64)],
                    name,
                    qtype,
                    port,
                    depth,
                    out,
                ] {
                    Ok[k] => {
                        file::close[fd];
                        return Ok[k];
                    },
                    Err[e] => { set err_code = e; },
                };
            };
            break;
        };
        if[fatal || err_code == ResolveError.Canceled] { break; };
        set attempt += 1;
    };
    file::close[fd];
    return Err[err_code];
}

func lookup_dns[host: str, port: u16, out: noescape ptr[AddrList]] return[i64!ResolveError] {
    mut blocking                  = threaded::threaded_new[];
    expr rt: concurrency::runtime = addr[blocking];
    return lookup_dns_on[rt, host, port, 0, out];
}

func lookup_dns_on[
    rt: noescape concurrency::runtime,
    host: str,
    port: u16,
    deadline_ns: i64,
    out: noescape ptr[AddrList],
] return[i64!ResolveError] {
    expr conf = load_resolv_conf[];
    if[conf.nns == 0] {
        return Err[ResolveError.NoNameserver];
    };
    mut last       = ResolveError.NotFound;
    mut total: i64 = 0;
    over[n = 0 until conf.nns] {
        match dns_query_type_on[rt, deadline_ns, conf, conf.ns[n], host, port, DNS_A, 0, out] {
            Ok[k] => { set total += k; },
            Err[e] => { set last = e; },
        };
        if[last == ResolveError.Canceled] { return Err[last]; };
        match dns_query_type_on[rt, deadline_ns, conf, conf.ns[n], host, port, DNS_AAAA, 0, out] {
            Ok[k] => { set total += k; },
            Err[e] => { set last = e; },
        };
        if[total > 0] {
            return Ok[total];
        };
        if[last == ResolveError.Canceled] { return Err[last]; };
        if[deadline_ns != 0 && concurrency::now_ns[] >= deadline_ns] { return Err[ResolveError.Timeout]; };
    };
    return Err[last];
}

// Numeric first, then /etc/hosts, then DNS (musl's order).
func lookup_host[host: str, port: u16] return[AddrList!ResolveError] {
    mut blocking                  = threaded::threaded_new[];
    expr rt: concurrency::runtime = addr[blocking];
    return lookup_host_on[rt, host, port, 0];
}

func lookup_host_on[
    rt: noescape concurrency::runtime,
    host: str,
    port: u16,
    deadline_ns: i64,
] return[AddrList!ResolveError] {
    mut out   = addr_list_new[];
    expr name = strip_root[host];
    if[name.len == 0] {
        return Err[ResolveError.NotFound];
    };
    match address::ip_addr_parse[name] {
        Ok[ip] => {
            addr_add[addr[out], address::socket_addr_from_ip[ip, port]];
            return Ok[out];
        },
        Err[e] => {},
    };
    set out = lookup_hosts[host, port];
    if[out.len > 0] {
        return Ok[out];
    };
    if[rt.cancel_requested[]] { return Err[ResolveError.Canceled]; };
    match lookup_dns_on[rt, name, port, deadline_ns, addr[out]] {
        Ok[n] => {
            if[n > 0] {
                return Ok[out];
            };
            return Err[ResolveError.NotFound];
        },
        Err[e] => { return Err[e]; },
    };
}

// "host:port", "a.b.c.d:port" or "[ipv6]:port" (Rust's ToSocketAddrs)
func to_socket_addrs[s: str] return[AddrList!ResolveError] {
    mut blocking                  = threaded::threaded_new[];
    expr rt: concurrency::runtime = addr[blocking];
    return to_socket_addrs_on[rt, s, 0];
}

func to_socket_addrs_on[rt: noescape concurrency::runtime, s: str, deadline_ns: i64] return[AddrList!ResolveError] {
    mut out = addr_list_new[];
    match address::socket_addr_parse[s] {
        Ok[a] => {
            addr_add[addr[out], a];
            return Ok[out];
        },
        Err[e] => {},
    };
    expr colon = strings::rfind_byte[s, 58];
    if[colon <= 0 || (colon as u64) + 1 >= s.len] {
        return Err[ResolveError.InvalidSocketAddr];
    };
    expr host = s[0 until (colon as u64)];
    expr port = parse_port[s[(colon as u64) + 1 until s.len]];
    if[port < 0] {
        return Err[ResolveError.InvalidSocketAddr];
    };
    return lookup_host_on[rt, host, port as u16, deadline_ns];
}
