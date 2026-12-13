# net

`std::net` follows Rust's `std::net` shape, with the socket plumbing written
against musl's syscall wrappers (`socket`, `bind`, `connect`, `listen`,
`accept4`-style close-on-exec, `sendto`, `recvfrom`, `getsockname`,
`getpeername`, `setsockopt`, `fcntl`).

```
address   Ipv4Addr, Ipv6Addr, IpAddr, SocketAddr, SocketAddrV4, SocketAddrV6
          parse / write / str for all of them; legacy inet + ipv4
socket    raw syscall API (kept), sockaddr packing, typed bind/connect/
          accept/local_addr/peer_addr/send_to/recv_from, socket options
tcp       TcpStream, TcpListener
unix      UnixStream, UnixListener (pathname and abstract-namespace sockets)
udp       UdpSocket
tls       TLS 1.3 client stream (TLS_AES_128_GCM_SHA256, X25519)
async     AsyncStream, absolute deadlines, read_exact / write_all, datagram I/O
resolve   /etc/hosts, /etc/resolv.conf, and a DNS stub client
          (lookup_host, to_socket_addrs)
```

Example:

```sigma
use[std::net];

mut addrs = net::to_socket_addrs["example.com:443"]?;
mut addr = addrs.get[0];
mut listener = net::tcp_bind[addr]?;
mut stream = listener.accept[]?;
mut peer = stream.peer_addr[]?;
mut buf: array[u8, 4096];
expr n = stream.read[buf[..]]?;
```

## Scope

- IPv4 and IPv6 addresses; RFC 5952 IPv6 printing (longest zero run, and
  `::ffff:a.b.c.d` for IPv4-mapped addresses) and RFC 4291 parsing, including
  embedded IPv4 and `%scope` in `SocketAddrV6` text.
- `TcpStream` / `TcpListener` / `UdpSocket` own their descriptor; `close`
  consumes the value. Reads and writes reuse `std::fs::file`, so errors are
  `fs::error::IOError`. TCP streams expose `peek`; UDP sockets expose
  `peek` / `peek_from`, and preserve zero-length datagrams through the raw
  `sendto` / `recvfrom` path (including zero-capacity receives).
- `unix_bind[path]` / `unix_connect[path]` provide pathname Unix-domain stream
  sockets. Paths are limited to 107 bytes and cannot contain NUL.
- `unix_bind_abstract[name]` / `unix_connect_abstract[name]` /
  `unix_connect_abstract_deadline[rt, name, deadline]` use the Linux abstract
  namespace. The name is passed without the leading NUL, is 1..107 bytes and
  may contain NUL bytes; the address length covers exactly the name, so
  `"a\0b"` and `"a"` are different names. Nothing is created in the
  filesystem, and the name is free again once its last socket closes.
- `unix_pair[]` is `socketpair(2)`. `UnixStream.peer_cred[]` returns the
  peer's `UnixCred` (pid, uid, gid) from `SO_PEERCRED`.
- `UnixStream.send_fds[buf, fds]` / `recv_fds[buf, fds]` (and `_deadline`
  forms on a runtime) pass up to 64 descriptors per call with `SCM_RIGHTS`.
  At least one payload byte is required. Received descriptors are
  close-on-exec and owned by the caller; `RecvFds.truncated` reports that
  some were dropped, and any beyond `fds.len` are closed rather than leaked.
- All three wrappers contain the shared `SocketFd` owner. `try_clone[]`
  duplicates the descriptor with close-on-exec while retaining the same
  underlying socket; closing one handle does not invalidate the others.
- `tcp_connect_timeout[address, milliseconds]` creates a nonblocking socket,
  waits against a monotonic deadline with `ppoll`, checks `SO_ERROR` after
  readiness, and restores blocking mode before returning. A zero or negative
  timeout is `InvalidInput`; expiry is `Timeout`.
- `set_nodelay`, `set_ttl`, `set_nonblocking`, `set_broadcast`, `shutdown`.
- TCP streams and UDP sockets expose `set_read_timeout[ms]` and
  `set_write_timeout[ms]`; TCP listeners expose `set_accept_timeout[ms]`.
  Zero disables the timeout. TCP streams also expose `set_keepalive[bool]`.
- `tls_connect_on[rt, hostname, port, deadline_ns]` and
  `tls_connect_with_roots_on[rt, hostname, port, deadline_ns, pem]` run the
  TCP connect and the whole handshake through a runtime: a task parks on each
  record instead of blocking its thread. One absolute deadline covers connect
  plus handshake (`TlsError.Timeout`); a cancel request gives
  `TlsError.Canceled`. DNS lookups inside the connect also go through the
  runtime (see below); only `/etc/hosts` and `resolv.conf` are read
  synchronously.
- `lookup_host_on[rt, host, port, deadline]`, `to_socket_addrs_on` and
  `resolve_addrs_on` run the DNS stub's UDP exchanges and TCP fallback
  through a runtime under one absolute deadline, each exchange also capped by
  the resolv.conf timeout; a cancel gives `ResolveError.Canceled`. The
  blocking forms drive the same code through a local threaded runtime.
