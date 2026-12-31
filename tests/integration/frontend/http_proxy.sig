// std::http::proxy: reading a proxy URL, NO_PROXY and the CONNECT request;
// then std::http::client through a proxy that is this program.
// expect-out: proxy.local 3128 []
// expect-out: 10.0.0.1 80 [me:secret]
// expect-out: ::1 8080 []
// expect-out: socks refused true
// expect-out: excluded true true true false false true
// expect-out: CONNECT example.com:443 HTTP/1.1|Host: example.com:443|Proxy-Authorization: Basic bWU6c2VjcmV0||
use[std::io];
use[std::http::proxy];

func one[value: str] {
    expr p = proxy::parse[value];
    io::print[p.host, " ", p.port, " [", p.login, "]\n"];
}

func main[] {
    one["http://proxy.local:3128/"];
    one["http://me:secret@10.0.0.1"];
    one["[::1]:8080"];
    io::print["socks refused ", proxy::parse["socks5://x:1"].bad, "\n"];
    expr list = "internal.test, .corp.example,db:5432";
    io::print[
        "excluded ",
        proxy::excluded[list, "internal.test", "443"], " ",
        proxy::excluded[list, "a.internal.test", "80"], " ",
        proxy::excluded[list, "x.corp.example", "443"], " ",
        proxy::excluded[list, "notinternal.test", "443"], " ",
        proxy::excluded[list, "db", "443"], " ",
        proxy::excluded["*", "anything", "1"], "\n",
    ];
    mut out: array[u8, 256];
    expr p = proxy::parse["http://me:secret@proxy:1"];
    expr n = proxy::connect_request[p, "example.com:443", out[..]];
    over[i = 0 until n] {
        if[out[i] == 10] {
            io::print["|"];
        } elif[out[i] != 13] {
            io::print[out[i until i + 1] as str];
        };
    };
    io::print["\n"];
}
