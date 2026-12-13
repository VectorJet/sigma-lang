/*
 * std/net/url — URL parsing and percent-encoding, after Go's net/url
 * (go/src/net/url/url.go). Allocation-free: a parsed Url holds views
 * into the input string, and every escape/unescape/encode writes into a
 * caller buffer and returns the length.
 *
 *   use[std::net::url];
 *   expr u = url::parse["http://user@example.com:8080/a%20b?x=1#top"]?;
 *   u.scheme                 "http"
 *   u.host                   "example.com:8080"
 *   u.hostname[]             "example.com"
 *   u.port[]                 "8080"
 *   u.path                   "/a%20b"          (escaped, as Go's EscapedPath)
 *   url::path_unescape[u.path, buf[..]]?      "/a b"
 *
 * Differences from Go: Path is kept escaped (Go stores Path decoded and
 * RawPath escaped); decode with path_unescape when needed. User info is kept
 * as the input "user:password" text.
 */

mode[functional];

use[std::core::strings];

errset UrlError {
    MissingScheme;
    InvalidControl;
    InvalidEscape;
    InvalidHost;
    InvalidPort;
    InvalidUserinfo;
    ColonInFirstSegment;
    InvalidRequestUri;
    InvalidQuery;
    BufferTooSmall;
    TooManyValues;
}

// Go's encoding modes
const ENCODE_PATH: i64            = 1;
const ENCODE_PATH_SEGMENT: i64    = 2;
const ENCODE_HOST: i64            = 3;
const ENCODE_ZONE: i64            = 4;
const ENCODE_USER_PASSWORD: i64   = 5;
const ENCODE_QUERY_COMPONENT: i64 = 6;
const ENCODE_FRAGMENT: i64        = 7;

// ---- escaping ----------------------------------------------------------------------------------

func is_hex[c: u8] return[bool] {
    return (c >= 48 && c <= 57) || (c >= 97 && c <= 102) || (c >= 65 && c <= 70);
}

func unhex[c: u8] return[i64] {
    expr v = c as i64;
    return 9 * (v >> 6) + (v & 15);
}

// gen_encoding_table.go's shouldEscape, RFC 3986 per mode.
func should_escape[c: u8, how: i64] return[bool] {
    if[strings::is_alnum[c]] {
        return false;
    };
    if[(how == ENCODE_HOST || how == ENCODE_ZONE) && (c == 33 || c == 36 || c == 38 || c == 39 || c == 40 ||
        c == 41 || c == 42 || c == 43 || c == 44 || c == 59 || c == 61 || c == 58 || c == 91 || c == 93 ||
        c == 60 || c == 62 || c == 34)] {
        return false;
    };
    if[c == 45 || c == 95 || c == 46 || c == 126] { // - _ . ~
        return false;
    };
    // $ & + , / : ; = ? @
    if[c == 36 || c == 38 || c == 43 || c == 44 || c == 47 || c == 58 || c == 59 ||
        c == 61 || c == 63 || c == 64] {
        if[how == ENCODE_PATH] {
            return c == 63;
        };
        if[how == ENCODE_PATH_SEGMENT] {
            return c == 47 || c == 59 || c == 44 || c == 63;
        };
        if[how == ENCODE_USER_PASSWORD] {
            return c == 64 || c == 47 || c == 63 || c == 58;
        };
        if[how == ENCODE_QUERY_COMPONENT] {
            return true;
        };
        if[how == ENCODE_FRAGMENT] {
            return false;
        };
    };
    if[how == ENCODE_FRAGMENT && (c == 33 || c == 40 || c == 41 || c == 42)] {
        return false;
    };
    return true;
}

