/*
 * std/http/server — Go's http.ServeMux (1.22 patterns) and a persistent-
 * connection HTTP/1.1 server loop (go/src/net/http/{pattern,server}.go).
 *
 *   func hello[r: http::Request] return[http::Response] {
 *       return http::response_new[200, r.path_value["name"]];
 *   }
 *   mut mux = http::mux_new[];
 *   eval mux.handle["GET /hello/{name}", hello];
 *   mut l = net::listen_tcp["tcp", ":8080"]?;
 *   eval http::serve[addr[l], addr[mux], input[..], output[..], 0 - 1, 30000]?;
 *
 * Patterns: "[METHOD ][HOST]/PATH", where PATH segments are literals,
 * {name} (one segment), {name...} (the rest; last only) or {$} (end, after
 * a trailing slash). A trailing '/' makes a subtree pattern. GET also
 * matches HEAD. The most specific matching pattern wins, by Go's rules;
 * handle refuses (returns false) where Go would panic: a malformed pattern
 * or one that conflicts with a registered pattern.
 *
 * Serving is sequential: one connection at a time, keep-alive and
 * pipelining honoured, each connection closed on error, on
 * "Connection: close", or when the idle timeout passes.
 */

mode[functional];

use[std::core::strings];
use[std::net::tcp];
use[std::http::codec];

const MAX_ROUTES: i64 = 64;
const MAX_SEGS: i64   = 16;
const MAX_TOKENS: i64 = 32;

// segment kinds
const SEG_LIT: i64   = 0;
const SEG_WILD: i64  = 1;
const SEG_MULTI: i64 = 2; // {name...} or the anonymous trailing-slash subtree
const SEG_END: i64   = 3; // {$}: the "/" token

// Go's pattern relationships
const REL_EQUIVALENT: i64    = 0;
const REL_MORE_GENERAL: i64  = 1;
const REL_MORE_SPECIFIC: i64 = 2;
const REL_DISJOINT: i64      = 3;
const REL_OVERLAPS: i64      = 4;

store Seg {
    mut kind: i64;
    mut text: str; // the literal, or the wildcard name ("" for the subtree)
}

store Route {
    mut method:  str;
    mut host:    str;
    mut segs:    array[Seg, 16];
    mut nsegs:   i64;
    mut handler: func[codec::Request] return[codec::Response];
}

// path token: [start, end) in the path; the trailing-slash token "/" is
// empty at path.len
store Tok {
    mut start: i64;
    mut end:   i64;
    mut slash: bool;
}

store Toks {
    mut items: array[Tok, 32];
    mut len:   i64;
}

private func is_ident_char[c: u8] return[bool] {
    return strings::is_alnum[c] || c == 95;
}

private func inverse[r: i64] return[i64] {
    if[r == REL_MORE_GENERAL] { return REL_MORE_SPECIFIC; };
    if[r == REL_MORE_SPECIFIC] { return REL_MORE_GENERAL; };
    return r;
}

private func combine[r1: i64, r2: i64] return[i64] {
    if[r1 == REL_EQUIVALENT] { return r2; };
    if[r1 == REL_DISJOINT] { return REL_DISJOINT; };
    if[r1 == REL_OVERLAPS] {
        if[r2 == REL_DISJOINT] { return REL_DISJOINT; };
        return REL_OVERLAPS;
    };
    if[r2 == REL_EQUIVALENT] { return r1; };
    if[r2 == inverse[r1]] { return REL_OVERLAPS; };
    return r2;
}

private func compare_methods[m1: str, m2: str] return[i64] {
    if[strings::equal[m1, m2]] { return REL_EQUIVALENT; };
    if[m1.len == 0] { return REL_MORE_GENERAL; };
    if[m2.len == 0] { return REL_MORE_SPECIFIC; };
    if[strings::equal[m1, "GET"] && strings::equal[m2, "HEAD"]] { return REL_MORE_GENERAL; };
    if[strings::equal[m2, "GET"] && strings::equal[m1, "HEAD"]] { return REL_MORE_SPECIFIC; };
    return REL_DISJOINT;
}

