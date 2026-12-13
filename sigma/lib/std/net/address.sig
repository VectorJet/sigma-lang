/*
 * std/net/address — IP and socket addresses (book 25.5.9), after Rust's
 * std::net::{Ipv4Addr, Ipv6Addr, IpAddr, SocketAddr, SocketAddrV4,
 * SocketAddrV6} and musl's inet_pton / inet_ntop shape.
 *
 * Addresses are values: parsing and printing never touches raw memory. The
 * kernel-facing sockaddr layout is kept out of this module (net/socket owns
 * that boundary), so everything here is safe code.
 *
 *   use[std::net];
 *   mut a = net::socket_addr_parse["127.0.0.1:8080"]?;
 *   io::print[net::socket_addr_str[a]?];
 *
 * Printing returns `own str` from the process heap; free it with
 * std::collections::text::free. The *_write forms print into a caller buffer
 * and return the length, for freestanding callers.
 */

mode[functional];

use[std::core::strings];
use[std::collections::text];
use[std::alloc::heap];
use[std::platform::linux::consts];

errset AddrParseError {
    InvalidIpv4;
    InvalidIpv6;
    InvalidSocketAddr;
    InvalidPort;
}

// ---- IPv4 -------------------------------------------------------------------------------------

store Ipv4Addr {
    octets: array[u8, 4];
}

// a.b.c.d
func ipv4_addr[a: i64, b: i64, c: i64, d: i64] return[Ipv4Addr] {
    return Ipv4Addr[octets = [(a & 255) as u8, (b & 255) as u8, (c & 255) as u8, (d & 255) as u8]];
}

func ipv4_loopback[] return[Ipv4Addr] {
    return ipv4_addr[127, 0, 0, 1];
}

func ipv4_unspecified[] return[Ipv4Addr] {
    return ipv4_addr[0, 0, 0, 0];
}

func ipv4_broadcast[] return[Ipv4Addr] {
    return ipv4_addr[255, 255, 255, 255];
}

// host-order u32, as Rust's Ipv4Addr::from(u32)
func ipv4_from_u32[v: u32] return[Ipv4Addr] {
    return Ipv4Addr[octets = [
        ((v >> 24) & 255) as u8,
        ((v >> 16) & 255) as u8,
        ((v >> 8) & 255) as u8,
        (v & 255) as u8,
    ]];
}

func ipv4_to_u32[a: Ipv4Addr] return[u32] {
    return ((a.octets[0] as u32) << 24) | ((a.octets[1] as u32) << 16) |
        ((a.octets[2] as u32) << 8) | (a.octets[3] as u32);
}

func ipv4_equal[a: Ipv4Addr, b: Ipv4Addr] return[bool] {
    over[i = 0 until 4] {
        if[a.octets[i] != b.octets[i]] {
            return false;
        };
    };
    return true;
}

func ipv4_is_unspecified[a: Ipv4Addr] return[bool] {
    return ipv4_to_u32[a] == 0;
}

// one dotted-decimal part; -1 when it is not 0..255 (leading zeros rejected,
// as Rust's parser does, so 010 is not octal)
private func parse_octet[s: str] return[i64] {
    if[s.len == 0 || s.len > 3] {
        return 0 - 1;
    };
    if[s.len > 1 && s[0] == 48] {
        return 0 - 1;
    };
    mut v: i64 = 0;
    over[i = 0 until s.len] {
        if[!strings::is_digit[s[i]]] {
            return 0 - 1;
        };
        set v = v * 10 + ((s[i] - 48) as i64);
    };
    if[v > 255] {
        return 0 - 1;
    };
    return v;
}

// dotted decimal, no leading zeros
func ipv4_parse[s: str] return[Ipv4Addr!AddrParseError] {
    mut octets: array[u8, 4];
    mut part: i64  = 0;
    mut start: u64 = 0;
    mut i: u64     = 0;
    limit[i <= s.len] {
        if[i == s.len || s[i] == 46] {
            if[part >= 4] {
                return Err[AddrParseError.InvalidIpv4];
            };
            expr v = parse_octet[s[start until i]];
            if[v < 0] {
                return Err[AddrParseError.InvalidIpv4];
            };
            set octets[part] = v as u8;
            set part += 1;
            set start = i + 1;
        };
        if[i == s.len] {
            break;
        };
        set i += 1;
    };
    if[part != 4] {
        return Err[AddrParseError.InvalidIpv4];
    };
    return Ok[Ipv4Addr[octets = octets]];
}

// a.b.c.d into buf; the length (no NUL). buf must have room for 15 bytes.
func ipv4_write[a: Ipv4Addr, buf: mut slice[u8]] return[i64] {
    mut o: i64 = 0;
    over[k = 0 until 4] {
        if[k > 0] {
            set buf[o] = 46;
            set o += 1;
        };
        mut tmp: array[u8, 3];
        expr n     = strings::write_i64[tmp[..], a.octets[k] as i64];
        mut j: i64 = 0;
        limit[j < n][j += 1] {
            set buf[o] = tmp[j];
            set o += 1;
        };
    };
    return o;
}