// Percent-encode s for mode into buf (Go's escape). Space becomes '+' in
// query components and %20 elsewhere.
func escape[s: str, how: i64, buf: mut slice[u8]] return[i64!UrlError] {
    expr hexd  = "0123456789ABCDEF";
    mut p: i64 = 0;
    expr cap   = buf.len as i64;
    over[i = 0 until s.len] {
        expr c = s[i];
        if[c == 32 && how == ENCODE_QUERY_COMPONENT] {
            if[p >= cap] { return Err[UrlError.BufferTooSmall]; };
            set buf[p] = 43;
            set p += 1;
        } elif[should_escape[c, how]] {
            if[p + 3 > cap] { return Err[UrlError.BufferTooSmall]; };
            set buf[p]     = 37;
            set buf[p + 1] = hexd[(c >> 4) as u64];
            set buf[p + 2] = hexd[(c & 15) as u64];
            set p += 3;
        } else {
            if[p >= cap] { return Err[UrlError.BufferTooSmall]; };
            set buf[p] = c;
            set p += 1;
        };
    };
    return Ok[p];
}

// Decode %XX (and '+' as space in query components) into buf (Go's unescape).
func unescape[s: str, how: i64, buf: mut slice[u8]] return[i64!UrlError] {
    mut p: i64 = 0;
    mut i: i64 = 0;
    expr n     = s.len as i64;
    expr cap   = buf.len as i64;
    limit[i < n] {
        expr c = s[i];
        if[p >= cap] { return Err[UrlError.BufferTooSmall]; };
        if[c == 37] {
            if[i + 2 >= n || !is_hex[s[i + 1]] || !is_hex[s[i + 2]]] {
                return Err[UrlError.InvalidEscape];
            };
            expr v = (unhex[s[i + 1]] << 4) | unhex[s[i + 2]];
            // In hosts only %25 may encode an ASCII control/space range byte
            if[how == ENCODE_HOST && unhex[s[i + 1]] < 8 && v != 37] {
                return Err[UrlError.InvalidEscape];
            };
            if[how == ENCODE_ZONE && v != 37 && v != 32 && should_escape[v as u8, ENCODE_HOST]] {
                return Err[UrlError.InvalidEscape];
            };
            set buf[p] = v as u8;
            set i += 3;
        } elif[c == 43 && how == ENCODE_QUERY_COMPONENT] {
            set buf[p] = 32;
            set i += 1;
        } else {
            if[(how == ENCODE_HOST || how == ENCODE_ZONE) && c < 128 && should_escape[c, how]] {
                return Err[UrlError.InvalidHost];
            };
            set buf[p] = c;
            set i += 1;
        };
        set p += 1;
    };
    return Ok[p];
}

func query_escape[s: str, buf: mut slice[u8]] return[i64!UrlError] {
    return escape[s, ENCODE_QUERY_COMPONENT, buf];
}

func query_unescape[s: str, buf: mut slice[u8]] return[i64!UrlError] {
    return unescape[s, ENCODE_QUERY_COMPONENT, buf];
}

func path_escape[s: str, buf: mut slice[u8]] return[i64!UrlError] {
    return escape[s, ENCODE_PATH_SEGMENT, buf];
}

func path_unescape[s: str, buf: mut slice[u8]] return[i64!UrlError] {
    return unescape[s, ENCODE_PATH_SEGMENT, buf];
}

// ---- Url ---------------------------------------------------------------------------------------