// Go's compareSegments; {$} is the literal "/" segment there
private func compare_segments[s1: Seg, s2: Seg] return[i64] {
    expr m1 = s1.kind == SEG_MULTI;
    expr m2 = s2.kind == SEG_MULTI;
    if[m1 && m2] { return REL_EQUIVALENT; };
    if[m1] { return REL_MORE_GENERAL; };
    if[m2] { return REL_MORE_SPECIFIC; };
    expr w1 = s1.kind == SEG_WILD;
    expr w2 = s2.kind == SEG_WILD;
    if[w1 && w2] { return REL_EQUIVALENT; };
    if[w1] {
        if[s2.kind == SEG_END] { return REL_DISJOINT; };
        return REL_MORE_GENERAL;
    };
    if[w2] {
        if[s1.kind == SEG_END] { return REL_DISJOINT; };
        return REL_MORE_SPECIFIC;
    };
    if[s1.kind == SEG_END && s2.kind == SEG_END] { return REL_EQUIVALENT; };
    if[s1.kind == SEG_END || s2.kind == SEG_END] { return REL_DISJOINT; };
    if[strings::equal[s1.text, s2.text]] { return REL_EQUIVALENT; };
    return REL_DISJOINT;
}

// Go's comparePaths
private func compare_paths[p1: Route, p2: Route] return[i64] {
    expr last1 = p1.segs[p1.nsegs - 1].kind == SEG_MULTI;
    expr last2 = p2.segs[p2.nsegs - 1].kind == SEG_MULTI;
    if[p1.nsegs != p2.nsegs && !last1 && !last2] {
        return REL_DISJOINT;
    };
    mut rel    = REL_EQUIVALENT;
    mut i: i64 = 0;
    limit[i < p1.nsegs && i < p2.nsegs][i += 1] {
        set rel = combine[rel, compare_segments[p1.segs[i], p2.segs[i]]];
        if[rel == REL_DISJOINT] {
            return rel;
        };
    };
    if[p1.nsegs == p2.nsegs] {
        return rel;
    };
    if[p1.nsegs < p2.nsegs && last1] {
        return combine[rel, REL_MORE_GENERAL];
    };
    if[p2.nsegs < p1.nsegs && last2] {
        return combine[rel, REL_MORE_SPECIFIC];
    };
    return REL_DISJOINT;
}

// Go's comparePathsAndMethods
private func compare_routes[p1: Route, p2: Route] return[i64] {
    expr m = compare_methods[p1.method, p2.method];
    if[m == REL_DISJOINT] {
        return REL_DISJOINT;
    };
    return combine[m, compare_paths[p1, p2]];
}

// Split a request path into tokens, as patterns are split: "/a/b/" is
// a, b and the trailing "/" token; "/" alone is just "/".
private func tokenize[path: str, out: noescape ptr[Toks]] return[bool] {
    set out.len = 0;
    if[path.len == 0 || path[0] != 47] {
        return false;
    };
    mut p: i64 = 1;
    expr n     = path.len as i64;
    limit {
        if[out.len >= MAX_TOKENS] {
            return false;
        };
        mut e = p;
        limit[e < n && path[e] != 47][e += 1] {};
        if[e == p && e == n] {
            // the piece after a final '/': the trailing-slash token
            set out.items[out.len] = Tok[start = n, end = n, slash = true];
            set out.len += 1;
            return true;
        };
        set out.items[out.len] = Tok[start = p, end = e, slash = false];
        set out.len += 1;
        if[e >= n] {
            return true;
        };
        set p = e + 1;
    };
}

