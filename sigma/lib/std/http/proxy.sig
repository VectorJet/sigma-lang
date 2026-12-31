/*
 * std/http/proxy — the proxy the environment asks for, as Go and curl read
 * it: HTTPS_PROXY or HTTP_PROXY (or their lower-case names) by the URL's
 * scheme, unless NO_PROXY covers the host. A loopback host is never proxied.
 * Only http:// proxies are spoken to.
 *
 * NO_PROXY is a comma-separated list: "*", a host or domain (which covers
 * its subdomains), each with an optional :port. Address ranges are not read.
 */

mode[functional];

use[std::core::strings];
use[std::crypto::base64];
use[std::process::env];

// host "" means connect directly
store Proxy {
    mut host:  str;
    mut port:  str;
    mut login: str;  // "user:password", or ""
    mut bad:   bool; // the variable is set to something not understood
}

// the proxy variable for the scheme, and NO_PROXY, upper case before lower
private func setting[secure: bool] return[str] {
    if[secure] {
        expr v = env::get["HTTPS_PROXY"];
        if[v.len > 0] {
            return v;
        };
        return env::get["https_proxy"];
    };
    expr v = env::get["HTTP_PROXY"];
    if[v.len > 0] {
        return v;
    };
    return env::get["http_proxy"];
}

private func direct[] return[str] {
    expr v = env::get["NO_PROXY"];
    if[v.len > 0] {
        return v;
    };
    return env::get["no_proxy"];
}

private func is_loopback[host: str] return[bool] {
    return strings::equal_fold[host, "localhost"] || strings::equal[host, "::1"]
        || strings::starts_with[host, "127."];
}

// does the NO_PROXY entry cover host:port?
private func covers[entry: str, host: str, port: str] return[bool] {
    mut name   = entry;
    mut at     = 0 - 1;
    mut colons = 0;
    over[i = 0 until name.len] {
        if[name[i] == 58] {
            set at = i as i64;
            set colons += 1;
        };
    };
    if[colons == 1] {
        if[!strings::equal[name[at + 1 until name.len as i64], port]] {
            return false;
        };
        set name = name[0 until at];
    };
    if[name.len > 1 && name[0] == 42 && name[1] == 46] {
        set name = name[1 until name.len as i64];
    };
    if[name.len > 0 && name[0] == 46] {
        set name = name[1 until name.len as i64];
    };
    if[name.len == 0 || name.len > host.len] {
        return false;
    };
    expr from = (host.len - name.len) as i64;
    if[!strings::equal_fold[host[from until host.len as i64], name]] {
        return false;
    };
    return from == 0 || host[from - 1] == 46;
}

// does the list cover host:port?
func excluded[list: str, host: str, port: str] return[bool] {
    mut from = 0;
    over[i = 0 until list.len + 1] {
        if[i == list.len || list[i] == 44] {
            mut a = from;
            mut b = i as i64;
            limit[a < b && list[a] == 32][a += 1] {};
            limit[b > a && list[b - 1] == 32][b -= 1] {};
            if[b - a == 1 && list[a] == 42] {
                return true;
            };
            if[b > a && covers[list[a until b], host, port]] {
                return true;
            };
            set from = i as i64 + 1;
        };
    };
    return false;
}

// "[http://][user:password@]host[:port][/]"
func parse[value: str] return[Proxy] {
    mut p    = Proxy[host = "", port = "80", login = "", bad = false];
    mut from = 0;
    mut to   = value.len as i64;
    over[i = 0 until value.len] {
        if[value[i] == 58 && i + 2 < value.len && value[i + 1] == 47 && value[i + 2] == 47] {
            if[!strings::equal_fold[value[0 until i as i64], "http"]] {
                set p.bad = true;
                return p;
            };
            set from = i as i64 + 3;
            break;
        };
    };
    mut i = from;
    limit[i < to && value[i] != 47][i += 1] {};
    set to = i;
    set i  = to - 1;
    limit[i >= from][i -= 1] {
        if[value[i] == 64] {
            set p.login = value[from until i];
            set from    = i + 1;
            break;
        };
    };
    if[from < to && value[from] == 91] {
        // [v6]:port
        set i = from + 1;
        limit[i < to && value[i] != 93][i += 1] {};
        set p.host = value[from + 1 until i];
        if[i + 1 < to && value[i + 1] == 58] {
            set p.port = value[i + 2 until to];
        };
    } else {
        set i = from;
        limit[i < to && value[i] != 58][i += 1] {};
        set p.host = value[from until i];
        if[i + 1 < to] {
            set p.port = value[i + 1 until to];
        };
    };
    if[p.host.len == 0] {
        set p.bad = true;
    };
    return p;
}

// the proxy for a request to host:port, over TLS when `secure`
func for_host[secure: bool, host: str, port: str] return[Proxy] {
    expr none  = Proxy[host = "", port = "", login = "", bad = false];
    expr value = setting[secure];
    if[value.len == 0 || is_loopback[host] || excluded[direct[], host, port]] {
        return none;
    };
    return parse[value];
}

private func put[out: mut slice[u8], at: i64, s: str] return[i64] {
    if[at < 0 || at + (s.len as i64) > (out.len as i64)] {
        return 0 - 1;
    };
    over[i = 0 until s.len] {
        set out[at + i as i64] = s[i];
    };
    return at + s.len as i64;
}

// "Basic <base64 of login>" into out; its length, -1 when it does not fit
func authorization[login: str, out: mut slice[u8]] return[i64] {
    expr n = put[out, 0, "Basic "];
    if[n < 0] {
        return 0 - 1;
    };
    match base64::encode[login as slice[u8], out[n until out.len as i64], base64::Alphabet.Standard] {
        Ok[k] => { return n + k; },
        Err[e] => { return 0 - 1; },
    };
}

// the CONNECT request that opens a tunnel to hostport; its length, or -1
func connect_request[p: Proxy, hostport: str, out: mut slice[u8]] return[i64] {
    mut n = put[out, 0, "CONNECT "];
    set n = put[out, n, hostport];
    set n = put[out, n, " HTTP/1.1\r\nHost: "];
    set n = put[out, n, hostport];
    set n = put[out, n, "\r\n"];
    if[p.login.len > 0] {
        mut auth: array[u8, 512];
        expr k = authorization[p.login, auth[..]];
        if[k < 0] {
            return 0 - 1;
        };
        set n = put[out, n, "Proxy-Authorization: "];
        set n = put[out, n, auth[0 until k] as str];
        set n = put[out, n, "\r\n"];
    };
    return put[out, n, "\r\n"];
}