store Url {
    mut scheme:      str; // lower-case in Go; kept as written here (compare with equal_fold)
    mut opaque:      str; // "mailto:x" -> opaque "x"
    mut user:        str; // input userinfo before '@' (escaped)
    mut has_user:    bool;
    mut host:        str; // host or host:port, brackets kept for IPv6
    mut path:        str; // escaped path
    mut raw_query:   str; // without '?'
    mut force_query: bool;
    mut fragment:    str; // escaped, without '#'
    mut omit_host:   bool;

    // Host without port; IPv6 brackets removed (Go's Hostname)
    op hostname[self: Url] return[str] {
        expr hp = split_url_host_port[self.host];
        return hp.host;
    }

    // Port text, or "" (Go's Port)
    op port[self: Url] return[str] {
        expr hp = split_url_host_port[self.host];
        return hp.port;
    }

    // path?query, or "/" when the path is empty (Go's RequestURI)
    op request_uri_write[self: Url, buf: mut slice[u8]] return[i64!UrlError] {
        mut p: i64 = 0;
        if[self.opaque.len > 0] {
            if[strings::starts_with[self.opaque, "//"]] {
                set p = put[buf, p, self.scheme];
                set p = put[buf, p, ":"];
            };
            set p = put[buf, p, self.opaque];
        } elif[self.path.len == 0] {
            set p = put[buf, p, "/"];
        } else {
            set p = put[buf, p, self.path];
        };
        if[self.force_query || self.raw_query.len > 0] {
            set p = put[buf, p, "?"];
            set p = put[buf, p, self.raw_query];
        };
        if[p < 0] { return Err[UrlError.BufferTooSmall]; };
        return Ok[p];
    }

    // Reassemble the URL (Go's URL.String)
    op write[self: Url, buf: mut slice[u8]] return[i64!UrlError] {
        mut p: i64 = 0;
        if[self.scheme.len > 0] {
            set p = put[buf, p, self.scheme];
            set p = put[buf, p, ":"];
        };
        if[self.opaque.len > 0] {
            set p = put[buf, p, self.opaque];
        } else {
            if[self.scheme.len > 0 || self.host.len > 0 || self.has_user] {
                if[self.omit_host && self.host.len == 0 && !self.has_user] {
                } elif[self.host.len > 0 || self.path.len > 0 || self.has_user] {
                    set p = put[buf, p, "//"];
                };
                if[self.has_user] {
                    set p = put[buf, p, self.user];
                    set p = put[buf, p, "@"];
                };
                set p = put[buf, p, self.host];
            };
            if[self.path.len > 0 && self.path[0] != 47 && self.host.len > 0] {
                set p = put[buf, p, "/"];
            };
            set p = put[buf, p, self.path];
        };
        if[self.force_query || self.raw_query.len > 0] {
            set p = put[buf, p, "?"];
            set p = put[buf, p, self.raw_query];
        };
        if[self.fragment.len > 0] {
            set p = put[buf, p, "#"];
            set p = put[buf, p, self.fragment];
        };
        if[p < 0] { return Err[UrlError.BufferTooSmall]; };
        return Ok[p];
    }

    op is_abs[self: Url] return[bool] {
        return self.scheme.len > 0;
    }
}

private func put[buf: mut slice[u8], at: i64, s: str] return[i64] {
    if[at < 0 || at + (s.len as i64) > (buf.len as i64)] {
        return 0 - 1;
    };
    over[i = 0 until s.len] {
        set buf[at + (i as i64)] = s[i];
    };
    return at + (s.len as i64);
}

store HostPort {
    host: str;
    port: str;
}

// Go's url splitHostPort: tolerant, used by Hostname/Port
private func split_url_host_port[hp: str] return[HostPort] {
    mut host      = hp;
    mut port: str = "";
    expr colon    = strings::rfind_byte[host, 58];
    if[colon >= 0 && valid_optional_port[host[(colon as u64) until host.len]]] {
        set port = host[(colon as u64) + 1 until host.len];
        set host = host[0 until (colon as u64)];
    };
    if[host.len >= 2 && host[0] == 91 && host[host.len - 1] == 93] {
        set host = host[1 until host.len - 1];
    };
    return HostPort[host = host, port = port];
}

// ":" followed by digits, or empty
private func valid_optional_port[port: str] return[bool] {
    if[port.len == 0] {
        return true;
    };
    if[port[0] != 58] {
        return false;
    };
    over[i = 1 until port.len] {
        if[!strings::is_digit[port[i]]] {
            return false;
        };
    };
    return true;
}

private func has_ctl[s: str] return[bool] {
    over[i = 0 until s.len] {
        if[s[i] < 32 || s[i] == 127] {
            return true;
        };
    };
    return false;
}

// Go's getScheme: returns the scheme length (0 when none), -1 for ":..."
private func scheme_len[s: str] return[i64] {
    over[i = 0 until s.len] {
        expr c = s[i];
        if[strings::is_alpha[c]] {
        } elif[strings::is_digit[c] || c == 43 || c == 45 || c == 46] {
            if[i == 0] { return 0; };
        } elif[c == 58] {
            if[i == 0] { return 0 - 1; };
            return i as i64;
        } else {
            return 0;
        };
    };
    return 0;
}

