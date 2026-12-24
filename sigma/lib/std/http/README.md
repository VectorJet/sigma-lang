# std::http

std::http is an allocation-free HTTP/1.x layer over std::net. Its main
boundaries follow Go's net/http: a message codec, a pattern router and
connection-serving loop, and a small client. It deliberately does not copy
Go's goroutine-based transport or hide memory ownership.

Parsed messages borrow their text from the input buffer. The method, target,
reason phrase, header names and values, and body remain views into the buffer
passed to the parser or stream reader. Keep that storage alive and unchanged
while any of those views are in use. Writers and the client use caller-owned
buffers; the router accepts caller-owned scratch storage for redirect
locations and Allow values.

## Message codec

std::http::codec (re-exported by std::http) provides:

- HTTP/1.0 and HTTP/1.1 request and response start-line parsing.
- A bounded 64-field Headers collection, case-insensitive lookup,
  replacement and deletion, plus canonical_header_key.
- Strict CRLF and header validation, HTTP/1.1 Host validation, and
  consistent Content-Length handling. Transfer-Encoding is rejected on
  HTTP/1.0 messages.
- Content-Length and Transfer-Encoding: chunked framing. Conflicting
  framing, unsupported transfer codings, malformed chunks, bad chunk
  delimiters, and framing-related trailer fields are rejected.
- Chunked decoding (including in-place decoding for stream reads) and
  chunked response/request writing. Trailer fields are validated but are not
  exposed as a separate trailer collection.
- The standard HTTP status-code constants and status_text.
- Request helpers for path, raw query, cookies, keep-alive and 100-continue;
  response and error/redirect constructors.
- Buffered read_request, read_request_from, and read_response, plus
  write_request_to, write_response_to, and write_response_head_to.
- `std::http::encoding::decode_response_body`, which decodes one already-framed
  `gzip`, `deflate` or `zstd` representation into caller-provided storage;
  `decode_response_body_with` also takes the working memory `br` needs. HTTP `deflate` uses the zlib wrapper. Stacked content
  codings are explicit successive decode steps, in reverse application order.

parse_request and parse_response parse a complete framed message from the
provided bytes. A response with no explicit body framing is only complete at
EOF; read_response handles that close-delimited case by observing stream
EOF. A HEAD response is parsed without consuming a representation body.
write_response_head serializes only the status line and headers, preserving
representation metadata without needing space for the body.

## Server and router

std::http::server exports Mux, mux_new, serve_once, serve_conn and serve
through std::http.

Mux.handle[pattern, handler] registers a handler of type
func[Request] return[Response]. Patterns support an optional method and
host, literal path segments, {name} single-segment wildcards,
{name...} trailing wildcards, and {$} end-of-path matching. GET also
matches HEAD. Request.path_value[name] reads a captured wildcard.
Malformed or conflicting patterns are rejected by handle with false.

Dispatch performs clean-path and subtree-trailing-slash redirects, returns
404 for no match, and builds a 405 response with an Allow header when the
path matches another method. The router's scratch buffer must remain alive
until the returned response has been serialized:

~~~sigma
use[std::http];
use[std::net];

func hello[request: http::Request] return[http::Response] {
    return http::response_new[200, request.path_value["name"]];
}

mut mux = http::mux_new[];
eval mux.handle["GET /hello/{name}", hello];

mut listener = net::listen_tcp["tcp", ":8080"]?;
mut input: array[u8, 16384];
mut output: array[u8, 16384];
eval http::serve[addr[listener], addr[mux], input[..], output[..],
                 0 - 1, 30000]?;
~~~

serve_once accepts one connection and serves one request before closing it.
serve_conn handles a persistent connection, including keep-alive,
pipelined requests, HEAD, 100-continue, malformed-request responses and
header-size errors. serve accepts and serves connections sequentially;
max_conns < 0 means continue accepting, otherwise it returns after that
many accepted connections. idle_timeout_ms == 0 disables the per-read idle
timeout. The server is synchronous and sequential; there is no goroutine,
thread-pool or async-runtime integration yet.

## Client