func ipv4_str[a: Ipv4Addr] return[own str!heap::AllocError] {
    mut buf: array[u8, 16];
    expr n = ipv4_write[a, buf[..]];
    return text::concat[buf[0 until (n as u64)] as str, ""];
}

// ---- IPv6 -------------------------------------------------------------------------------------

store Ipv6Addr {
    mut segments: array[u16, 8];
}

// groups a0..a7, in wire order
func ipv6_addr[a0: i64, a1: i64, a2: i64, a3: i64, a4: i64, a5: i64, a6: i64, a7: i64] return[Ipv6Addr] {
    return Ipv6Addr[segments = [
        a0 as u16,
        a1 as u16,
        a2 as u16,
        a3 as u16,
        a4 as u16,
        a5 as u16,
        a6 as u16,
        a7 as u16,
    ]];
}

func ipv6_loopback[] return[Ipv6Addr] {
    return ipv6_addr[0, 0, 0, 0, 0, 0, 0, 1];
}

func ipv6_unspecified[] return[Ipv6Addr] {
    return ipv6_addr[0, 0, 0, 0, 0, 0, 0, 0];
}

func ipv6_equal[a: Ipv6Addr, b: Ipv6Addr] return[bool] {
    over[i = 0 until 8] {
        if[a.segments[i] != b.segments[i]] {
            return false;
        };
    };
    return true;
}

func ipv6_is_unspecified[a: Ipv6Addr] return[bool] {
    return ipv6_equal[a, ipv6_unspecified[]];
}

// 0xffff:a.b.c.d in the last two groups (Rust's to_ipv4_mapped)
func ipv6_to_ipv4_mapped[a: Ipv6Addr] return[Ipv4Addr!AddrParseError] {
    over[i = 0 until 5] {
        if[a.segments[i] != 0] {
            return Err[AddrParseError.InvalidIpv6];
        };
    };
    if[a.segments[5] != 65535] {
        return Err[AddrParseError.InvalidIpv6];
    };
    return Ok[ipv4_addr[
        (a.segments[6] >> 8) as i64,
        (a.segments[6] & 255) as i64,
        (a.segments[7] >> 8) as i64,
        (a.segments[7] & 255) as i64,
    ]];
}

private func hex_value[c: u8] return[i64] {
    if[c >= 48 && c <= 57] {
        return (c - 48) as i64;
    };
    if[c >= 97 && c <= 102] {
        return ((c - 97) + 10) as i64;
    };
    if[c >= 65 && c <= 70] {
        return ((c - 65) + 10) as i64;
    };
    return 0 - 1;
}

// one 1..4 digit hexadecimal group; -1 when invalid
private func parse_hex_group[s: str] return[i64] {
    if[s.len == 0 || s.len > 4] {
        return 0 - 1;
    };
    mut v: i64 = 0;
    over[i = 0 until s.len] {
        expr d = hex_value[s[i]];
        if[d < 0] {
            return 0 - 1;
        };
        set v = (v << 4) | d;
    };
    return v;
}

// Parse one side of an IPv6 address into out[0..n]. `allow_v4` permits a
// trailing embedded IPv4 address, which occupies two groups. Returns the
// group count or -1. An empty side (the empty string) has count 0.
private func parse_v6_side[s: str, out: mut slice[u16], allow_v4: bool] return[i64] {
    if[s.len == 0] {
        return 0;
    };
    mut n: i64     = 0;
    mut start: u64 = 0;
    mut i: u64     = 0;
    limit[i <= s.len] {
        if[i == s.len || s[i] == 58] {
            expr token = s[start until i];
            if[strings::find_byte[token, 46] >= 0] {
                // embedded IPv4: only as the final token
                if[!allow_v4 || i != s.len || n + 2 > (out.len as i64)] {
                    return 0 - 1;
                };
                match ipv4_parse[token] {
                    Ok[a] => {
                        set out[n]     = (((a.octets[0] as u16) << 8) | (a.octets[1] as u16));
                        set out[n + 1] = (((a.octets[2] as u16) << 8) | (a.octets[3] as u16));
                        set n += 2;
                    },
                    Err[e] => { return 0 - 1; },
                };
            } else {
                expr v = parse_hex_group[token];
                if[v < 0 || n >= (out.len as i64)] {
                    return 0 - 1;
                };
                set out[n] = v as u16;
                set n += 1;
            };
            set start = i + 1;
        };
        if[i == s.len] {
            break;
        };
        set i += 1;
    };
    return n;
}