private func valid_userinfo[s: str] return[bool] {
    over[i = 0 until s.len] {
        expr c = s[i];
        if[strings::is_alnum[c]] {
        } elif[c == 45 || c == 46 || c == 95 || c == 58 || c == 126 || c == 33 || c == 36 ||
            c == 38 || c == 39 || c == 40 || c == 41 || c == 42 || c == 43 || c == 44 ||
            c == 59 || c == 61 || c == 37 || c == 64] {
        } else {
            return false;
        };
    };
    return true;
}

// Go's parseHost, without unescaping (the host stays a view): brackets for
// IPv6 literals with an optional %zone, and a valid optional port.
private func check_host[host: str] return[bool] {
    if[host.len > 0 && host[0] == 91] {
        expr close = strings::rfind_byte[host, 93];
        if[close < 0] {
            return false;
        };
        expr colon_port = host[((close + 1) as u64) until host.len];
        if[!valid_optional_port[colon_port]] {
            return false;
        };
        return true;
    };
    if[strings::rfind_byte[host, 91] > 0] {
        return false;
    };
    expr colon = strings::rfind_byte[host, 58];
    if[colon >= 0 && !valid_optional_port[host[(colon as u64) until host.len]]] {
        return false;
    };
    over[i = 0 until host.len] {
        expr c = host[i];
        if[c != 37 && c < 128 && should_escape[c, ENCODE_HOST]] {
            return false;
        };
    };
    return true;
}

func url_empty[] return[Url] {
    return Url[
        scheme = "",
        opaque = "",
        user = "",
        has_user = false,
        host = "",
        path = "",
        raw_query = "",
        force_query = false,
        fragment = "",
        omit_host = false,
    ];
}

private func parse_inner[input: str, via_request: bool] return[Url!UrlError] {
    if[has_ctl[input]] {
        return Err[UrlError.InvalidControl];
    };
    if[input.len == 0 && via_request] {
        return Err[UrlError.InvalidRequestUri];
    };
    mut u = url_empty[];
    if[strings::equal[input, "*"]] {
        set u.path = input;
        return Ok[u];
    };
    expr sl = scheme_len[input];
    if[sl < 0] {
        return Err[UrlError.MissingScheme];
    };
    mut rest = input;
    if[sl > 0] {
        set u.scheme = input[0 until (sl as u64)];
        set rest     = input[(sl as u64) + 1 until input.len];
    };
    expr q = strings::find_byte[rest, 63];
    if[q >= 0] {
        if[q == (rest.len as i64) - 1 && strings::count_byte[rest, 63] == 1] {
            set u.force_query = true;
        } else {
            set u.raw_query = rest[(q as u64) + 1 until rest.len];
        };
        set rest = rest[0 until (q as u64)];
    };
    if[rest.len == 0 || rest[0] != 47] {
        if[u.scheme.len > 0] {
            set u.opaque = rest;
            return Ok[u];
        };
        if[via_request] {
            return Err[UrlError.InvalidRequestUri];
        };
        mut seg    = rest;
        expr slash = strings::find_byte[rest, 47];
        if[slash >= 0] {
            set seg = rest[0 until (slash as u64)];
        };
        if[strings::find_byte[seg, 58] >= 0] {
            return Err[UrlError.ColonInFirstSegment];
        };
    };
    if[(u.scheme.len > 0 || !via_request) && strings::starts_with[rest, "//"]] {
        mut authority = rest[2 until rest.len];
        set rest      = "";
        expr slash    = strings::find_byte[authority, 47];
        if[slash >= 0] {
            set rest      = authority[(slash as u64) until authority.len];
            set authority = authority[0 until (slash as u64)];
        };
        expr at  = strings::rfind_byte[authority, 64];
        mut host = authority;
        if[at >= 0] {
            expr ui = authority[0 until (at as u64)];
            if[!valid_userinfo[ui]] {
                return Err[UrlError.InvalidUserinfo];
            };
            set u.user     = ui;
            set u.has_user = true;
            set host       = authority[(at as u64) + 1 until authority.len];
        };
        if[!check_host[host]] {
            return Err[UrlError.InvalidHost];
        };
        set u.host = host;
    } elif[u.scheme.len > 0 && rest.len > 0 && rest[0] == 47] {
        set u.omit_host = true;
    };
    // validate escapes in the path, as Go's setPath does
    over[i = 0 until rest.len] {
        if[rest[i] == 37 && (i + 2 >= rest.len || !is_hex[rest[i + 1]] || !is_hex[rest[i + 2]])] {
            return Err[UrlError.InvalidEscape];
        };
    };
    set u.path = rest;
    return Ok[u];
}

