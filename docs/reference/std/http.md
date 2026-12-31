# HTTP

`std::http` implements an HTTP/1.1 client and server. It does not allocate: the caller
provides the buffers, and requests and responses are views into them.

## Client

```sigma compile
use[std::io];
use[std::http];

func main[] return[i64!_] {
    mut request: array[u8, 4096];
    mut response: array[u8, 65536];
    expr r = http::get["https://example.com/", request[..], response[..]]?;
    io::print[r.status, " ", r.headers.get["Content-Type"], "\n", r.body, "\n"];
    return Ok[0];
}
```

- `http::post[url, content_type, body, request, response]?` sends a body.
- A response with an error status, such as 404, is a successful result. The status is
  available as `r.status`.
- A response that exceeds the buffer is an error. `do_stream` delivers a body incrementally.
- `http::client_new[]` returns a `Client` with default settings. Other settings are given at
  construction: `http::Client[timeout_ms = 5000, max_redirects = 3, user_agent = "my-tool",
  tls_roots = ""]`. A `Client` has the operations `get`, `post`, and `do`.

## Routing

A `Mux` dispatches a request to the handler that is registered for its method and path. It
can be used without a network connection:

```sigma run title="Routes"
use[std::io];
use[std::http];

func hello[r: http::Request] return[http::Response] {
    mut answer = http::response_new[200, r.path_value["name"]];
    answer.headers.add["Content-Type", "text/plain"];
    return answer;
}

func show[mux: http::Mux, method: str, target: str] {
    mut r = http::request_new[method];
    set r.target = target;
    r.headers.add["Host", "local"];
    mut scratch: array[u8, 1024];
    expr a = mux.serve[r, scratch[..]];
    io::print[method, " ", target, " -> ", a.status, "\n"];
}

func main[] {
    mut mux = http::mux_new[];
    mux.handle["GET /hello/{name}", hello];
    show[mux, "GET", "/hello/ada"];
    show[mux, "POST", "/hello/ada"];
    show[mux, "GET", "/other"];
}
```

```text expect=0
GET /hello/ada -> 200
POST /hello/ada -> 405
GET /other -> 404
```

| Pattern | Matches |
|---|---|
| `GET /items` | the path, for the methods `GET` and `HEAD` |
| `/items/{id}` | one path segment, available as `r.path_value["id"]` |
| `/files/{path...}` | all remaining segments |
| `/static/` | every path with this prefix |

The most specific pattern is selected. `handle` returns `false` for a malformed pattern and
for a pattern that conflicts with an existing one.

## Server

```sigma compile
use[std::http];
use[std::net];

func hello[r: http::Request] return[http::Response] {
    return http::response_new[200, "hello\n"];
}

func main[] return[i64!_] {
    mut mux = http::mux_new[];
    mux.handle["GET /", hello];
    mut listener = net::listen_tcp["tcp", ":8080"]?;
    mut input: array[u8, 16384];
    mut output: array[u8, 16384];
    http::serve[addr[listener], addr[mux], input[..], output[..], -1, 30000]?;
    return Ok[0];
}
```

`serve` processes one connection at a time and keeps it open between requests. The last two
arguments are the number of connections to accept, where -1 denotes no limit, and the idle
time limit in milliseconds.

`std::http::codec` parses and writes messages for programs that manage their own
connections.

## Proxies

The client honours `HTTPS_PROXY` for `https://` URLs and `HTTP_PROXY` for
`http://` URLs (or their lower-case names). Only `http://` proxies are
supported, with an optional `user:password@`. `NO_PROXY` is a comma-separated
list of hosts and domains, each with an optional `:port`, or `*`. Loopback
hosts are always reached directly.
