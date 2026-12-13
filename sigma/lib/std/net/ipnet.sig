/*
 * std/net/ipnet — Go net's address helpers (go/src/net/{ipsock,ip,mac,
 * lookup}.go): SplitHostPort/JoinHostPort, IPNet/ParseCIDR, ParseMAC and
 * LookupPort. Everything is a value or a view into the input; nothing
 * allocates.
 *
 *   expr hp = net::split_host_port["[::1]:443"]?;      hp.host "::1", hp.port "443"
 *   expr c = net::parse_cidr["192.168.1.7/24"]?;       c.net = 192.168.1.0/24
 *   net::ip_net_contains[c.net, some_ip]
 *   expr mac = net::parse_mac["00:1a:2b:3c:4d:5e"]?;
 *   expr port = net::lookup_port["tcp", "https"]?;     443
 */

mode[functional];

use[std::core::strings];
use[std::collections::text];
use[std::fs::file];
use[std::net::address];

errset NetError {
    MissingPort;
    TooManyColons;
    MissingBracket;
    UnexpectedBracket;
    InvalidPort;
    UnknownPort;
    InvalidCidr;
    InvalidMac;
    BufferTooSmall;
}

// ---- SplitHostPort / JoinHostPort --------------------------------------------------------------

store HostPort {
    host: str;
    port: str;
}

// Go's net.SplitHostPort: "host:port", "[host]:port" or "[host%zone]:port".
// The host of a bracketed literal is returned without brackets.
func split_host_port[hostport: str] return[HostPort!NetError] {
    expr i = strings::rfind_byte[hostport, 58];
    if[i < 0] {
        return Err[NetError.MissingPort];
    };
    mut host: str = "";
    mut j: u64    = 0;
    mut k: u64    = 0;
    if[hostport[0] == 91] {
        expr end = strings::find_byte[hostport, 93];
        if[end < 0] {
            return Err[NetError.MissingBracket];
        };
        if[end + 1 == (hostport.len as i64)] {
            return Err[NetError.MissingPort];
        };
        if[end + 1 != i] {
            if[hostport[end + 1] == 58] {
                return Err[NetError.TooManyColons];
            };
            return Err[NetError.MissingPort];
        };
        set host = hostport[1 until (end as u64)];
        set j    = 1;
        set k    = (end + 1) as u64;
    } else {
        set host = hostport[0 until (i as u64)];
        if[strings::find_byte[host, 58] >= 0] {
            return Err[NetError.TooManyColons];
        };
    };
    if[strings::find_byte[hostport[j until hostport.len], 91] >= 0] {
        return Err[NetError.UnexpectedBracket];
    };
    if[strings::find_byte[hostport[k until hostport.len], 93] >= 0] {
        return Err[NetError.UnexpectedBracket];
    };
    return Ok[HostPort[host = host, port = hostport[(i as u64) + 1 until hostport.len]]];
}

// Go's net.JoinHostPort: brackets the host when it contains ':'.
func join_host_port[host: str, port: str, buf: mut slice[u8]] return[i64!NetError] {
    expr bracket = strings::find_byte[host, 58] >= 0;
    mut need     = (host.len as i64) + 1 + (port.len as i64);
    if[bracket] {
        set need += 2;
    };
    if[need > (buf.len as i64)] {
        return Err[NetError.BufferTooSmall];
    };
    mut p: i64 = 0;
    if[bracket] {
        set buf[p] = 91;
        set p += 1;
    };
    over[i = 0 until host.len] {
        set buf[p] = host[i];
        set p += 1;
    };
    if[bracket] {
        set buf[p] = 93;
        set p += 1;
    };
    set buf[p] = 58;
    set p += 1;
    over[i = 0 until port.len] {
        set buf[p] = port[i];
        set p += 1;
    };
    return Ok[p];
}

// ---- LookupPort --------------------------------------------------------------------------------

// decimal 0..65535, -1 otherwise
func parse_port_number[s: str] return[i64] {
    if[s.len == 0 || s.len > 5] {
        return 0 - 1;
    };
    mut v: i64 = 0;
    over[i = 0 until s.len] {
        if[!strings::is_digit[s[i]]] {
            return 0 - 1;
        };
        set v = v * 10 + ((s[i] - 48) as i64);
    };
    if[v > 65535] {
        return 0 - 1;
    };
    return v;
}