std::http::client exports Client, client_new, client_new_with_roots, and the
package-level get, head, post, do and do_stream helpers. A Client has an overall
timeout_ms, a max_redirects limit, a user_agent, and an optional PEM trust
bundle for HTTPS. `client_new[]` uses the system CA bundle;
`client_new_with_roots[pem]` uses only the supplied trust anchors. do accepts
a prepared Request; get, head, and post build the corresponding request. The
returned Response borrows the caller's response buffer.

The client supports plain http:// and https:// URLs. HTTPS uses the blocking
TLS 1.3 client (AES-128-GCM-SHA256, X25519) with certificate path and hostname
validation. It opens a fresh connection for each hop and sends
Connection: close; there is no connection pool. It follows 301, 302, 303,
307 and 308 redirects, applies the common method/body rewrite rules, and
drops sensitive headers when a redirect changes host.

### Streaming responses

`Client.do_stream` and the package-level `do_stream` send one request and
deliver response-body bytes to a callback as they arrive. The callback has the
shape `func[i64, slice[u8]] return[bool]`: its first argument is an opaque
caller context and returning false stops reading. The caller supplies a small
scratch buffer for the response head; the body is never accumulated there.
Content-Length, close-delimited and HTTP/1.1 chunked response bodies are
supported. Chunk framing is decoded before bytes reach the callback. Chunk
trailers are consumed but not retained. Streaming requests do not follow
redirects, because callback side effects cannot safely be replayed.

`std::http::sse` provides an incremental Server-Sent Events parser. Its
`Parser.feed` accepts arbitrary byte boundaries, handles CR, LF and CRLF line
endings, joins multiple `data:` fields with LF, and dispatches an event on a
blank line. The caller owns the bounded line and event-data buffers. The
parser's `stream_callback` adapter can be passed to `do_stream` with the
parser address as callback context.

For example, the event parser can sit directly on the streaming client path:

~~~sigma
use[std::http];
use[std::http::sse];

// `line_buf`, `event_buf`, and `parser` are caller-owned and remain alive.
mut parser = sse::parser_new[line_buf[..], event_buf[..], context, on_event];
// Pass the parser address as do_stream's callback context and
// sse::stream_callback as its callback. Each event arrives incrementally.
~~~

Example:

~~~sigma
use[std::http];

mut write_buf: array[u8, 4096];
mut read_buf: array[u8, 65536];
expr response = http::get["http://127.0.0.1:8080/", write_buf[..],
                          read_buf[..]]?;
~~~

The timeout is applied to connection attempts and to socket reads/writes
after name resolution. DNS resolution itself may take its own configured
resolver timeout before the HTTP client's remaining deadline is applied.

## Limits and next layers

- The ordinary `Do` path still buffers complete messages in caller-provided
  storage. `do_stream` is the incremental response-body path; request bodies
  are still supplied as one in-memory value.
- `do_stream` does not follow redirects, and the callback must handle partial
  UTF-8 sequences if it decodes text directly from byte chunks. SSE's parser
  is byte-oriented and dispatches complete event data as a UTF-8 string.
- Content-Encoding decoding is opt-in through `std::http::encoding`; the
  client does not add Accept-Encoding or transparently rewrite Response.body.
- Headers are limited to 64 fields. Request path parameters are bounded.
- Chunk trailers are validated and discarded rather than retained.
- TLS is limited to TLS 1.3 with AES-128-GCM-SHA256 and X25519; there is no
  TLS 1.2 fallback, ALPN, HTTP/2, HTTP/3, 0-RTT, client certificates or
  certificate compression.
- No connection pooling, cookie jar, multipart/form handling, proxy
  transport, custom RoundTripper, or concurrent server dispatch yet.
- The client is intentionally small: Get, Head, Post, Do and DoStream exist,
  but it is not a drop-in implementation of Go's complete net/http.Client.

The next architectural step is to connect HTTP's buffered connection layer
to Sigma's planned descriptor/readiness and multicore model without weakening
the explicit ownership of request, response and scratch buffers.

## References

The design is informed by go/src/net/http (notably client.go,
transfer.go, pattern.go, server.go, and status.go) and the std::net APIs in
rust/library/std/src/net. The implementation is a bounded first-party
Sigma design, not a line-for-line port of either library.