// Parse a pattern into a route (Go's parsePattern); nsegs is -1 when the
// pattern is malformed. The route borrows pattern (single-source return).
private func parse_pattern[pattern: str, h: func[codec::Request] return[codec::Response]] return[Route] {
    mut bad         = Route[method = "", host = "", nsegs = 0 - 1, handler = h];
    mut rest        = pattern;
    mut method: str = "";
    expr sp         = strings::find_byte[rest, 32];
    if[sp >= 0] {
        set method = rest[0 until (sp as u64)];
        set rest   = rest[(sp as u64) until rest.len];
        limit[rest.len > 0 && (rest[0] == 32 || rest[0] == 9)] {
            set rest = rest[1 until rest.len];
        };
        if[method.len == 0] {
            return bad;
        };
        over[i = 0 until method.len] {
            expr c = method[i];
            if[!(strings::is_alnum[c] || c == 33 || c == 35 || c == 36 || c == 37 || c == 38 ||
                c == 39 || c == 42 || c == 43 || c == 45 || c == 46 || c == 94 || c == 95 ||
                c == 96 || c == 124 || c == 126)] {
                return bad;
            };
        };
    };
    expr slash = strings::find_byte[rest, 47];
    if[slash < 0] {
        return bad;
    };
    expr host = rest[0 until (slash as u64)];
    expr path = rest[(slash as u64) until rest.len];
    mut r     = Route[method = method, host = host, nsegs = 0, handler = h];
    mut toks  = Toks[len = 0];
    if[!tokenize[path, addr[toks]]] {
        return bad;
    };
    over[i = 0 until (toks.len as u64)] {
        if[r.nsegs >= MAX_SEGS] {
            return bad;
        };
        expr t    = toks.items[i];
        expr last = (i as i64) == toks.len - 1;
        if[t.slash] {
            // trailing slash: an anonymous subtree wildcard
            set r.segs[r.nsegs] = Seg[kind = SEG_MULTI, text = ""];
            set r.nsegs += 1;
            continue;
        };
        expr seg = path[(t.start as u64) until (t.end as u64)];
        if[seg.len > 0 && seg[0] == 123] {
            if[seg[seg.len - 1] != 125 || seg.len < 3] {
                return bad;
            };
            mut name = seg[1 until seg.len - 1];
            if[strings::equal[name, "$"]] {
                // {$} must be last and follow a slash: "/x/{$}" or "/{$}"
                if[!last] {
                    return bad;
                };
                set r.segs[r.nsegs] = Seg[kind = SEG_END, text = ""];
                set r.nsegs += 1;
                continue;
            };
            mut kind = SEG_WILD;
            if[strings::ends_with[name, "..."]] {
                if[!last] {
                    return bad;
                };
                set kind = SEG_MULTI;
                set name = name[0 until name.len - 3];
            };
            if[name.len == 0 || strings::is_digit[name[0]]] {
                return bad;
            };
            over[k = 0 until name.len] {
                if[!is_ident_char[name[k]]] {
                    return bad;
                };
            };
            over[j = 0 until (r.nsegs as u64)] {
                if[r.segs[j].kind != SEG_LIT && strings::equal[r.segs[j].text, name]] {
                    return bad; // duplicate wildcard name
                };
            };
            set r.segs[r.nsegs] = Seg[kind = kind, text = name];
            set r.nsegs += 1;
            continue;
        };
        if[strings::find_byte[seg, 123] >= 0 || strings::find_byte[seg, 125] >= 0] {
            return bad; // a brace inside a literal segment
        };
        set r.segs[r.nsegs] = Seg[kind = SEG_LIT, text = seg];
        set r.nsegs += 1;
    };
    return r;
}