// Go's url.Parse: absolute or relative URL, with optional #fragment.
func parse[input: str] return[Url!UrlError] {
    mut body      = input;
    mut frag: str = "";
    expr hash     = strings::find_byte[input, 35];
    if[hash >= 0] {
        set body = input[0 until (hash as u64)];
        set frag = input[(hash as u64) + 1 until input.len];
    };
    mut u = parse_inner[body, false]?;
    over[i = 0 until frag.len] {
        if[frag[i] == 37 && (i + 2 >= frag.len || !is_hex[frag[i + 1]] || !is_hex[frag[i + 2]])] {
            return Err[UrlError.InvalidEscape];
        };
    };
    set u.fragment = frag;
    return Ok[u];
}

// Go's url.ParseRequestURI: an absolute URI or absolute path, no fragment.
func parse_request_uri[input: str] return[Url!UrlError] {
    return parse_inner[input, true];
}

// ---- reference resolution (RFC 3986 §5.2, Go's ResolveReference) -------------------------------

store DotState {
    mut w:        i64;  // bytes written to buf (dst in Go)
    mut first:    bool;
    mut last_dot: bool; // the most recent element was "." or ".."
    mut overflow: bool;
}

// Feed the '/'-separated elements of s through Go's resolvePath loop.
private func feed_elems[st: noescape ptr[DotState], s: str, buf: mut slice[u8]] {
    mut rest  = s;
    mut found = true;
    limit[found] {
        mut elem   = rest;
        expr slash = strings::find_byte[rest, 47];
        if[slash >= 0] {
            set elem = rest[0 until (slash as u64)];
            set rest = rest[(slash as u64) + 1 until rest.len];
        } else {
            set found = false;
        };
        if[strings::equal[elem, "."]] {
            set st.first    = false;
            set st.last_dot = true;
            continue;
        };
        if[strings::equal[elem, ".."]] {
            // dst[1:]'s last '/' -> truncate after it, else back to "/"
            mut k = st.w - 1;
            limit[k >= 1 && buf[k] != 47][k -= 1] {};
            if[k >= 1] {
                set st.w = k;
            } else {
                set st.w = 1;
            };
            set st.first    = st.w == 1;
            set st.last_dot = true;
            continue;
        };
        set st.last_dot = false;
        expr need       = (elem.len as i64) + 1;
        if[st.w + need > (buf.len as i64)] {
            set st.overflow = true;
            return;
        };
        if[!st.first] {
            set buf[st.w] = 47;
            set st.w += 1;
        };
        over[i = 0 until elem.len] {
            set buf[st.w] = elem[i];
            set st.w += 1;
        };
        set st.first = false;
    };
}