- `tls_connect[hostname, port, timeout_ms]` establishes a TLS 1.3 client
  connection, validates the peer's certificate chain against the platform CA
  bundle, checks DNS identity and exchanges authenticated application data.
  `tls_connect_with_roots[hostname, port, timeout_ms, pem]` uses only the
  caller-supplied PEM trust bundle, which is useful for private PKI and tests.
  The initial profile is TLS 1.3 / AES-128-GCM-SHA256 / X25519; it supports
  RSA-PSS, ECDSA P-256/P-384 and Ed25519 CertificateVerify signatures. It does
  not downgrade to TLS 1.2. HelloRetryRequest, PSK/0-RTT, client certificates,
  ALPN and certificate compression are not implemented yet.
- TLS streams authenticate records before releasing plaintext, maintain
  independent read/write sequence numbers, process KeyUpdate and NewSessionTicket,
  and treat TCP EOF without `close_notify` as truncation.
- `AsyncStream` is the common TCP/TLS/Unix-stream contract. `read_deadline` and
  `write_deadline` take an absolute monotonic deadline in nanoseconds (0 means
  no deadline); `deadline_after_ms` converts a relative timeout. The shared
  `read_exact` / `write_all` helpers retain one deadline over short operations.
- Async socket I/O uses per-call nonblocking recv/send, retries `EINTR` and
  `EAGAIN` after readiness, and never changes the descriptor's `O_NONBLOCK`
  flag. The task, thread and pool runtimes implement deadline-aware readiness;
  task/pool waits use their existing epoll + timer pollers.
- Each async operation pins a duplicate descriptor lease and shared lifetime
  state. Closing the final stream/listener owner marks the state closed and
  shuts down the socket. Readiness waits use bounded internal slices so they
  also observe close for listening sockets, whose shutdown need not wake a
  duplicated descriptor's poll wait. Pending operations return
  `IOError.Canceled`. One read and one write can proceed independently;
  same-direction operations serialize across cloned descriptors. The lease
  prevents a closed descriptor number from being reused underneath a wait.
- `TcpListener.accept_on[rt]` / `accept_deadline_on[rt, deadline]` and the
  corresponding Unix listener methods suspend through the shared runtime;
  `tcp_connect_on` and `tcp_connect_deadline_on` do the same for connect.
  Readiness is never treated as connect success: `SO_ERROR` is checked.
- `lookup_host[host, port]` / `to_socket_addrs["host:port"]` resolve in musl's
  order: a numeric literal, then `/etc/hosts` (case-insensitive, `#` comments),
  then the DNS stub. `to_socket_addrs` accepts `a.b.c.d:port` and
  `[ipv6]:port`.
- `resolv.conf` supplies up to three nameservers plus `timeout`, `attempts`
  and `ndots`; without one the default is `127.0.0.1:53`. The DNS client
  issues A and AAAA queries, follows CNAMEs to depth 4, checks the transaction
  ID, echoed question and response source, and retries with DNS-over-TCP when
  a UDP reply is truncated. Each UDP/TCP exchange uses the configured timeout.
- Not implemented: search domains / `ndots`-driven suffixing, `getaddrinfo`
  flags and sorting (RFC 6724), SRV/MX/PTR records, `ToSocketAddrs` for
  arbitrary iterators.

## Async UDP

- `UdpSocket.recv_from_deadline` / `peek_from_deadline` / `recv_deadline` /
  `send_to_deadline` / `send_deadline` take a runtime and an absolute
  deadline; `recv_from_on` / `send_to_on` / `recv_on` / `send_on` are the
  no-deadline forms. They use the same lease + per-direction lock + per-call
  `MSG_DONTWAIT` machinery as streams, so spurious or stolen readiness just
  retries, `O_NONBLOCK` is never touched, and a final-owner close cancels a
  pending wait.
- Datagram semantics differ from streams: a zero-length datagram is `Ok[0]`,
  never EOF, and a send is all-or-nothing (no short writes). `ENOBUFS` is
  treated as transient and retried after writability.

## Concurrent close and descriptor reuse

`SocketFd.close` (and `UnixStream.close`) are `isolated`, so another thread
may close a socket while an operation waits on it. The waiting operation
holds a dup'd lease descriptor, so the freed fd number can be reused at once
without redirecting the wait; it returns `IOError.Canceled`. Closing a handle
before an operation has taken its lease is a use-after-close of that handle,
not a race the API resolves. `tests/integration/libsig/io_net_close_stress.sig`
exercises both the task runtime and a real second thread.

## Task stacks

TLS record scratch (~33 KiB per direction), the handshake buffers and x509's
policy tree are heap-allocated, and the TCP dial runs outside the handshake
frame, because async TLS runs on task stacks. Hosted task frames are 256 KiB
anonymous mappings (lazily committed); certificate verification with RSA,
ECDSA or SCTs needs more than the former 64 KiB on amd64.

## Current limitations

- `AsyncStream` is a stream contract; listener accept and connect remain
  protocol-specific operations.

## Cancellation tokens

Every runtime-taking operation above also honours an `io::CancelToken`:
wrap the runtime with `io::cancelable[rt, tok]` and pass the wrapper.
Firing the token (`tok.cancel[]`, from any unit or thread) ends every wait
made through it with `Canceled` within ~10 ms, across sockets, TLS, DNS,
sleeps and cancelable sync waits. See `std/io/cancel.sig`.

## Unsafe boundary

`net/address` and the tcp/udp API are safe code. `net/socket` alone crosses
the kernel boundary: it bitcasts local sockaddr buffers to the syscall's
integer address, and its `pack_addr`/`unpack_addr` document the byte layout.
No new public `@unsafe func` is introduced; those syscall helpers are safe
functions with unsafe blocks inside, like `std::fs` and `std::io`.