// Does route match the tokens of path? Captures go to params.
private func match_route[r: Route, path: str, toks: Toks, params: noescape ptr[codec::Params]] return[bool] {
    set params.len = 0;
    mut i: i64     = 0;
    limit[i < r.nsegs][i += 1] {
        expr sg = r.segs[i];
        if[sg.kind == SEG_MULTI] {
            if[i >= toks.len] {
                return false; // a subtree needs at least the "/" token
            };
            if[sg.text.len > 0] {
                params.add[sg.text, path[(toks.items[i].start as u64) until path.len]];
            };
            return true;
        };
        if[i >= toks.len] {
            return false;
        };
        expr t = toks.items[i];
        if[sg.kind == SEG_END] {
            if[!t.slash] { return false; };
        } elif[sg.kind == SEG_WILD] {
            if[t.slash || t.end == t.start] { return false; };
            params.add[sg.text, path[(t.start as u64) until (t.end as u64)]];
        } else {
            if[t.slash || !strings::equal[path[(t.start as u64) until (t.end as u64)], sg.text]] {
                return false;
            };
        };
    };
    return i == toks.len;
}

private func method_matches[route_method: str, method: str] return[bool] {
    if[route_method.len == 0 || strings::equal[route_method, method]] {
        return true;
    };
    return strings::equal[route_method, "GET"] && strings::equal[method, "HEAD"];
}

private func host_only[h: str] return[str] {
    if[h.len > 0 && h[0] == 91] {
        expr close = strings::find_byte[h, 93];
        if[close > 0] {
            return h[1 until (close as u64)];
        };
    };
    expr colon = strings::rfind_byte[h, 58];
    if[colon >= 0] {
        return h[0 until (colon as u64)];
    };
    return h;
}

// Go's cleanPath: path.Clean keeping a trailing slash; written into buf.
private func clean_path[path: str, buf: mut slice[u8]] return[i64] {
    if[path.len + 2 > buf.len] {
        return 0 - 1;
    };
    mut w: i64 = 0;
    set buf[0] = 47;
    set w      = 1;
    mut p: i64 = 0;
    expr n     = path.len as i64;
    limit[p < n] {
        limit[p < n && path[p] == 47][p += 1] {};
        mut e = p;
        limit[e < n && path[e] != 47][e += 1] {};
        expr seg = path[(p as u64) until (e as u64)];
        if[seg.len == 0 || strings::equal[seg, "."]] {
        } elif[strings::equal[seg, ".."]] {
            if[w > 1] {
                set w -= 1;
                limit[w > 1 && buf[w - 1] != 47][w -= 1] {};
            };
        } else {
            if[w > 1 && buf[w - 1] != 47] {
                set buf[w] = 47;
                set w += 1;
            };
            over[k = 0 until seg.len] {
                set buf[w] = seg[k];
                set w += 1;
            };
        };
        set p = e;
    };
    if[w > 1 && buf[w - 1] == 47] {
        set w -= 1;
    };
    // keep a trailing slash ("/a/" stays "/a/", "/a/." becomes "/a/")
    expr trailing = n > 1 && (path[n - 1] == 47 || strings::ends_with[path, "/."] || strings::ends_with[path, "/.."]);
    if[trailing && !(w == 1 && buf[0] == 47)] {
        set buf[w] = 47;
        set w += 1;
    };
    return w;
}

// ---- ServeMux ----------------------------------------------------------------------------------