// RFC 4291 text: 8 groups, "::" for the longest run of zero groups, and an
// embedded IPv4 at the end. Zone identifiers belong to SocketAddrV6, not
// here.
func ipv6_parse[s: str] return[Ipv6Addr!AddrParseError] {
    mut segs: array[u16, 8];
    expr dbl = strings::find[s, "::"];
    if[dbl < 0] {
        expr n = parse_v6_side[s, segs[..], true];
        if[n != 8] {
            return Err[AddrParseError.InvalidIpv6];
        };
    } else {
        if[strings::find[s[(dbl + 2) until s.len], "::"] >= 0] {
            return Err[AddrParseError.InvalidIpv6];
        };
        expr head_n = parse_v6_side[s[0 until dbl], segs[..], false];
        if[head_n < 0] {
            return Err[AddrParseError.InvalidIpv6];
        };
        mut tail: array[u16, 7];
        expr tail_n = parse_v6_side[s[(dbl + 2) until s.len], tail[..], true];
        if[tail_n < 0 || head_n + tail_n > 7] {
            return Err[AddrParseError.InvalidIpv6];
        };
        mut k: i64 = 0;
        limit[k < tail_n][k += 1] {
            set segs[8 - tail_n + k] = tail[k];
        };
    };
    return Ok[Ipv6Addr[segments = segs]];
}

private func write_hex_group[v: i64, buf: mut slice[u8], at: i64] return[i64] {
    mut o          = at;
    mut started    = false;
    mut shift: i64 = 12;
    limit[shift >= 0][shift -= 4] {
        expr d = (v >> shift) & 15;
        if[d != 0 || started || shift == 0] {
            mut c: u8 = 48;
            if[d >= 10] {
                set c = (d - 10 + 97) as u8;
            } else {
                set c = (d + 48) as u8;
            };
            set buf[o] = c;
            set o += 1;
            set started = true;
        };
    };
    return o;
}

private func write_dec[v: i64, buf: mut slice[u8], at: i64] return[i64] {
    mut tmp: array[u8, 20];
    expr n     = strings::write_i64[tmp[..], v];
    mut j: i64 = 0;
    mut o      = at;
    limit[j < n][j += 1] {
        set buf[o] = tmp[j];
        set o += 1;
    };
    return o;
}

// RFC 5952 text into buf; the length. buf must have room for 45 bytes.
func ipv6_write[a: Ipv6Addr, buf: mut slice[u8]] return[i64] {
    match ipv6_to_ipv4_mapped[a] {
        Ok[v4] => {
            set buf[0] = 58;
            set buf[1] = 58;
            set buf[2] = 102;
            set buf[3] = 102;
            set buf[4] = 102;
            set buf[5] = 102;
            set buf[6] = 58;
            mut o      = ipv4_write[v4, buf[7 until buf.len]];
            return 7 + o;
        },
        Err[e] => {},
    };

    // longest run of zero groups, first one on a tie, compressed only if > 1
    mut best_start: i64 = 0;
    mut best_len: i64   = 0;
    mut cur_start: i64  = 0;
    mut cur_len: i64    = 0;
    over[i = 0 until 8] {
        if[a.segments[i] == 0] {
            if[cur_len == 0] {
                set cur_start = i as i64;
            };
            set cur_len += 1;
            if[cur_len > best_len] {
                set best_len   = cur_len;
                set best_start = cur_start;
            };
        } else {
            set cur_len = 0;
        };
    };

    mut o: i64     = 0;
    mut i: i64     = 0;
    mut need_colon = false;
    limit[i < 8] {
        if[best_len > 1 && i == best_start] {
            // the separator before the run (if any), then the run's own colon
            set buf[o] = 58;
            set o += 1;
            set buf[o] = 58;
            set o += 1;
            set need_colon = false;
            set i += best_len;
        } else {
            if[need_colon] {
                set buf[o] = 58;
                set o += 1;
            };
            set o          = write_hex_group[a.segments[i] as i64, buf, o];
            set need_colon = true;
            set i += 1;
        };
    };
    return o;
}

func ipv6_str[a: Ipv6Addr] return[own str!heap::AllocError] {
    mut buf: array[u8, 128];
    expr n = ipv6_write[a, buf[..]];
    return text::concat[buf[0 until (n as u64)] as str, ""];
}

// ---- IpAddr -----------------------------------------------------------------------------------

store IpAddr {
    family: u16;
    v4:     Ipv4Addr;
    v6:     Ipv6Addr;
}

func ip_addr_v4[a: Ipv4Addr] return[IpAddr] {
    return IpAddr[family = (consts::AF_INET as u16), v4 = a, v6 = ipv6_unspecified[]];
}

func ip_addr_v6[a: Ipv6Addr] return[IpAddr] {
    return IpAddr[family = (consts::AF_INET6 as u16), v4 = ipv4_unspecified[], v6 = a];
}

func ip_addr_is_v4[a: IpAddr] return[bool] {
    return a.family == (consts::AF_INET as u16);
}

func ip_addr_is_v6[a: IpAddr] return[bool] {
    return a.family == (consts::AF_INET6 as u16);
}

// IPv4 text first, then IPv6 (Rust's IpAddr parser)
func ip_addr_parse[s: str] return[IpAddr!AddrParseError] {
    match ipv4_parse[s] {
        Ok[a] => { return Ok[ip_addr_v4[a]]; },
        Err[e] => {},
    };
    match ipv6_parse[s] {
        Ok[a] => { return Ok[ip_addr_v6[a]]; },
        Err[e] => { return Err[AddrParseError.InvalidIpv6]; },
    };
}