// Go's builtin services table (lookup.go), used when /etc/services lacks it
private func builtin_port[network: str, service: str] return[i64] {
    if[strings::equal[network, "udp"]] {
        if[strings::equal_fold[service, "domain"]] { return 53; };
        return 0 - 1;
    };
    if[strings::equal_fold[service, "ftp"]] { return 21; };
    if[strings::equal_fold[service, "ftps"]] { return 990; };
    if[strings::equal_fold[service, "gopher"]] { return 70; };
    if[strings::equal_fold[service, "http"]] { return 80; };
    if[strings::equal_fold[service, "https"]] { return 443; };
    if[strings::equal_fold[service, "imap2"]] { return 143; };
    if[strings::equal_fold[service, "imap3"]] { return 220; };
    if[strings::equal_fold[service, "imaps"]] { return 993; };
    if[strings::equal_fold[service, "pop3"]] { return 110; };
    if[strings::equal_fold[service, "pop3s"]] { return 995; };
    if[strings::equal_fold[service, "smtp"]] { return 25; };
    if[strings::equal_fold[service, "submissions"]] { return 465; };
    if[strings::equal_fold[service, "ssh"]] { return 22; };
    if[strings::equal_fold[service, "telnet"]] { return 23; };
    return 0 - 1;
}

private func is_blank[c: u8] return[bool] {
    return c == 32 || c == 9;
}

// Look service up in /etc/services-format text ("name port/proto aliases...",
// '#' comments), as Go's readServices. -1 when absent.
func parse_services_text[body: str, network: str, service: str] return[i64] {
    mut rest = body;
    limit[rest.len > 0] {
        mut line = rest;
        expr nl  = strings::find_byte[rest, 10];
        if[nl >= 0] {
            set line = rest[0 until (nl as u64)];
            set rest = rest[(nl as u64) + 1 until rest.len];
        } else {
            set rest = "";
        };
        expr hash = strings::find_byte[line, 35];
        if[hash >= 0] {
            set line = line[0 until (hash as u64)];
        };
        // fields: name, port/proto, aliases...
        mut fields: array[str, 16];
        mut nf: i64 = 0;
        mut i: u64  = 0;
        limit[i < line.len && nf < 16] {
            limit[i < line.len && is_blank[line[i]]][i += 1] {};
            mut e = i;
            limit[e < line.len && !is_blank[line[e]]][e += 1] {};
            if[e > i] {
                set fields[nf] = line[i until e];
                set nf += 1;
            };
            set i = e;
        };
        if[nf < 2] {
            continue;
        };
        expr slash = strings::find_byte[fields[1], 47];
        if[slash <= 0] {
            continue;
        };
        expr port  = parse_port_number[fields[1][0 until (slash as u64)]];
        expr proto = fields[1][(slash as u64) + 1 until fields[1].len];
        if[port < 0 || !strings::equal[proto, network]] {
            continue;
        };
        if[strings::equal[fields[0], service]] {
            return port;
        };
        over[a = 2 until (nf as u64)] {
            if[strings::equal[fields[a], service]] {
                return port;
            };
        };
    };
    return 0 - 1;
}

// Go's net.LookupPort: network is "tcp", "udp" (or the 4/6 variants); the
// service is a decimal port or a name from /etc/services, then Go's table.
func lookup_port[network: str, service: str] return[i64!NetError] {
    mut proto = network;
    if[strings::equal[network, "tcp4"] || strings::equal[network, "tcp6"] || network.len == 0] {
        set proto = "tcp";
    };
    if[strings::equal[network, "udp4"] || strings::equal[network, "udp6"]] {
        set proto = "udp";
    };
    if[!strings::equal[proto, "tcp"] && !strings::equal[proto, "udp"]] {
        return Err[NetError.UnknownPort];
    };
    if[service.len == 0] {
        return Ok[0];
    };
    mut numeric = true;
    over[i = 0 until service.len] {
        if[!strings::is_digit[service[i]]] {
            set numeric = false;
        };
    };
    if[numeric] {
        expr n = parse_port_number[service];
        if[n < 0] {
            return Err[NetError.InvalidPort];
        };
        return Ok[n];
    };
    mut found: i64 = 0 - 1;
    match file::load["/etc/services"] {
        Ok[body] => {
            set found = parse_services_text[body, proto, service];
            text::free[body];
        },
        Err[e] => {},
    };
    if[found < 0] {
        set found = builtin_port[proto, service];
    };
    if[found < 0] {
        return Err[NetError.UnknownPort];
    };
    return Ok[found];
}

// ---- IPNet / ParseCIDR -------------------------------------------------------------------------