store Mux {
    mut routes: array[Route, 64];
    mut len:    i64;

    // Register handler for pattern (Go's HandleFunc). false for a malformed
    // pattern, a conflict with a registered pattern, or a full table.
    op handle[self: Mux, pattern: str, handler: func[codec::Request] return[codec::Response]] return[bool] {
        if[self.len >= MAX_ROUTES] {
            return false;
        };
        expr r = parse_pattern[pattern, handler];
        if[r.nsegs < 1] {
            return false;
        };
        over[i = 0 until self.len] {
            if[strings::equal[self.routes[i].host, r.host]] {
                expr rel = compare_routes[r, self.routes[i]];
                if[rel == REL_EQUIVALENT || rel == REL_OVERLAPS] {
                    return false;
                };
            };
        };
        set self.routes[self.len] = r;
        set self.len += 1;
        return true;
    }

    // Index of the most specific route matching method/host/path, or -1.
    // allowed_any says whether some route matched the path for another method.
    op find[
        self: Mux,
        method: str,
        host: str,
        path: str,
        params: noescape ptr[codec::Params],
        allowed_any: noescape ptr[bool],
    ] return[i64] {
        mut toks               = Toks[len = 0];
        set deref[allowed_any] = false;
        if[!tokenize[path, addr[toks]]] {
            return 0 - 1;
        };
        mut best: i64      = 0 - 1;
        mut scratch_params = codec::params_new[];
        over[i = 0 until self.len] {
            expr r = self.routes[i];
            if[r.host.len > 0 && !strings::equal_fold[r.host, host]] {
                continue;
            };
            if[!match_route[r, path, toks, addr[scratch_params]]] {
                continue;
            };
            if[!method_matches[r.method, method]] {
                set deref[allowed_any] = true;
                continue;
            };
            mut better = best < 0;
            if[!better] {
                expr b = self.routes[best];
                if[r.host.len > 0 && b.host.len == 0] {
                    set better = true;
                } elif[r.host.len == b.host.len || (r.host.len > 0) == (b.host.len > 0)] {
                    set better = compare_routes[r, b] == REL_MORE_SPECIFIC;
                };
            };
            if[better] {
                set best          = i as i64;
                set deref[params] = scratch_params;
            };
        };
        return best;
    }

    /*
     * Dispatch request (Go's ServeMux.ServeHTTP): clean-path and
     * trailing-slash redirects (301), 404, and 405 with Allow.
     * scratch is caller-owned because redirect Location and 405 Allow values
     * are views into it and therefore outlive this call in the returned
     * Response. The connection loop keeps the buffer alive through encoding.
     */
    op serve[self: Mux, request: codec::Request, scratch: mut slice[u8]] return[codec::Response] {
        expr path = request.path[];
        expr host = host_only[request.host[]];
        if[!strings::equal[request.method, "CONNECT"]] {
            expr cn = clean_path[path, scratch];
            if[cn > 0 && !strings::equal[scratch[0 until (cn as u64)] as str, path]] {
                expr loc_n = self.append_query[cn, request.raw_query[], scratch];
                return codec::redirect_response[301, scratch[0 until (loc_n as u64)] as str];
            };
        };
        mut params       = codec::params_new[];
        mut other_method = false;
        expr idx         = self.find[request.method, host, path, addr[params], addr[other_method]];
        if[idx >= 0] {
            mut r        = request;
            set r.params = params;
            expr h       = self.routes[idx].handler;
            return h[r];
        };
        // "/dir" when only "/dir/" is registered: redirect, as Go does
        if[path.len + 1 < 1024 && !strings::ends_with[path, "/"]] {
            mut alt: array[u8, 1024];
            over[i = 0 until path.len] {
                set alt[i] = path[i];
            };
            set alt[path.len] = 47;
            expr alt_path     = alt[0 until path.len + 1] as str;
            mut p2            = codec::params_new[];
            mut o2            = false;
            expr j            = self.find[request.method, host, alt_path, addr[p2], addr[o2]];
            if[j >= 0 && self.routes[j].segs[self.routes[j].nsegs - 1].kind == SEG_MULTI &&
                self.routes[j].segs[self.routes[j].nsegs - 1].text.len == 0] {
                over[i = 0 until alt_path.len] {
                    set scratch[i] = alt_path[i];
                };
                expr loc_n = self.append_query[alt_path.len as i64, request.raw_query[], scratch];
                return codec::redirect_response[301, scratch[0 until (loc_n as u64)] as str];
            };
        };
        if[other_method] {
            expr n   = self.allow_list[host, path, scratch];
            mut resp = codec::error_response[405, "Method Not Allowed"];
            resp.headers.add["Allow", scratch[0 until (n as u64)] as str];
            return resp;
        };
        return codec::error_response[404, "404 page not found"];
    }

    // "?query" after scratch[0 until at]; the new length
    op append_query[self: Mux, at: i64, query: str, scratch: mut slice[u8]] return[i64] {
        if[query.len == 0 || at + 1 + (query.len as i64) > (scratch.len as i64)] {
            return at;
        };
        set scratch[at] = 63;
        over[i = 0 until query.len] {
            set scratch[at + 1 + (i as i64)] = query[i];
        };
        return at + 1 + (query.len as i64);
    }

    // The methods of routes matching path, comma-separated into scratch
    // (GET implies HEAD), as Go's 405 Allow header.
    op allow_list[self: Mux, host: str, path: str, scratch: mut slice[u8]] return[i64] {
        mut toks = Toks[len = 0];
        tokenize[path, addr[toks]];
        mut ps       = codec::params_new[];
        mut w: i64   = 0;
        mut saw_get  = false;
        mut saw_head = false;
        over[i = 0 until self.len] {
            expr r = self.routes[i];
            if[r.method.len == 0 || (r.host.len > 0 && !strings::equal_fold[r.host, host])] {
                continue;
            };
            if[!match_route[r, path, toks, addr[ps]]] {
                continue;
            };
            if[strings::equal[r.method, "GET"]] { set saw_get = true; };
            if[strings::equal[r.method, "HEAD"]] { set saw_head = true; };
            if[w + (r.method.len as i64) + 2 > (scratch.len as i64)] {
                continue;
            };
            if[w > 0] {
                set scratch[w]     = 44;
                set scratch[w + 1] = 32;
                set w += 2;
            };
            over[k = 0 until r.method.len] {
                set scratch[w] = r.method[k];
                set w += 1;
            };
        };
        if[saw_get && !saw_head && w + 6 <= (scratch.len as i64)] {
            expr extra = ", HEAD";
            over[k = 0 until extra.len] {
                set scratch[w] = extra[k];
                set w += 1;
            };
        };
        return w;
    }
}

