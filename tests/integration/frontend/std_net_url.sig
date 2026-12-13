// std::net::url against Go's net/url: escaping, parse, Values, and every row
// of Go's resolveReferenceTests table.
// expect-out: escape a+b%26c%3Dd%2Fe~ a%20b%2Fc%3Fd ok
// expect-out: unescape a b&c=d/e~ bad-escape
// expect-out: parse http user:pw example.com:8080 example.com 8080 /a%20b x=1&y=2 top
// expect-out: path /a b
// expect-out: string http://user:pw@example.com:8080/a%20b?x=1&y=2#top
// expect-out: request-uri /a%20b?x=1&y=2
// expect-out: v6 ::1 443
// expect-out: opaque mailto foo@example.com
// expect-out: errors true true true true
// expect-out: query 3 1 a b c&d  bad-query
// expect-out: encode a=1&b=x+y&b=2&c=%26
// expect-out: resolve 94 0
use[std::io];
use[std::core::result];
use[std::core::strings];
use[std::net::url];

func sv[buf: slice[u8], n: i64] return[str] {
    return buf[0 until (n as u64)] as str;
}

func show_url_err[r: url::Url!url::UrlError] return[bool] {
    match r {
        Ok[u] => { return false; },
        Err[e] => { return true; },
    };
}

// 1 when ResolveReference(base, ref).String() != want
func rr[base_s: str, ref: str, want: str] return[i64] {
    mut pb: array[u8, 512];
    mut ob: array[u8, 512];
    match url::parse[base_s] {
        Ok[b] => {
            match url::parse[ref] {
                Ok[r] => {
                    match url::resolve_reference[b, r, pb[..]] {
                        Ok[out] => {
                            match out.write[ob[..]] {
                                Ok[n] => {
                                    if[strings::equal[sv[ob[..], n], want]] { return 0; };
                                    io::print[
                                        "resolve mismatch ", base_s, " + ", ref, " = ",
                                        sv[ob[..], n], " want ", want, "\n"];
                                    return 1;
                                },
                                Err[e] => {},
                            };
                        },
                        Err[e] => {},
                    };
                },
                Err[e] => {},
            };
        },
        Err[e] => {},
    };
    io::print["resolve error ", base_s, " + ", ref, "\n"];
    return 1;
}