func ip_addr_write[a: IpAddr, buf: mut slice[u8]] return[i64] {
    if[a.family == (consts::AF_INET as u16)] {
        return ipv4_write[a.v4, buf];
    };
    return ipv6_write[a.v6, buf];
}

func ip_addr_str[a: IpAddr] return[own str!heap::AllocError] {
    if[a.family == (consts::AF_INET as u16)] {
        return ipv4_str[a.v4];
    };
    return ipv6_str[a.v6];
}

// ---- Classification (Rust's Ipv4Addr/Ipv6Addr/IpAddr is_* family) -----------------------------

// 127.0.0.0/8
func ipv4_is_loopback[a: Ipv4Addr] return[bool] {
    return a.octets[0] == 127;
}

// 10/8, 172.16/12, 192.168/16 (RFC 1918)
func ipv4_is_private[a: Ipv4Addr] return[bool] {
    expr o0 = a.octets[0] as i64;
    expr o1 = a.octets[1] as i64;
    return o0 == 10 || (o0 == 172 && o1 >= 16 && o1 <= 31) || (o0 == 192 && o1 == 168);
}

// 169.254.0.0/16 (RFC 3927)
func ipv4_is_link_local[a: Ipv4Addr] return[bool] {
    return a.octets[0] == 169 && a.octets[1] == 254;
}

// 224.0.0.0/4
func ipv4_is_multicast[a: Ipv4Addr] return[bool] {
    return (a.octets[0] as i64) >= 224 && (a.octets[0] as i64) <= 239;
}

func ipv4_is_broadcast[a: Ipv4Addr] return[bool] {
    return ipv4_to_u32[a] == (4294967295 as u32);
}

// 192.0.2/24, 198.51.100/24, 203.0.113/24 (RFC 5737)
func ipv4_is_documentation[a: Ipv4Addr] return[bool] {
    expr o0 = a.octets[0] as i64;
    expr o1 = a.octets[1] as i64;
    expr o2 = a.octets[2] as i64;
    return (o0 == 192 && o1 == 0 && o2 == 2) || (o0 == 198 && o1 == 51 && o2 == 100) ||
        (o0 == 203 && o1 == 0 && o2 == 113);
}

// 100.64.0.0/10 (RFC 6598 carrier-grade NAT)
func ipv4_is_shared[a: Ipv4Addr] return[bool] {
    return a.octets[0] == 100 && ((a.octets[1] as i64) & 192) == 64;
}

// 198.18.0.0/15 (RFC 2544)
func ipv4_is_benchmarking[a: Ipv4Addr] return[bool] {
    return a.octets[0] == 198 && ((a.octets[1] as i64) & 254) == 18;
}

// 240.0.0.0/4, excluding the broadcast address
func ipv4_is_reserved[a: Ipv4Addr] return[bool] {
    return ((a.octets[0] as i64) & 240) == 240 && !ipv4_is_broadcast[a];
}

// Globally routable, per the IANA special-purpose registry as Rust applies it.
func ipv4_is_global[a: Ipv4Addr] return[bool] {
    expr o0 = a.octets[0] as i64;
    if[o0 == 0 || ipv4_is_private[a] || ipv4_is_shared[a] || ipv4_is_loopback[a] ||
        ipv4_is_link_local[a] || ipv4_is_documentation[a] || ipv4_is_benchmarking[a] ||
        ipv4_is_reserved[a] || ipv4_is_broadcast[a]] {
        return false;
    };
    // 6a44-relay anycast 192.88.99.2/32
    if[o0 == 192 && a.octets[1] == 88 && a.octets[2] == 99 && a.octets[3] == 2] {
        return false;
    };
    // 192.0.0.0/24 is special-purpose, except .9 and .10 (PCP/TURN anycast)
    if[o0 == 192 && a.octets[1] == 0 && a.octets[2] == 0] {
        return a.octets[3] == 9 || a.octets[3] == 10;
    };
    return true;
}

// ::ffff:a.b.c.d
func ipv4_to_ipv6_mapped[a: Ipv4Addr] return[Ipv6Addr] {
    return ipv6_addr[
        0,
        0,
        0,
        0,
        0,
        65535,
        ((a.octets[0] as i64) << 8) | (a.octets[1] as i64),
        ((a.octets[2] as i64) << 8) | (a.octets[3] as i64),
    ];
}

// ::a.b.c.d (deprecated IPv4-compatible form)
func ipv4_to_ipv6_compatible[a: Ipv4Addr] return[Ipv6Addr] {
    return ipv6_addr[
        0,
        0,
        0,
        0,
        0,
        0,
        ((a.octets[0] as i64) << 8) | (a.octets[1] as i64),
        ((a.octets[2] as i64) << 8) | (a.octets[3] as i64),
    ];
}

// ::1
func ipv6_is_loopback[a: Ipv6Addr] return[bool] {
    return ipv6_equal[a, ipv6_loopback[]];
}

// ff00::/8
func ipv6_is_multicast[a: Ipv6Addr] return[bool] {
    return ((a.segments[0] as i64) & 65280) == 65280;
}