func mux_new[] return[Mux] {
    return Mux[len = 0];
}

// ---- connection serving ------------------------------------------------------------------------

private func connection_close_response[status: i64, msg: str] return[codec::Response] {
    mut r = codec::error_response[status, msg];
    r.headers.add["Connection", "close"];
    return r;
}

/*
 * Serve requests on one connection until it closes (Go's conn.serve):
 * keep-alive and pipelining, HEAD without a body, 100-continue, 400 for a
 * malformed request and 431 when a request does not fit in input. The
 * stream is not closed here. idle_timeout_ms bounds each wait for a request
 * (0: no timeout). Returns the number of requests answered.
 */
func serve_conn[
    stream: noescape ptr[tcp::TcpStream],
    mux: noescape ptr[Mux],
    input: mut slice[u8],
    output: mut slice[u8],
    idle_timeout_ms: i64,
] return[i64!codec::HttpError] {
    if[idle_timeout_ms > 0] {
        match stream.set_read_timeout[idle_timeout_ms] {
            Ok[k] => {},
            Err[e] => { return Err[codec::HttpError.Io]; },
        };
    };
    mut used: i64   = 0;
    mut served: i64 = 0;
    mut mux_scratch: array[u8, 2048];
    limit {
        mut req = codec::request_new["GET"];
        match codec::read_request_from[deref[stream], input, used] {
            Ok[r] => { set req = r; },
            Err[e] => {
                match e {
                    Incomplete => { return Ok[served]; },
                    Timeout => { return Ok[served]; },
                    MessageTooLarge => {
                        match codec::write_response_to[
                            stream,
                            connection_close_response[431, "431 Request Header Fields Too Large"],
                            output,
                        ] {
                            Ok[n] => { return Ok[served]; },
                            Err[e] => { return Err[e]; },
                        };
                    },
                    InvalidRequest => {
                        match codec::write_response_to[
                            stream,
                            connection_close_response[400, "400 Bad Request"],
                            output,
                        ] {
                            Ok[n] => { return Ok[served]; },
                            Err[e] => { return Err[e]; },
                        };
                    },
                    _ => { return Err[e]; },
                };
            },
        };
        mut resp = mux.serve[req, mux_scratch[..]];
        mut keep = req.keep_alive[] && !resp.headers.has_token["Connection", "close"];
        if[!keep] {
            resp.headers.replace["Connection", "close"];
        } elif[req.minor == 0] {
            resp.headers.replace["Connection", "keep-alive"];
        };
        mut n: i64 = 0;
        if[strings::equal[req.method, "HEAD"]] {
            match codec::write_response_head[resp, output] {
                Ok[k] => { set n = k; },
                Err[e] => { return Err[codec::HttpError.InvalidResponse]; },
            };
        } else {
            match codec::write_response[resp, output] {
                Ok[k] => { set n = k; },
                Err[e] => {
                    match e {
                        BufferTooSmall => { return Err[codec::HttpError.BufferTooSmall]; },
                        _ => { return Err[codec::HttpError.InvalidResponse]; },
                    };
                },
            };
        };
        match stream.write_all[output[0 until (n as u64)]] {
            Ok[k] => {},
            Err[e] => { return Err[codec::HttpError.Io]; },
        };
        set served += 1;
        if[!keep] {
            return Ok[served];
        };
        // keep the pipelined bytes after this request
        expr consumed = req.consumed;
        expr left     = req.buffered - consumed;
        over[i = 0 until (left as u64)] {
            set input[i as i64] = input[consumed + (i as i64)];
        };
        set used = left;
    };
}