// Go's resolvePath: merge ref onto base's directory and remove "." and ".."
// segments, writing into buf. Returns 0 for an empty result.
func resolve_path[base_path: str, ref: str, buf: mut slice[u8]] return[i64!UrlError] {
    if[ref.len == 0 && base_path.len == 0] {
        return Ok[0];
    };
    if[buf.len < 2] {
        return Err[UrlError.BufferTooSmall];
    };
    set buf[0] = 47;
    mut st     = DotState[w = 1, first = true, last_dot = false, overflow = false];
    if[ref.len == 0] {
        feed_elems[addr[st], base_path, buf];
    } elif[ref[0] != 47] {
        // full = base_path[:i+1] + ref; base_path[:i+1] ends in '/', so its elements
        // are those of base_path[:i] followed by ref's.
        expr slash = strings::rfind_byte[base_path, 47];
        if[slash >= 0] {
            feed_elems[addr[st], base_path[0 until (slash as u64)], buf];
        };
        feed_elems[addr[st], ref, buf];
    } else {
        feed_elems[addr[st], ref, buf];
    };
    if[st.overflow] {
        return Err[UrlError.BufferTooSmall];
    };
    if[st.last_dot] {
        if[st.w >= (buf.len as i64)] { return Err[UrlError.BufferTooSmall]; };
        set buf[st.w] = 47;
        set st.w += 1;
    };
    if[st.w > 1 && buf[1] == 47] {
        over[k = 1 until (st.w as u64)] {
            set buf[(k as i64) - 1] = buf[k as i64];
        };
        set st.w -= 1;
    };
    return Ok[st.w];
}

// Resolve ref against base_url (Go's URL.ResolveReference). A merged path is
// written into buf and the returned Url's path is a view of it.
func resolve_reference[base_url: Url, ref: Url, buf: mut slice[u8]] return[Url!UrlError] {
    mut out = ref;
    if[ref.scheme.len == 0] {
        set out.scheme = base_url.scheme;
    };
    if[ref.scheme.len > 0 || ref.host.len > 0 || ref.has_user] {
        expr n       = resolve_path[ref.path, "", buf]?;
        set out.path = buf[0 until (n as u64)] as str;
        return Ok[out];
    };
    if[ref.opaque.len > 0] {
        set out.user     = "";
        set out.has_user = false;
        set out.host     = "";
        set out.path     = "";
        return Ok[out];
    };
    if[ref.path.len == 0 && !ref.force_query && ref.raw_query.len == 0] {
        set out.raw_query = base_url.raw_query;
        if[ref.fragment.len == 0] {
            set out.fragment = base_url.fragment;
        };
    };
    if[ref.path.len == 0 && base_url.opaque.len > 0] {
        set out.opaque   = base_url.opaque;
        set out.user     = "";
        set out.has_user = false;
        set out.host     = "";
        set out.path     = "";
        return Ok[out];
    };
    set out.host      = base_url.host;
    set out.user      = base_url.user;
    set out.has_user  = base_url.has_user;
    set out.omit_host = base_url.omit_host;
    expr n            = resolve_path[base_url.path, ref.path, buf]?;
    set out.path      = buf[0 until (n as u64)] as str;
    return Ok[out];
}

// ---- Values (query parameters) -----------------------------------------------------------------

const MAX_VALUES: i64 = 64;

store Pair {
    key:   str;
    value: str;
}