// fc00::/7 (RFC 4193)
func ipv6_is_unique_local[a: Ipv6Addr] return[bool] {
    return ((a.segments[0] as i64) & 65024) == 64512;
}

// fe80::/10
func ipv6_is_unicast_link_local[a: Ipv6Addr] return[bool] {
    return ((a.segments[0] as i64) & 65472) == 65152;
}

// 2001:db8::/32 (RFC 3849)
func ipv6_is_documentation[a: Ipv6Addr] return[bool] {
    return a.segments[0] == 8193 && a.segments[1] == 3512;
}

// 2001:2::/48 (RFC 5180)
func ipv6_is_benchmarking[a: Ipv6Addr] return[bool] {
    return a.segments[0] == 8193 && a.segments[1] == 2 && a.segments[2] == 0;
}

// The 4-bit scope of a multicast address (1 interface, 2 link, 5 site,
// 8 organization, 14 global); -1 when a is not multicast.
func ipv6_multicast_scope[a: Ipv6Addr] return[i64] {
    if[!ipv6_is_multicast[a]] {
        return 0 - 1;
    };
    return (a.segments[0] as i64) & 15;
}

func ipv6_is_unicast[a: Ipv6Addr] return[bool] {
    return !ipv6_is_multicast[a];
}

// Globally reachable, transcribed from Rust's core::net::Ipv6Addr::is_global
// (IANA IPv6 special-purpose registry). Multicast is not special-cased there.
func ipv6_is_global[a: Ipv6Addr] return[bool] {
    expr g0 = a.segments[0] as i64;
    expr g1 = a.segments[1] as i64;
    expr g2 = a.segments[2] as i64;
    expr g3 = a.segments[3] as i64;
    if[ipv6_is_unspecified[a] || ipv6_is_loopback[a] || ipv6_is_ipv4_mapped[a]] {
        return false;
    };
    if[g0 == 100 && g1 == 65435 && g2 == 1] { // 64:ff9b:1::/48
        return false;
    };
    if[g0 == 256 && g1 == 0 && g2 == 0 && (g3 == 0 || g3 == 1)] { // 100::/64, 100:0:0:1::/64
        return false;
    };
    if[g0 == 8193 && g1 < 512] { // 2001::/23
        mut tail_zero = a.segments[2] == 0 && a.segments[3] == 0 && a.segments[4] == 0 &&
            a.segments[5] == 0 && a.segments[6] == 0;
        expr g7       = a.segments[7] as i64;
        expr anycast  = g1 == 1 && tail_zero && g7 >= 1 && g7 <= 3; // 2001:1::1..3
        expr excepted = anycast || g1 == 3 || (g1 == 4 && g2 == 274) || (g1 >= 32 && g1 <= 63);
        if[!excepted] {
            return false;
        };
    };
    if[g0 == 8194 || g0 == 24320] { // 2002::/16, 5f00::/16
        return false;
    };
    return !(ipv6_is_documentation[a] || ipv6_is_unique_local[a] || ipv6_is_unicast_link_local[a]);
}

// ::ffff:0:0/96
func ipv6_is_ipv4_mapped[a: Ipv6Addr] return[bool] {
    return a.segments[0] == 0 && a.segments[1] == 0 && a.segments[2] == 0 && a.segments[3] == 0 &&
        a.segments[4] == 0 && a.segments[5] == 65535;
}

// Global unicast: unicast and none of the special local/test ranges.
func ipv6_is_unicast_global[a: Ipv6Addr] return[bool] {
    return ipv6_is_unicast[a] && !ipv6_is_loopback[a] && !ipv6_is_unicast_link_local[a] &&
        !ipv6_is_unique_local[a] && !ipv6_is_unspecified[a] &&
        !ipv6_is_documentation[a] && !ipv6_is_benchmarking[a];
}

// The 128-bit big-endian value, as Rust's Ipv6Addr::to_bits / from_bits.
func ipv6_to_bits[a: Ipv6Addr] return[u128] {
    mut v: u128 = 0;
    over[i = 0 until 8] {
        set v = (v << 16) | (a.segments[i] as u128);
    };
    return v;
}

func ipv6_from_bits[v: u128] return[Ipv6Addr] {
    mut out = ipv6_unspecified[];
    over[i = 0 until 8] {
        set out.segments[i] = ((v >> ((7 - (i as u128)) * 16)) & 65535) as u16;
    };
    return out;
}

// 16 network-order bytes
func ipv6_octets[a: Ipv6Addr] return[array[u8, 16]] {
    mut o: array[u8, 16];
    over[i = 0 until 8] {
        set o[i * 2]     = ((a.segments[i] >> 8) & 255) as u8;
        set o[i * 2 + 1] = (a.segments[i] & 255) as u8;
    };
    return o;
}

func ipv6_from_octets[o: array[u8, 16]] return[Ipv6Addr] {
    mut out = ipv6_unspecified[];
    over[i = 0 until 8] {
        set out.segments[i] = ((o[i * 2] as u16) << 8) | (o[i * 2 + 1] as u16);
    };
    return out;
}