// Accept and serve connections one at a time (Go's Server.Serve, without
// goroutines). max_conns < 0 serves forever; otherwise returns after that
// many connections with the number of requests answered.
func serve[
    listener: noescape ptr[tcp::TcpListener],
    mux: noescape ptr[Mux],
    input: mut slice[u8],
    output: mut slice[u8],
    max_conns: i64,
    idle_timeout_ms: i64,
] return[i64!codec::HttpError] {
    mut conns: i64 = 0;
    mut total: i64 = 0;
    limit[max_conns < 0 || conns < max_conns] {
        match listener.accept[] {
            Ok[accepted] => {
                mut stream = accepted;
                match serve_conn[addr[stream], mux, input, output, idle_timeout_ms] {
                    Ok[n] => { set total += n; },
                    Err[e] => {},
                };
                stream.close[];
                set conns += 1;
            },
            Err[e] => { return Err[codec::HttpError.Io]; },
        };
    };
    return Ok[total];
}

// Accept one connection, read one request, call handler, send one response
// with "Connection: close", and close.
func serve_once[
    listener: noescape ptr[tcp::TcpListener],
    input: mut slice[u8],
    output: mut slice[u8],
    handler: func[codec::Request] return[codec::Response],
] return[i64!codec::HttpError] {
    match listener.accept[] {
        Ok[accepted] => {
            mut stream = accepted;
            match codec::read_request[stream, input] {
                Ok[request] => {
                    mut response = handler[request];
                    response.headers.replace["Connection", "close"];
                    if[strings::equal[request.method, "HEAD"]] {
                        match codec::write_response_head_to[addr[stream], response, output] {
                            Ok[n] => {
                                stream.close[];
                                return Ok[n];
                            },
                            Err[e] => {
                                stream.close[];
                                return Err[e];
                            },
                        };
                    };
                    match codec::write_response_to[addr[stream], response, output] {
                        Ok[n] => {
                            stream.close[];
                            return Ok[n];
                        },
                        Err[e] => {
                            stream.close[];
                            return Err[e];
                        },
                    };
                },
                Err[e] => {
                    stream.close[];
                    return Err[e];
                },
            };
        },
        Err[e] => { return Err[codec::HttpError.Io]; },
    };
}