// Ordered, bounded multimap of decoded keys and values (Go's url.Values).
// Strings are views: parse_query decodes into caller storage; add stores the
// caller's strings as given.
store Values {
    mut pairs: array[Pair, 64];
    mut len:   i64;

    op count[self: Values] return[i64] {
        return self.len;
    }

    op add[self: Values, key: str, value: str] return[bool] {
        if[self.len >= MAX_VALUES] {
            return false;
        };
        set self.pairs[self.len] = Pair[key = key, value = value];
        set self.len += 1;
        return true;
    }

    // Replace every value for key with one (Go's Set)
    op replace[self: Values, key: str, value: str] return[bool] {
        self.del[key];
        return self.add[key, value];
    }

    op del[self: Values, key: str] {
        mut w: i64 = 0;
        over[i = 0 until self.len] {
            if[!strings::equal[self.pairs[i].key, key]] {
                set self.pairs[w] = self.pairs[i];
                set w += 1;
            };
        };
        set self.len = w;
    }

    // first value for key, "" when absent (Go's Get)
    op get[self: Values, key: str] return[str] {
        over[i = 0 until self.len] {
            if[strings::equal[self.pairs[i].key, key]] {
                return self.pairs[i].value;
            };
        };
        return "";
    }

    op has[self: Values, key: str] return[bool] {
        over[i = 0 until self.len] {
            if[strings::equal[self.pairs[i].key, key]] {
                return true;
            };
        };
        return false;
    }

    op key[self: Values, i: i64] return[str] {
        return self.pairs[i].key;
    }

    op value[self: Values, i: i64] return[str] {
        return self.pairs[i].value;
    }

    // "k=v&k2=v2", sorted by key (stable for equal keys), query-escaped
    // (Go's Values.Encode)
    op encode[self: Values, buf: mut slice[u8]] return[i64!UrlError] {
        mut order: array[i64, 64];
        over[i = 0 until self.len] {
            set order[i] = i as i64;
        };
        // insertion sort: stable, n <= 64
        mut i: i64 = 1;
        limit[i < self.len][i += 1] {
            expr cur = order[i];
            mut j    = i;
            limit[j > 0 && strings::compare[self.pairs[order[j - 1]].key, self.pairs[cur].key] > 0][j -= 1] {
                set order[j] = order[j - 1];
            };
            set order[j] = cur;
        };
        mut p: i64 = 0;
        over[k = 0 until self.len] {
            expr pr = self.pairs[order[k]];
            if[k > 0] {
                if[p >= (buf.len as i64)] { return Err[UrlError.BufferTooSmall]; };
                set buf[p] = 38;
                set p += 1;
            };
            set p += escape[pr.key, ENCODE_QUERY_COMPONENT, buf[(p as u64) until buf.len]]?;
            if[p >= (buf.len as i64)] { return Err[UrlError.BufferTooSmall]; };
            set buf[p] = 61;
            set p += 1;
            set p += escape[pr.value, ENCODE_QUERY_COMPONENT, buf[(p as u64) until buf.len]]?;
        };
        return Ok[p];
    }
}

func values_new[] return[Values] {
    return Values[len = 0];
}

// Go's ParseQuery: '&'-separated k=v pairs, each query-unescaped into
// storage; the Values views point into storage. ';' is rejected as in Go.
// On a malformed pair the first error is returned after parsing the rest.
func parse_query[query: str, storage: mut slice[u8]] return[Values!UrlError] {
    mut v         = values_new[];
    mut used: i64 = 0;
    mut first_err = false;
    mut rest      = query;
    limit[rest.len > 0] {
        mut item = rest;
        expr amp = strings::find_byte[rest, 38];
        if[amp >= 0] {
            set item = rest[0 until (amp as u64)];
            set rest = rest[(amp as u64) + 1 until rest.len];
        } else {
            set rest = "";
        };
        if[item.len == 0] {
            continue;
        };
        if[strings::find_byte[item, 59] >= 0] {
            set first_err = true;
            continue;
        };
        mut k        = item;
        mut val: str = "";
        expr eq      = strings::find_byte[item, 61];
        if[eq >= 0] {
            set k   = item[0 until (eq as u64)];
            set val = item[(eq as u64) + 1 until item.len];
        };
        match unescape[k, ENCODE_QUERY_COMPONENT, storage[(used as u64) until storage.len]] {
            Ok[kn] => {
                expr kstart = used;
                set used += kn;
                match unescape[val, ENCODE_QUERY_COMPONENT, storage[(used as u64) until storage.len]] {
                    Ok[vn] => {
                        expr vstart = used;
                        set used += vn;
                        if[!v.add[storage[(kstart as u64) until ((kstart + kn) as u64)] as str, storage[(vstart as u64) until ((vstart + vn) as u64)] as str]] {
                            return Err[UrlError.TooManyValues];
                        };
                    },
                    Err[e] => {
                        match e {
                            BufferTooSmall => { return Err[e]; },
                            _ => { set first_err = true; },
                        };
                    },
                };
            },
            Err[e] => {
                match e {
                    BufferTooSmall => { return Err[e]; },
                    _ => { set first_err = true; },
                };
            },
        };
    };
    if[first_err] {
        return Err[UrlError.InvalidQuery];
    };
    return Ok[v];
}