// The IPv4 address in an IPv4-mapped (::ffff:a.b.c.d) or IPv4-compatible
// (::a.b.c.d) address, as Rust's Ipv6Addr::to_ipv4.
func ipv6_to_ipv4[a: Ipv6Addr] return[Ipv4Addr!AddrParseError] {
    over[i = 0 until 5] {
        if[a.segments[i] != 0] {
            return Err[AddrParseError.InvalidIpv6];
        };
    };
    if[a.segments[5] != 0 && a.segments[5] != 65535] {
        return Err[AddrParseError.InvalidIpv6];
    };
    return Ok[ipv4_addr[
        (a.segments[6] >> 8) as i64,
        (a.segments[6] & 255) as i64,
        (a.segments[7] >> 8) as i64,
        (a.segments[7] & 255) as i64,
    ]];
}

func ip_addr_equal[a: IpAddr, b: IpAddr] return[bool] {
    if[a.family != b.family] {
        return false;
    };
    if[a.family == (consts::AF_INET as u16)] {
        return ipv4_equal[a.v4, b.v4];
    };
    return ipv6_equal[a.v6, b.v6];
}

func ip_addr_is_unspecified[a: IpAddr] return[bool] {
    if[ip_addr_is_v4[a]] {
        return ipv4_is_unspecified[a.v4];
    };
    return ipv6_is_unspecified[a.v6];
}

func ip_addr_is_loopback[a: IpAddr] return[bool] {
    if[ip_addr_is_v4[a]] {
        return ipv4_is_loopback[a.v4];
    };
    return ipv6_is_loopback[a.v6];
}

func ip_addr_is_multicast[a: IpAddr] return[bool] {
    if[ip_addr_is_v4[a]] {
        return ipv4_is_multicast[a.v4];
    };
    return ipv6_is_multicast[a.v6];
}

func ip_addr_is_global[a: IpAddr] return[bool] {
    if[ip_addr_is_v4[a]] {
        return ipv4_is_global[a.v4];
    };
    return ipv6_is_global[a.v6];
}

func ip_addr_is_documentation[a: IpAddr] return[bool] {
    if[ip_addr_is_v4[a]] {
        return ipv4_is_documentation[a.v4];
    };
    return ipv6_is_documentation[a.v6];
}

// An IPv4-mapped IPv6 address becomes IPv4; everything else is unchanged
// (Rust's IpAddr::to_canonical).
func ip_addr_to_canonical[a: IpAddr] return[IpAddr] {
    if[ip_addr_is_v6[a]] {
        match ipv6_to_ipv4_mapped[a.v6] {
            Ok[v4] => { return ip_addr_v4[v4]; },
            Err[e] => {},
        };
    };
    return a;
}

// ---- SocketAddr -------------------------------------------------------------------------------

store SocketAddrV4 {
    ip:       Ipv4Addr;
    mut port: u16;
}

store SocketAddrV6 {
    ip:       Ipv6Addr;
    mut port: u16;
    flowinfo: u32;
    scope_id: u32;
}

// One value for both families, as Rust's SocketAddr enum. The unused family's
// fields are the unspecified address.
store SocketAddr {
    mut family: u16;
    mut v4:     SocketAddrV4;
    mut v6:     SocketAddrV6;
}

func socket_addr_v4[ip: Ipv4Addr, port: u16] return[SocketAddr] {
    return SocketAddr[
        family = (consts::AF_INET as u16),
        v4 = SocketAddrV4[ip = ip, port = port],
        v6 = SocketAddrV6[ip = ipv6_unspecified[], port = 0, flowinfo = 0, scope_id = 0],
    ];
}

func socket_addr_v6[ip: Ipv6Addr, port: u16, flowinfo: u32, scope_id: u32] return[SocketAddr] {
    return SocketAddr[
        family = (consts::AF_INET6 as u16),
        v4 = SocketAddrV4[ip = ipv4_unspecified[], port = 0],
        v6 = SocketAddrV6[ip = ip, port = port, flowinfo = flowinfo, scope_id = scope_id],
    ];
}

// 0.0.0.0:0, the value Rust uses before a getsockname/recvfrom fills it
// a socket address for an already-parsed IP and port
func socket_addr_from_ip[ip: IpAddr, port: u16] return[SocketAddr] {
    if[ip.family == (consts::AF_INET as u16)] {
        return socket_addr_v4[ip.v4, port];
    };
    return socket_addr_v6[ip.v6, port, 0, 0];
}

func socket_addr_unspecified[] return[SocketAddr] {
    return SocketAddr[
        family = (consts::AF_INET as u16),
        v4 = SocketAddrV4[ip = ipv4_unspecified[], port = 0],
        v6 = SocketAddrV6[ip = ipv6_unspecified[], port = 0, flowinfo = 0, scope_id = 0],
    ];
}

func socket_addr_ip[a: SocketAddr] return[IpAddr] {
    if[a.family == (consts::AF_INET as u16)] {
        return ip_addr_v4[a.v4.ip];
    };
    return ip_addr_v6[a.v6.ip];
}

