# Networking

`std::net` provides TCP, UDP, and Unix-domain sockets, TLS, name resolution, addresses, and
URLs.

## TCP

```sigma run title="A TCP connection"
use[std::io];
use[std::net];

func main[] return[i64!_] {
    // Port 0 asks the system for a free port.
    mut listener = net::listen_tcp["tcp", "127.0.0.1:0"]?;
    mut client = net::tcp_connect[listener.local_addr[]?]?;
    mut server = listener.accept[]?;

    client.write_all["ping" as slice[u8]]?;
    mut buf: array[u8, 16];
    expr n = server.read[buf[..]]?;
    io::print["server got ", buf[0 until n] as str, "\n"];

    server.close[];
    client.close[];
    listener.close[];
    return Ok[0];
}
```

```text expect=0
server got ping
```

| Purpose | Function |
|---|---|
| connect to a named host | `net::dial_tcp["tcp", "example.com:80"]?` |
| connect with a time limit in milliseconds | `net::dial_tcp_timeout["tcp", "example.com:80", 3000]?` |
| listen on all addresses | `net::listen_tcp["tcp", ":8080"]?` |

The operations of a stream include `read[buf]?`, `write_all[bytes]?`, `read_exact[buf]?`,
`peer_addr[]?`, `set_nodelay[on]?`, `set_read_timeout[ms]?`, and `close[]`.

- `read` returns the bytes that are available, which may be a part of the data sent. The
  result 0 denotes that the peer has closed the connection.
- A stream is an owned value. It cannot be used after `close[]`.
- A connection to an untrusted peer should have a time limit.

[Concurrency](concurrency.md) describes the handling of several connections. Stream
operations have variants that take a runtime, such as `accept_on[rt]`.

## TLS

`net::tls_connect["example.com", "443", 5000]?` establishes a TLS 1.3 connection and verifies
the certificate against the certificate authorities of the system. The stream has the read
and write operations of a TCP stream.

## UDP and Unix-domain sockets

UDP transfers individual datagrams without a delivery guarantee. `recv_from` stores the
address of the sender through a pointer:

```sigma run title="A UDP datagram"
use[std::io];
use[std::net];

func main[] return[i64!_] {
    mut a = net::listen_udp["udp", "127.0.0.1:0"]?;
    mut b = net::listen_udp["udp", "127.0.0.1:0"]?;
    a.send_to["hello" as slice[u8], b.local_addr[]?]?;

    mut buf: array[u8, 64];
    mut from = net::socket_addr_parse["0.0.0.0:0"]?;
    expr n = b.recv_from[buf[..], addr[from]]?;
    io::print[buf[0 until n] as str, " ", net::socket_addr_equal[from, a.local_addr[]?], "\n"];
    a.close[];
    b.close[];
    return Ok[0];
}
```

```text expect=0
hello true
```

`net::unix_bind[path]?` and `net::unix_connect[path]?` connect processes on one machine.

## Addresses

`net::ip_addr_parse["::1"]?` and `net::socket_addr_parse["10.0.0.1:80"]?` parse numeric
addresses. `net::socket_addr_str[a]?` formats an address. `ip_addr_is_loopback`,
`ipv4_is_private`, and similar functions classify addresses.

## URLs

```sigma run title="Components of a URL"
use[std::io];
use[std::net::url];

func main[] return[i64!_] {
    expr u = url::parse["http://example.com:8080/a%20b?x=1&y=two#top"]?;
    io::print[u.scheme, " ", u.hostname[], " ", u.port[], " ", u.path, " ", u.fragment, "\n"];

    mut memory: array[u8, 64];
    mut q = url::parse_query[u.raw_query, memory[..]]?;
    io::print[q.get["y"], " ", q.count[], "\n"];

    mut buf: array[u8, 64];
    expr n = url::path_unescape[u.path, buf[..]]?;
    io::print[buf[0 until n] as str, "\n"];
    return Ok[0];
}
```

```text expect=0
http example.com 8080 /a%20b top
two 2
/a b
```

`query_escape` and `path_escape` encode a text for use in a URL. `resolve_reference` resolves
a relative URL against a base URL.