func main[] return[i64] {
    mut b1: array[u8, 256];
    mut b2: array[u8, 256];
    expr n1 = result::unwrap_or[url::query_escape["a b&c=d/e~", b1[..]], 0];
    expr n2 = result::unwrap_or[url::path_escape["a b/c?d", b2[..]], 0];
    io::print["escape ", sv[b1[..], n1], " ", sv[b2[..], n2], " ok\n"];
    mut un = result::unwrap_or[url::query_unescape["a+b%26c%3Dd%2Fe~", b1[..]], 0];
    mut badesc = "no";
    match url::query_unescape["%zz", b2[..]] {
        Ok[n] => {},
        Err[e] => { set badesc = "bad-escape"; },
    };
    io::print["unescape ", sv[b1[..], un], " ", badesc, "\n"];

    match url::parse["http://user:pw@example.com:8080/a%20b?x=1&y=2#top"] {
        Ok[u] => {
            io::print["parse ", u.scheme, " ", u.user, " ", u.host, " ", u.hostname[], " ",
                      u.port[], " ", u.path, " ", u.raw_query, " ", u.fragment, "\n"];
            expr pn = result::unwrap_or[url::path_unescape[u.path, b1[..]], 0];
            io::print["path ", sv[b1[..], pn], "\n"];
            expr wn = result::unwrap_or[u.write[b2[..]], 0];
            io::print["string ", sv[b2[..], wn], "\n"];
            expr rn = result::unwrap_or[u.request_uri_write[b2[..]], 0];
            io::print["request-uri ", sv[b2[..], rn], "\n"];
        },
        Err[e] => { io::print["parse failed\n"]; },
    };
    match url::parse["https://[::1]:443/"] {
        Ok[u] => { io::print["v6 ", u.hostname[], " ", u.port[], "\n"]; },
        Err[e] => { io::print["v6 failed\n"]; },
    };
    match url::parse["mailto:foo@example.com"] {
        Ok[u] => { io::print["opaque ", u.scheme, " ", u.opaque, "\n"]; },
        Err[e] => { io::print["opaque failed\n"]; },
    };
    io::print["errors ", show_url_err[url::parse[":foo"]], " ",
              show_url_err[url::parse["http://a b.com/"]], " ",
              show_url_err[url::parse["a:b/c"] ] == false, " ",
              show_url_err[url::parse["/x%2"]], "\n"];

    mut store_q: array[u8, 256];
    match url::parse_query["a=1&b=a+b&c=c%26d&a=", store_q[..]] {
        Ok[v] => {
            io::print["query ", v.count[] - 1, " ", v.get["a"], " ", v.get["b"], " ", v.get["c"], " ", v.get["zz"]];
        },
        Err[e] => { io::print["query failed"]; },
    };
    match url::parse_query["a=1;b=2", store_q[..]] {
        Ok[v] => { io::print[" accepted\n"]; },
        Err[e] => { io::print[" bad-query\n"]; },
    };
    mut vals = url::values_new[];
    vals.add["c", "&"];
    vals.add["b", "x y"];
    vals.add["a", "1"];
    vals.add["b", "2"];
    expr en = result::unwrap_or[vals.encode[b1[..]], 0];
    io::print["encode ", sv[b1[..], en], "\n"];

    mut bad: i64 = 0;
    set bad += rr["http://foo.com?a=b", "https://bar.com/", "https://bar.com/"];
    set bad += rr["http://foo.com/", "https://bar.com/?a=b", "https://bar.com/?a=b"];
    set bad += rr["http://foo.com/", "https://bar.com/?", "https://bar.com/?"];
    set bad += rr["http://foo.com/bar", "mailto:foo@example.com", "mailto:foo@example.com"];
    set bad += rr["http://foo.com/bar", "/baz", "http://foo.com/baz"];
    set bad += rr["http://foo.com/bar?a=b#f", "/baz", "http://foo.com/baz"];
    set bad += rr["http://foo.com/bar?a=b", "/baz?", "http://foo.com/baz?"];
    set bad += rr["http://foo.com/bar?a=b", "/baz?c=d", "http://foo.com/baz?c=d"];
    set bad += rr["http://foo.com/bar", "http://foo.com//baz", "http://foo.com//baz"];
    set bad += rr["http://foo.com/bar", "http://foo.com///baz/quux", "http://foo.com///baz/quux"];
    set bad += rr["https://foo.com/bar?a=b", "//bar.com/quux", "https://bar.com/quux"];
    set bad += rr["http://foo.com", ".", "http://foo.com/"];
    set bad += rr["http://foo.com/bar", ".", "http://foo.com/"];
    set bad += rr["http://foo.com/bar/", ".", "http://foo.com/bar/"];
    set bad += rr["http://foo.com", "bar", "http://foo.com/bar"];
    set bad += rr["http://foo.com/", "bar", "http://foo.com/bar"];
    set bad += rr["http://foo.com/bar/baz", "quux", "http://foo.com/bar/quux"];
    set bad += rr["http://foo.com/bar/baz/", "quux", "http://foo.com/bar/baz/quux"];
    set bad += rr["http://foo.com/bar/baz", "../quux", "http://foo.com/quux"];
    set bad += rr["http://foo.com/bar/baz", "../../../../../quux", "http://foo.com/quux"];
    set bad += rr["http://foo.com/bar", "..", "http://foo.com/"];
    set bad += rr["http://foo.com/bar/baz", "./..", "http://foo.com/"];
    set bad += rr["http://foo.com/bar/baz", "quux/dotdot/../tail", "http://foo.com/bar/quux/tail"];
    set bad += rr["http://foo.com/bar/baz", "quux/./dotdot/../tail", "http://foo.com/bar/quux/tail"];
    set bad += rr["http://foo.com/bar/baz", "quux/./dotdot/.././tail", "http://foo.com/bar/quux/tail"];
    set bad += rr["http://foo.com/bar/baz", "quux/./dotdot/./../tail", "http://foo.com/bar/quux/tail"];
    set bad += rr["http://foo.com/bar/baz", "quux/./dotdot/dotdot/././../../tail", "http://foo.com/bar/quux/tail"];
    set bad += rr["http://foo.com/bar/baz", "quux/./dotdot/dotdot/./.././../tail", "http://foo.com/bar/quux/tail"];
    set bad += rr["http://foo.com/bar/baz", "quux/./dotdot/dotdot/dotdot/./../../.././././tail", "http://foo.com/bar/quux/tail"];
    set bad += rr["http://foo.com/bar/baz", "quux/./dotdot/../dotdot/../dot/./tail/..", "http://foo.com/bar/quux/dot/"];
    set bad += rr["http://foo.com/dot/./dotdot/../foo/bar", "../baz", "http://foo.com/dot/baz"];
    set bad += rr["http://foo.com/bar", "...", "http://foo.com/..."];
    set bad += rr["http://foo.com/bar", ".#frag", "http://foo.com/#frag"];
    set bad += rr["http://example.org/", "#!$&%27()*+,;=", "http://example.org/#!$&%27()*+,;="];
    set bad += rr["http://foo.com/foo%2fbar/", "../baz", "http://foo.com/baz"];
    set bad += rr["http://foo.com/1/2%2f/3%2f4/5", "../../a/b/c", "http://foo.com/1/a/b/c"];
    set bad += rr["http://foo.com/1/2/3", "./a%2f../../b/..%2fc", "http://foo.com/1/2/b/..%2fc"];
    set bad += rr["http://foo.com/1/2%2f/3%2f4/5", "./a%2f../b/../c", "http://foo.com/1/2%2f/3%2f4/a%2f../c"];
    set bad += rr["http://foo.com/foo%20bar/", "../baz", "http://foo.com/baz"];
    set bad += rr["http://foo.com/foo", "../bar%2fbaz", "http://foo.com/bar%2fbaz"];
    set bad += rr["http://foo.com/foo%2dbar/", "./baz-quux", "http://foo.com/foo%2dbar/baz-quux"];
    set bad += rr["http://a/b/c/d;p?q", "g:h", "g:h"];
    set bad += rr["http://a/b/c/d;p?q", "g", "http://a/b/c/g"];
    set bad += rr["http://a/b/c/d;p?q", "./g", "http://a/b/c/g"];
    set bad += rr["http://a/b/c/d;p?q", "g/", "http://a/b/c/g/"];
    set bad += rr["http://a/b/c/d;p?q", "/g", "http://a/g"];
    set bad += rr["http://a/b/c/d;p?q", "//g", "http://g"];
    set bad += rr["http://a/b/c/d;p?q", "?y", "http://a/b/c/d;p?y"];
    set bad += rr["http://a/b/c/d;p?q", "g?y", "http://a/b/c/g?y"];
    set bad += rr["http://a/b/c/d;p?q", "#s", "http://a/b/c/d;p?q#s"];
    set bad += rr["http://a/b/c/d;p?q", "g#s", "http://a/b/c/g#s"];
    set bad += rr["http://a/b/c/d;p?q", "g?y#s", "http://a/b/c/g?y#s"];
    set bad += rr["http://a/b/c/d;p?q", ";x", "http://a/b/c/;x"];
    set bad += rr["http://a/b/c/d;p?q", "g;x", "http://a/b/c/g;x"];
    set bad += rr["http://a/b/c/d;p?q", "g;x?y#s", "http://a/b/c/g;x?y#s"];
    set bad += rr["http://a/b/c/d;p?q", "", "http://a/b/c/d;p?q"];
    set bad += rr["http://a/b/c/d;p?q", ".", "http://a/b/c/"];
    set bad += rr["http://a/b/c/d;p?q", "./", "http://a/b/c/"];
    set bad += rr["http://a/b/c/d;p?q", "..", "http://a/b/"];
    set bad += rr["http://a/b/c/d;p?q", "../", "http://a/b/"];
    set bad += rr["http://a/b/c/d;p?q", "../g", "http://a/b/g"];
    set bad += rr["http://a/b/c/d;p?q", "../..", "http://a/"];
    set bad += rr["http://a/b/c/d;p?q", "../../", "http://a/"];
    set bad += rr["http://a/b/c/d;p?q", "../../g", "http://a/g"];
    set bad += rr["http://a/b/c/d;p?q", "../../../g", "http://a/g"];
    set bad += rr["http://a/b/c/d;p?q", "../../../../g", "http://a/g"];
    set bad += rr["http://a/b/c/d;p?q", "/./g", "http://a/g"];
    set bad += rr["http://a/b/c/d;p?q", "/../g", "http://a/g"];
    set bad += rr["http://a/b/c/d;p?q", "g.", "http://a/b/c/g."];
    set bad += rr["http://a/b/c/d;p?q", ".g", "http://a/b/c/.g"];
    set bad += rr["http://a/b/c/d;p?q", "g..", "http://a/b/c/g.."];
    set bad += rr["http://a/b/c/d;p?q", "..g", "http://a/b/c/..g"];
    set bad += rr["http://a/b/c/d;p?q", "./../g", "http://a/b/g"];
    set bad += rr["http://a/b/c/d;p?q", "./g/.", "http://a/b/c/g/"];
    set bad += rr["http://a/b/c/d;p?q", "g/./h", "http://a/b/c/g/h"];
    set bad += rr["http://a/b/c/d;p?q", "g/../h", "http://a/b/c/h"];
    set bad += rr["http://a/b/c/d;p?q", "g;x=1/./y", "http://a/b/c/g;x=1/y"];
    set bad += rr["http://a/b/c/d;p?q", "g;x=1/../y", "http://a/b/c/y"];
    set bad += rr["http://a/b/c/d;p?q", "g?y/./x", "http://a/b/c/g?y/./x"];
    set bad += rr["http://a/b/c/d;p?q", "g?y/../x", "http://a/b/c/g?y/../x"];
    set bad += rr["http://a/b/c/d;p?q", "g#s/./x", "http://a/b/c/g#s/./x"];
    set bad += rr["http://a/b/c/d;p?q", "g#s/../x", "http://a/b/c/g#s/../x"];
    set bad += rr["https://a/b/c/d;p?q", "//g?q", "https://g?q"];
    set bad += rr["https://a/b/c/d;p?q", "//g#s", "https://g#s"];
    set bad += rr["https://a/b/c/d;p?q", "//g/d/e/f?y#s", "https://g/d/e/f?y#s"];
    set bad += rr["https://a/b/c/d;p#s", "?y", "https://a/b/c/d;p?y"];
    set bad += rr["https://a/b/c/d;p?q#s", "?y", "https://a/b/c/d;p?y"];
    set bad += rr["https://a/b/c/d;p?q#s", "?", "https://a/b/c/d;p?"];
    set bad += rr["https://foo.com/bar?a=b", "http:opaque", "http:opaque"];
    set bad += rr["http:opaque?x=y#zzz", "https:/foo?a=b#frag", "https:/foo?a=b#frag"];
    set bad += rr["http:opaque?x=y#zzz", "https:foo:bar", "https:foo:bar"];
    set bad += rr["http:opaque?x=y#zzz", "https:bar/baz?a=b#frag", "https:bar/baz?a=b#frag"];
    set bad += rr["http:opaque?x=y#zzz", "https://user@host:1234?a=b#frag", "https://user@host:1234?a=b#frag"];
    set bad += rr["http:opaque?x=y#zzz", "?a=b#frag", "http:opaque?a=b#frag"];
    io::print["resolve 94 ", bad, "\n"];
    return 0;
}