func socket_addr_port[a: SocketAddr] return[u16] {
    if[a.family == (consts::AF_INET as u16)] {
        return a.v4.port;
    };
    return a.v6.port;
}

func socket_addr_set_port[a: SocketAddr, port: u16] return[SocketAddr] {
    mut out = a;
    if[out.family == (consts::AF_INET as u16)] {
        set out.v4.port = port;
    } else {
        set out.v6.port = port;
    };
    return out;
}

func socket_addr_is_v4[a: SocketAddr] return[bool] {
    return a.family == (consts::AF_INET as u16);
}

func socket_addr_is_v6[a: SocketAddr] return[bool] {
    return a.family == (consts::AF_INET6 as u16);
}

// Replace the IP, switching family if needed (Rust's SocketAddr::set_ip).
func socket_addr_set_ip[a: SocketAddr, ip: IpAddr] return[SocketAddr] {
    return socket_addr_from_ip[ip, socket_addr_port[a]];
}

// IPv6 flow label and scope id; ignored for IPv4 addresses.
func socket_addr_flowinfo[a: SocketAddr] return[u32] {
    return a.v6.flowinfo;
}

func socket_addr_scope_id[a: SocketAddr] return[u32] {
    return a.v6.scope_id;
}

func socket_addr_set_flowinfo[a: SocketAddr, v: u32] return[SocketAddr] {
    if[socket_addr_is_v4[a]] {
        return a;
    };
    return socket_addr_v6[a.v6.ip, a.v6.port, v, a.v6.scope_id];
}

func socket_addr_set_scope_id[a: SocketAddr, v: u32] return[SocketAddr] {
    if[socket_addr_is_v4[a]] {
        return a;
    };
    return socket_addr_v6[a.v6.ip, a.v6.port, a.v6.flowinfo, v];
}

// Same family, address, port (and for IPv6, flowinfo and scope id).
func socket_addr_equal[a: SocketAddr, b: SocketAddr] return[bool] {
    if[a.family != b.family] {
        return false;
    };
    if[a.family == (consts::AF_INET as u16)] {
        return a.v4.port == b.v4.port && ipv4_equal[a.v4.ip, b.v4.ip];
    };
    return a.v6.port == b.v6.port && a.v6.flowinfo == b.v6.flowinfo &&
        a.v6.scope_id == b.v6.scope_id && ipv6_equal[a.v6.ip, b.v6.ip];
}

// 0..65535, decimal, as Rust's read_decimal (leading zeros accepted)
private func parse_port[s: str] return[i64] {
    if[s.len == 0 || s.len > 5] {
        return 0 - 1;
    };
    mut v: i64 = 0;
    over[i = 0 until s.len] {
        if[!strings::is_digit[s[i]]] {
            return 0 - 1;
        };
        set v = v * 10 + ((s[i] - 48) as i64);
        if[v > 65535] {
            return 0 - 1;
        };
    };
    return v;
}

// 0..4294967295, decimal (scope ids are u32, unlike ports)
private func parse_u32[s: str] return[i64] {
    if[s.len == 0 || s.len > 10] {
        return 0 - 1;
    };
    mut v: i64 = 0;
    over[i = 0 until s.len] {
        if[!strings::is_digit[s[i]]] {
            return 0 - 1;
        };
        set v = v * 10 + ((s[i] - 48) as i64);
        if[v > 4294967295] {
            return 0 - 1;
        };
    };
    return v;
}

// "a.b.c.d:port", or "[ipv6]:port" / "[ipv6%scope]:port"
func socket_addr_parse[s: str] return[SocketAddr!AddrParseError] {
    if[s.len == 0] {
        return Err[AddrParseError.InvalidSocketAddr];
    };
    if[s[0] == 91] {
        // bracketed IPv6, optional %scope id
        expr close = strings::find_byte[s, 93];
        if[close < 2 || (close as u64) + 2 >= s.len || s[(close as u64) + 1] != 58] {
            return Err[AddrParseError.InvalidSocketAddr];
        };
        mut inner      = s[1 until (close as u64)];
        mut scope: i64 = 0;
        expr pct       = strings::find_byte[inner, 37];
        if[pct >= 0] {
            set scope = parse_u32[inner[(pct as u64) + 1 until inner.len]];
            if[scope < 0] {
                return Err[AddrParseError.InvalidSocketAddr];
            };
            set inner = inner[0 until (pct as u64)];
        };
        match ipv6_parse[inner] {
            Ok[ip] => {
                expr port = parse_port[s[(close as u64) + 2 until s.len]];
                if[port < 0] {
                    return Err[AddrParseError.InvalidPort];
                };
                return Ok[socket_addr_v6[ip, port as u16, 0, scope as u32]];
            },
            Err[e] => { return Err[AddrParseError.InvalidIpv6]; },
        };
    };
    expr colon = strings::rfind_byte[s, 58];
    if[colon <= 0] {
        return Err[AddrParseError.InvalidSocketAddr];
    };
    match ipv4_parse[s[0 until (colon as u64)]] {
        Ok[ip] => {
            expr port = parse_port[s[(colon as u64) + 1 until s.len]];
            if[port < 0] {
                return Err[AddrParseError.InvalidPort];
            };
            return Ok[socket_addr_v4[ip, port as u16]];
        },
        Err[e] => { return Err[AddrParseError.InvalidIpv4]; },
    };
}