// An IP network in canonical prefix form (Go's IPNet with a CIDR mask, or
// netip.Prefix): ip is the masked network number, bits the prefix length.
store IpNet {
    ip:   address::IpAddr;
    bits: i64;
}

// ParseCIDR's two results: the address as written, and its network.
store Cidr {
    ip:  address::IpAddr;
    net: IpNet;
}

private func addr_bit_len[a: address::IpAddr] return[i64] {
    if[address::ip_addr_is_v4[a]] {
        return 32;
    };
    return 128;
}

// Zero every bit past the first `bits` (Go's IP.Mask with CIDRMask).
func ip_mask_prefix[a: address::IpAddr, bits: i64] return[address::IpAddr] {
    if[address::ip_addr_is_v4[a]] {
        mut o = a.v4.octets;
        over[i = 0 until 4] {
            expr keep = bits - (i as i64) * 8;
            if[keep <= 0] {
                set o[i] = 0;
            } elif[keep < 8] {
                set o[i] = o[i] & ((255 << (8 - keep)) & 255) as u8;
            };
        };
        return address::ip_addr_v4[address::Ipv4Addr[octets = o]];
    };
    mut g = a.v6.segments;
    over[i = 0 until 8] {
        expr keep = bits - (i as i64) * 16;
        if[keep <= 0] {
            set g[i] = 0;
        } elif[keep < 16] {
            set g[i] = g[i] & ((65535 << (16 - keep)) & 65535) as u16;
        };
    };
    return address::ip_addr_v6[address::Ipv6Addr[segments = g]];
}

// The network of a with the given prefix length.
func ip_net_new[a: address::IpAddr, bits: i64] return[IpNet!NetError] {
    if[bits < 0 || bits > addr_bit_len[a]] {
        return Err[NetError.InvalidCidr];
    };
    return Ok[IpNet[ip = ip_mask_prefix[a, bits], bits = bits]];
}

// Go's net.ParseCIDR: "192.0.2.1/24" or "2001:db8::1/32"; zones rejected.
func parse_cidr[s: str] return[Cidr!NetError] {
    expr slash = strings::find_byte[s, 47];
    if[slash < 0] {
        return Err[NetError.InvalidCidr];
    };
    expr ip_text = s[0 until (slash as u64)];
    if[strings::find_byte[ip_text, 37] >= 0] {
        return Err[NetError.InvalidCidr];
    };
    mut ip = address::ip_addr_v4[address::ipv4_unspecified[]];
    match address::ip_addr_parse[ip_text] {
        Ok[a] => { set ip = a; },
        Err[e] => { return Err[NetError.InvalidCidr]; },
    };
    expr mask_text = s[(slash as u64) + 1 until s.len];
    if[mask_text.len == 0 || mask_text.len > 3] {
        return Err[NetError.InvalidCidr];
    };
    mut n: i64 = 0;
    over[i = 0 until mask_text.len] {
        if[!strings::is_digit[mask_text[i]]] {
            return Err[NetError.InvalidCidr];
        };
        set n = n * 10 + ((mask_text[i] - 48) as i64);
    };
    expr net = ip_net_new[ip, n]?;
    return Ok[Cidr[ip = ip, net = net]];
}

// Go's IPNet.Contains; an IPv4-mapped IPv6 address matches an IPv4 network.
func ip_net_contains[n: IpNet, a: address::IpAddr] return[bool] {
    expr c = address::ip_addr_to_canonical[a];
    if[address::ip_addr_is_v4[c] != address::ip_addr_is_v4[n.ip]] {
        return false;
    };
    return address::ip_addr_equal[ip_mask_prefix[c, n.bits], n.ip];
}

// netip.Prefix.Overlaps
func ip_net_overlaps[a: IpNet, b: IpNet] return[bool] {
    if[address::ip_addr_is_v4[a.ip] != address::ip_addr_is_v4[b.ip]] {
        return false;
    };
    mut m = a.bits;
    if[b.bits < m] {
        set m = b.bits;
    };
    return address::ip_addr_equal[ip_mask_prefix[a.ip, m], ip_mask_prefix[b.ip, m]];
}

// "network/bits" (Go's IPNet.String for CIDR masks)
func ip_net_write[n: IpNet, buf: mut slice[u8]] return[i64] {
    expr k = address::ip_addr_write[n.ip, buf];
    if[k < 0 || k + 4 > (buf.len as i64)] {
        return 0 - 1;
    };
    set buf[k] = 47;
    expr m     = strings::write_i64[buf[((k + 1) as u64) until buf.len], n.bits];
    return k + 1 + m;
}