// "a.b.c.d:port" / "[ipv6]:port" into buf; the length. Length as Rust's
// Display: a non-zero scope id appears as "[ip%scope]:port".
func socket_addr_write[a: SocketAddr, buf: mut slice[u8]] return[i64] {
    if[a.family == (consts::AF_INET as u16)] {
        mut o      = ipv4_write[a.v4.ip, buf];
        set buf[o] = 58;
        set o += 1;
        return write_dec[a.v4.port as i64, buf, o];
    };
    mut o: i64 = 0;
    set buf[o] = 91;
    set o += 1;
    expr ipn = ipv6_write[a.v6.ip, buf[o until buf.len]];
    set o += ipn;
    if[a.v6.scope_id != 0] {
        set buf[o] = 37;
        set o += 1;
        set o = write_dec[a.v6.scope_id as i64, buf, o];
    };
    set buf[o] = 93;
    set o += 1;
    set buf[o] = 58;
    set o += 1;
    return write_dec[a.v6.port as i64, buf, o];
}

func socket_addr_str[a: SocketAddr] return[own str!heap::AllocError] {
    mut buf: array[u8, 128];
    expr n = socket_addr_write[a, buf[..]];
    return text::concat[buf[0 until (n as u64)] as str, ""];
}

// ---- the legacy sockaddr_in helpers (kept for net::ipv4 users) ---------------------------------

// struct sockaddr_in
store inet {
    family:  u16;
    port_be: u16;
    ip_be:   u32;
    pad:     u64;
}

// a 16-bit value in network byte order
func be16[v: i64] return[u16] {
    return (((v & 255) << 8) | ((v >> 8) & 255)) as u16;
}

// a.b.c.d:port as a sockaddr_in
func ipv4[a: i64, b: i64, c: i64, d: i64, port: i64] return[inet] {
    // the address bytes in memory order a, b, c, d
    expr ip = (a & 255) | ((b & 255) << 8) | ((c & 255) << 16) | ((d & 255) << 24);
    return inet[family = 2, port_be = be16[port], ip_be = ip as u32, pad = 0];
}

// ---- Rust-name aliases and byte-slice parsers --------------------------------------------------

func ipv4_to_bits[a: Ipv4Addr] return[u32] {
    return ipv4_to_u32[a];
}

func ipv4_from_bits[v: u32] return[Ipv4Addr] {
    return ipv4_from_u32[v];
}

func ipv4_from_octets[o: array[u8, 4]] return[Ipv4Addr] {
    return Ipv4Addr[octets = o];
}

func ipv6_from_segments[g: array[u16, 8]] return[Ipv6Addr] {
    return Ipv6Addr[segments = g];
}

// IPv4-mapped becomes IPv4 (as IpAddr); everything else stays IPv6.
func ipv6_to_canonical[a: Ipv6Addr] return[IpAddr] {
    return ip_addr_to_canonical[ip_addr_v6[a]];
}

func ip_addr_is_benchmarking[a: IpAddr] return[bool] {
    if[ip_addr_is_v4[a]] {
        return ipv4_is_benchmarking[a.v4];
    };
    return ipv6_is_benchmarking[a.v6];
}

// The unspecified address of the same family as a (Rust's unspecified_from).
func ip_addr_unspecified_from[a: IpAddr] return[IpAddr] {
    if[ip_addr_is_v4[a]] {
        return ip_addr_v4[ipv4_unspecified[]];
    };
    return ip_addr_v6[ipv6_unspecified[]];
}

func socket_addr_unspecified_from[a: SocketAddr] return[SocketAddr] {
    return socket_addr_from_ip[ip_addr_unspecified_from[socket_addr_ip[a]], 0];
}

// Parse from raw bytes (Rust's parse_ascii); non-ASCII input simply fails.
func ipv4_parse_ascii[b: slice[u8]] return[Ipv4Addr!AddrParseError] {
    return ipv4_parse[b as str];
}

func ipv6_parse_ascii[b: slice[u8]] return[Ipv6Addr!AddrParseError] {
    return ipv6_parse[b as str];
}

func ip_addr_parse_ascii[b: slice[u8]] return[IpAddr!AddrParseError] {
    return ip_addr_parse[b as str];
}

func socket_addr_parse_ascii[b: slice[u8]] return[SocketAddr!AddrParseError] {
    return socket_addr_parse[b as str];
}

// Rust's Ipv6MulticastScope, as the values ipv6_multicast_scope returns
const MCAST_INTERFACE_LOCAL: i64    = 1;
const MCAST_LINK_LOCAL: i64         = 2;
const MCAST_REALM_LOCAL: i64        = 3;
const MCAST_ADMIN_LOCAL: i64        = 4;
const MCAST_SITE_LOCAL: i64         = 5;
const MCAST_ORGANIZATION_LOCAL: i64 = 8;
const MCAST_GLOBAL: i64             = 14;