// Go's IP.DefaultMask: the classful prefix length of an IPv4 address, or
// -1 for IPv6.
func default_prefix_len[a: address::IpAddr] return[i64] {
    if[!address::ip_addr_is_v4[a]] {
        return 0 - 1;
    };
    expr o0 = a.v4.octets[0] as i64;
    if[o0 < 128] {
        return 8;
    };
    if[o0 < 192] {
        return 16;
    };
    return 24;
}

// ---- HardwareAddr / ParseMAC -------------------------------------------------------------------

// A MAC-48, EUI-64 or 20-octet IPoIB link-layer address (Go's HardwareAddr).
store HardwareAddr {
    mut octets: array[u8, 20];
    mut len:    i64;
}

private func hexval[c: u8] return[i64] {
    if[c >= 48 && c <= 57] { return (c - 48) as i64; };
    if[c >= 97 && c <= 102] { return (c - 87) as i64; };
    if[c >= 65 && c <= 70] { return (c - 55) as i64; };
    return 0 - 1;
}

// two hex digits at s[x], -1 when not hex
private func hex2[s: str, x: i64] return[i64] {
    if[x + 2 > (s.len as i64)] {
        return 0 - 1;
    };
    expr a = hexval[s[x]];
    expr b = hexval[s[x + 1]];
    if[a < 0 || b < 0] {
        return 0 - 1;
    };
    return a * 16 + b;
}

// Go's net.ParseMAC: 00:00:5e:00:53:01, 00-00-5e-00-53-01, 0000.5e00.5301
// and the 8- and 20-octet forms of each.
func parse_mac[s: str] return[HardwareAddr!NetError] {
    mut hw = HardwareAddr[len = 0];
    expr L = s.len as i64;
    if[L < 12] {
        return Err[NetError.InvalidMac];
    };
    if[s[2] == 58 || s[2] == 45] {
        if[(L + 1) % 3 != 0] { return Err[NetError.InvalidMac]; };
        expr n = (L + 1) / 3;
        if[n != 6 && n != 8 && n != 20] { return Err[NetError.InvalidMac]; };
        mut x: i64 = 0;
        over[i = 0 until (n as u64)] {
            expr v = hex2[s, x];
            if[v < 0] { return Err[NetError.InvalidMac]; };
            if[x + 2 < L && s[x + 2] != s[2]] { return Err[NetError.InvalidMac]; };
            set hw.octets[i] = v as u8;
            set x += 3;
        };
        set hw.len = n;
        return Ok[hw];
    };
    if[s[4] == 46] {
        if[(L + 1) % 5 != 0] { return Err[NetError.InvalidMac]; };
        expr n = 2 * (L + 1) / 5;
        if[n != 6 && n != 8 && n != 20] { return Err[NetError.InvalidMac]; };
        mut x: i64 = 0;
        mut i: i64 = 0;
        limit[i < n][i += 2] {
            expr hi = hex2[s, x];
            expr lo = hex2[s, x + 2];
            if[hi < 0 || lo < 0] { return Err[NetError.InvalidMac]; };
            if[x + 4 < L && s[x + 4] != 46] { return Err[NetError.InvalidMac]; };
            set hw.octets[i]     = hi as u8;
            set hw.octets[i + 1] = lo as u8;
            set x += 5;
        };
        set hw.len = n;
        return Ok[hw];
    };
    if[L % 2 != 0] { return Err[NetError.InvalidMac]; };
    expr n = L / 2;
    if[n != 6 && n != 8 && n != 20] { return Err[NetError.InvalidMac]; };
    over[i = 0 until (n as u64)] {
        expr v = hex2[s, (i as i64) * 2];
        if[v < 0] { return Err[NetError.InvalidMac]; };
        set hw.octets[i] = v as u8;
    };
    set hw.len = n;
    return Ok[hw];
}

// lower-case colon form (Go's HardwareAddr.String)
func mac_write[hw: HardwareAddr, buf: mut slice[u8]] return[i64] {
    expr hexd = "0123456789abcdef";
    if[hw.len == 0] {
        return 0;
    };
    if[hw.len * 3 - 1 > (buf.len as i64)] {
        return 0 - 1;
    };
    mut p: i64 = 0;
    over[i = 0 until (hw.len as u64)] {
        if[i > 0] {
            set buf[p] = 58;
            set p += 1;
        };
        set buf[p]     = hexd[(hw.octets[i] >> 4) as u64];
        set buf[p + 1] = hexd[(hw.octets[i] & 15) as u64];
        set p += 2;
    };
    return p;
}
