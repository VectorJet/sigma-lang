/*
 * std/http/client — Go's http.Client for http:// and https:// URLs
 * (go/src/net/http/client.go): Get, Head, Post, Do, redirects and an
 * overall timeout. Allocation-free: the caller supplies the request
 * scratch buffer and the response buffer; the Response returned views the
 * response buffer.
 *
 *   mut wbuf: array[u8, 4096];
 *   mut rbuf: array[u8, 65536];
 *   expr r = http::get["http://example.com/", wbuf[..], rbuf[..]]?;
 *   r.status, r.headers.get["Content-Type"], r.body
 *
 * Each request uses a fresh connection with "Connection: close" (no
 * pooling). HTTPS_PROXY, HTTP_PROXY and NO_PROXY are honoured (std::http::proxy). HTTPS uses the blocking TLS 1.3 client; client_new_with_roots
 * selects a caller-supplied PEM trust bundle instead of system roots.
 * Redirects (301, 302, 303, 307, 308) are followed up to max_redirects,
 * with Go's method rewriting; Authorization and Cookie headers are dropped
 * when a redirect changes host.
 */

mode[functional];

use[std::core::strings];
use[std::core::errors];
use[std::time::clock];
use[std::net::tcp];
use[std::net::url];
use[std::net::ipnet];
use[std::net::dial];
use[std::net::tls];
use[std::net::async];
use[std::io::concurrency];
use[std::io::threaded];
use[std::fs::error];
use[std::io::reader];
use[std::platform::syscall::errno];
use[std::http::codec];
use[std::http::proxy];

// A reader plus any bytes read past the HTTP header terminator. Streaming
// responses keep those bytes instead of losing the first body fragment.
store StreamHead {
    response: codec::Response;
    body_at:  i64;
    buffered: i64;
}

store StreamInput {
    source:       reader::reader;
    first:        slice[u8];
    mut first_at: i64;

    op read_some[self: noescape ptr[StreamInput], dst: mut slice[u8]] return[i64!errors::CoreError] {
        if[dst.len == 0] { return Ok[0]; };
        expr left = (self.first.len as i64) - self.first_at;
        if[left > 0] {
            mut take = dst.len as i64;
            if[take > left] { set take = left; };
            over[i = 0 until (take as u64)] {
                set dst[i] = self.first[(self.first_at + (i as i64)) as u64];
            };
            set self.first_at += take;
            return Ok[take];
        };
        @unsafe {
            return self.source.read_some[bitcast[addr[dst[0]], i64], dst.len as i64];
        };
    }
}

private func stream_core_error[e: errors::CoreError] return[codec::HttpError] {
    if[e == errors::CoreError.Busy] { return codec::HttpError.Timeout; };
    if[e == errors::CoreError.EndOfStream] { return codec::HttpError.Incomplete; };
    return codec::HttpError.Io;
}

private func read_stream_head[
    source: reader::reader,
    buf: mut slice[u8],
] return[StreamHead!codec::HttpError] {
    mut used: i64 = 0;
    limit {
        if[used >= 4] {
            expr wire = buf[0 until (used as u64)] as str;
            expr end  = strings::find[wire, "\r\n\r\n"];
            if[end >= 0] {
                expr head_len  = end + 4;
                expr head_wire = buf[0 until (head_len as u64)] as str;
                match codec::parse_response_for[head_wire, true, true] {
                    Ok[response] => {
                        return Ok[StreamHead[
                            response = response,
                            body_at = head_len,
                            buffered = used,
                        ]];
                    },
                    Err[e] => { return Err[codec::HttpError.InvalidResponse]; },
                };
            };
        };
        if[used >= (buf.len as i64)] {
            return Err[codec::HttpError.MessageTooLarge];
        };
        @unsafe {
            match source.read_some[bitcast[addr[buf[used]], i64], (buf.len as i64) - used] {
                Ok[n] => {
                    if[n == 0] { return Err[codec::HttpError.Incomplete]; };
                    set used += n;
                },
                Err[e] => { return Err[stream_core_error[e]]; },
            };
        };
    };
}

private func stream_emit[
    callback_context: i64,
    callback: func[i64, slice[u8]] return[bool],
    bytes: slice[u8],
] return[bool] {
    if[bytes.len == 0] { return true; };
    return callback[callback_context, bytes];
}

private func stream_exact[
    input: noescape ptr[StreamInput],
    count: i64,
    callback_context: i64,
    callback: func[i64, slice[u8]] return[bool],
] return[bool!codec::HttpError] {
    mut scratch: array[u8, 4096];
    mut left = count;
    limit[left > 0] {
        mut take = left;
        if[take > (scratch.len as i64)] { set take = scratch.len as i64; };
        match input.read_some[scratch[0 until (take as u64)]] {
            Ok[n] => {
                if[n == 0] { return Err[codec::HttpError.Incomplete]; };
                if[!stream_emit[callback_context, callback, scratch[0 until (n as u64)]]] {
                    return Ok[false];
                };
                set left -= n;
            },
            Err[e] => { return Err[stream_core_error[e]]; },
        };
    };
    return Ok[true];
}

private func stream_until_eof[
    input: noescape ptr[StreamInput],
    callback_context: i64,
    callback: func[i64, slice[u8]] return[bool],
] return[bool!codec::HttpError] {
    mut scratch: array[u8, 4096];
    limit {
        match input.read_some[scratch[..]] {
            Ok[n] => {
                if[n == 0] { return Ok[true]; };
                if[!stream_emit[callback_context, callback, scratch[0 until (n as u64)]]] {
                    return Ok[false];
                };
            },
            Err[e] => { return Err[stream_core_error[e]]; },
        };
    };
}

private func stream_read_line[
    input: noescape ptr[StreamInput],
    line: mut slice[u8],
] return[i64!codec::HttpError] {
    mut used: i64 = 0;
    mut one: array[u8, 1];
    limit {
        match input.read_some[one[..]] {
            Ok[n] => {
                if[n == 0] { return Err[codec::HttpError.Incomplete]; };
                if[one[0] == 10] {
                    if[used == 0 || line[used - 1] != 13] {
                        return Err[codec::HttpError.InvalidResponse];
                    };
                    set used -= 1;
                    return Ok[used];
                };
                if[used >= (line.len as i64)] { return Err[codec::HttpError.InvalidResponse]; };
                set line[used] = one[0];
                set used += 1;
            },
            Err[e] => { return Err[stream_core_error[e]]; },
        };
    };
}

private func stream_chunk_size[line: slice[u8], len: i64] return[i64!codec::HttpError] {
    mut end = len;
    over[i = 0 until (len as u64)] {
        if[line[i] == 59] { set end = i as i64; break; };
    };
    if[end <= 0] { return Err[codec::HttpError.InvalidResponse]; };
    mut value: i64 = 0;
    over[i = 0 until (end as u64)] {
        expr c         = line[i];
        mut digit: i64 = 0 - 1;
        if[c >= 48 && c <= 57] { set digit = (c - 48) as i64; };
        if[c >= 97 && c <= 102] { set digit = (c - 87) as i64; };
        if[c >= 65 && c <= 70] { set digit = (c - 55) as i64; };
        if[digit < 0 || value > (9223372036854775807 >> 4) ||
            (value == (9223372036854775807 >> 4) && digit > 7)] {
            return Err[codec::HttpError.InvalidResponse];
        };
        set value = (value << 4) | digit;
    };
    return Ok[value];
}

private func stream_chunked[
    input: noescape ptr[StreamInput],
    callback_context: i64,
    callback: func[i64, slice[u8]] return[bool],
] return[bool!codec::HttpError] {
    mut line: array[u8, 1024];
    limit {
        expr line_len   = stream_read_line[input, line[..]]?;
        expr chunk_size = stream_chunk_size[line[..], line_len]?;
        if[chunk_size == 0] {
            // Validate and discard trailer fields through the terminating blank line.
            mut trailers: i64 = 0;
            limit {
                expr n = stream_read_line[input, line[..]]?;
                if[n == 0] { return Ok[true]; };
                set trailers += 1;
                if[trailers > 64] { return Err[codec::HttpError.InvalidResponse]; };
                expr field = line[0 until (n as u64)] as str;
                expr colon = strings::find_byte[field, 58];
                if[colon <= 0] { return Err[codec::HttpError.InvalidResponse]; };
                mut value_at  = colon + 1;
                mut value_end = n;
                limit[value_at < value_end && (line[value_at] == 32 || line[value_at] == 9)][value_at += 1] {};
                limit[value_end > value_at && (line[value_end - 1] == 32 || line[value_end - 1] == 9)] {
                    set value_end -= 1;
                };
                mut check = codec::headers_new[];
                if[!check.add[field[0 until (colon as u64)], line[value_at until (value_end as u64)] as str]] {
                    return Err[codec::HttpError.InvalidResponse];
                };
                expr name = field[0 until (colon as u64)];
                if[strings::equal_fold[name, "Content-Length"] ||
                    strings::equal_fold[name, "Transfer-Encoding"] ||
                    strings::equal_fold[name, "Trailer"]] {
                    return Err[codec::HttpError.InvalidResponse];
                };
            };
        };
        expr continued = stream_exact[input, chunk_size, callback_context, callback]?;
        if[!continued] { return Ok[false]; };
        mut crlf: array[u8, 2];
        mut got: i64 = 0;
        limit[got < 2] {
            match input.read_some[crlf[got until 2]] {
                Ok[n] => {
                    if[n == 0] { return Err[codec::HttpError.Incomplete]; };
                    set got += n;
                },
                Err[e] => { return Err[stream_core_error[e]]; },
            };
        };
        if[crlf[0] != 13 || crlf[1] != 10] {
            return Err[codec::HttpError.InvalidResponse];
        };
    };
}

private func pump_stream_body[
    source: reader::reader,
    head: StreamHead,
    input_buf: mut slice[u8],
    callback_context: i64,
    callback: func[i64, slice[u8]] return[bool],
] return[codec::Response!codec::HttpError] {
    mut input = StreamInput[
        source = source,
        first = input_buf[(head.body_at as u64) until (head.buffered as u64)],
        first_at = 0,
    ];
    expr input_ptr = addr[input];
    if[(head.response.status >= 100 && head.response.status < 200) ||
        head.response.status == 204 || head.response.status == 205 || head.response.status == 304] {
        return Ok[head.response];
    };
    if[head.response.headers.has_token["Transfer-Encoding", "chunked"]] {
        match stream_chunked[input_ptr, callback_context, callback] {
            Ok[continued] => { return Ok[head.response]; },
            Err[e] => { return Err[e]; },
        };
    };
    if[head.response.headers.has["Content-Length"]] {
        match strings::parse_i64[head.response.headers.get["Content-Length"]] {
            Ok[count] => {
                if[count < 0] { return Err[codec::HttpError.InvalidResponse]; };
                match stream_exact[input_ptr, count, callback_context, callback] {
                    Ok[continued] => { return Ok[head.response]; },
                    Err[e] => { return Err[e]; },
                };
            },
            Err[e] => { return Err[codec::HttpError.InvalidResponse]; },
        };
    };
    match stream_until_eof[input_ptr, callback_context, callback] {
        Ok[continued] => { return Ok[head.response]; },
        Err[e] => { return Err[e]; },
    };
}

store Client {
    // whole request including redirects; 0 means no timeout (Go's Timeout)
    timeout_ms: i64;
    // Go's default policy stops after 10
    max_redirects: i64;
    user_agent:    str;
    // Empty uses the system CA bundle; otherwise caller-supplied PEM roots.
    tls_roots: str;

    op get[
        self: Client,
        target_url: str,
        wbuf: mut slice[u8],
        rbuf: mut slice[u8],
    ] return[codec::Response!codec::HttpError from rbuf] {
        return self.do[codec::request_new["GET"], target_url, wbuf, rbuf];
    }

    op head[
        self: Client,
        target_url: str,
        wbuf: mut slice[u8],
        rbuf: mut slice[u8],
    ] return[codec::Response!codec::HttpError from rbuf] {
        return self.do[codec::request_new["HEAD"], target_url, wbuf, rbuf];
    }

    op post[
        self: Client,
        target_url: str,
        content_type: str,
        body: str,
        wbuf: mut slice[u8],
        rbuf: mut slice[u8],
    ] return[codec::Response!codec::HttpError from rbuf] {
        mut req      = codec::request_new["POST"];
        set req.body = body;
        req.headers.replace["Content-Type", content_type];
        return self.do[req, target_url, wbuf, rbuf];
    }

    // Send request (method, headers, body; its target is ignored) to
    // target_url, following redirects (Go's Client.Do).
    op do[
        self: Client,
        request: codec::Request,
        target_url: str,
        wbuf: mut slice[u8],
        rbuf: mut slice[u8],
    ] return[codec::Response!codec::HttpError from rbuf] {
        mut deadline: i64 = 0;
        if[self.timeout_ms > 0] {
            set deadline = clock::clock[] + self.timeout_ms;
        };
        mut url_store: array[u8, 2048];
        mut next_url: array[u8, 2048];
        mut path_buf: array[u8, 2048];
        mut cur: str       = target_url;
        mut req            = request;
        mut redirects: i64 = 0;
        limit {
            mut u = url::url_empty[];
            match url::parse[cur] {
                Ok[parsed] => { set u = parsed; },
                Err[e] => { return Err[codec::HttpError.InvalidUrl]; },
            };
            expr resp     = send_once[self, req, u, deadline, wbuf, rbuf]?;
            expr st       = resp.status;
            expr location = resp.headers.get["Location"];
            if[!(st == 301 || st == 302 || st == 303 || st == 307 || st == 308) || location.len == 0] {
                return Ok[resp];
            };
            if[redirects >= self.max_redirects] {
                if[self.max_redirects == 0] {
                    return Ok[resp]; // redirects disabled: hand back the 3xx
                };
                return Err[codec::HttpError.TooManyRedirects];
            };
            set redirects += 1;
            // resolve Location against the current URL, into next_url
            // nit:ignore[large-copy-in-loop] the fallback when Location is relative
            mut ref = u;
            match url::parse[location] {
                Ok[parsed] => { set ref = parsed; },
                Err[e] => { return Err[codec::HttpError.InvalidResponse]; },
            };
            mut n: i64 = 0;
            match url::resolve_reference[u, ref, path_buf[..]] {
                Ok[resolved] => {
                    match resolved.write[next_url[..]] {
                        Ok[k] => { set n = k; },
                        Err[e] => { return Err[codec::HttpError.BufferTooSmall]; },
                    };
                },
                Err[e] => { return Err[codec::HttpError.BufferTooSmall]; },
            };
            // Go's redirectBehavior
            if[st == 301 || st == 302 || st == 303] {
                if[!strings::equal[req.method, "GET"] && !strings::equal[req.method, "HEAD"]] {
                    set req.method = "GET";
                };
                set req.body = "";
                req.headers.del["Content-Length"];
                req.headers.del["Content-Type"];
                req.headers.del["Transfer-Encoding"];
            };
            /*
             * Parse and compare while both URL buffers are still intact.
             * On later hops u.host may view url_store; overwriting that
             * buffer before comparing would make old_host alias the new host
             * and leak credentials across a cross-origin redirect.
             */
            mut next = url::url_empty[];
            match url::parse[next_url[0 until (n as u64)] as str] {
                Ok[parsed] => { set next = parsed; },
                Err[e] => { return Err[codec::HttpError.InvalidResponse]; },
            };
            if[!strings::equal_fold[next.host, u.host]] {
                req.headers.del["Authorization"];
                req.headers.del["Www-Authenticate"];
                req.headers.del["Cookie"];
                req.headers.del["Cookie2"];
                req.headers.del["Proxy-Authorization"];
            };
            over[i = 0 until (n as u64)] {
                set url_store[i] = next_url[i];
            };
            set cur = url_store[0 until (n as u64)] as str;
        };
    }

    // Send one request and deliver decoded response-body bytes as they arrive.
    // callback returns false to stop the stream early. Redirects are not
    // followed on this path because callback side effects cannot be replayed.
    op do_stream[
        self: Client,
        request: codec::Request,
        target_url: str,
        wbuf: mut slice[u8],
        rbuf: mut slice[u8],
        callback_context: i64,
        callback: func[i64, slice[u8]] return[bool],
    ] return[codec::Response!codec::HttpError from rbuf] {
        return do_stream[self, request, target_url, wbuf, rbuf, callback_context, callback];
    }

    // do_stream with a wait hook (see do_stream_wait)
    op do_stream_wait[
        self: Client,
        request: codec::Request,
        target_url: str,
        wbuf: mut slice[u8],
        rbuf: mut slice[u8],
        callback_context: i64,
        callback: func[i64, slice[u8]] return[bool],
        wait: func[i64, i64] return[bool],
    ] return[codec::Response!codec::HttpError from rbuf] {
        return do_stream_wait[self, request, target_url, wbuf, rbuf, callback_context, callback, wait];
    }
}

func do_stream[
    client: Client,
    request: codec::Request,
    target_url: str,
    wbuf: mut slice[u8],
    rbuf: mut slice[u8],
    callback_context: i64,
    callback: func[i64, slice[u8]] return[bool],
] return[codec::Response!codec::HttpError from rbuf] {
    return stream_core[client, request, target_url, wbuf, rbuf, callback_context, callback, false, no_wait];
}

/*
 * do_stream with a wait hook: before every read of the response that would
 * block on the socket (the head, then each body read with nothing already
 * decrypted), wait[callback_context, fd] runs with the connection's
 * descriptor. It returns true once fd is readable (the read follows), or
 * false to give up: the connection closes and the result is Err[Canceled].
 * This lets a single-threaded caller watch its own input (a terminal, say)
 * alongside the response, as poll on both descriptors, and cancel a request
 * while the server is silent.
 *
 * Before the response (name resolution, connect, TLS handshake, sending the
 * request) the hook runs as wait[callback_context, -1] every HOOK_SLICE_NS:
 * fd -1 means look at the caller's own input without blocking; false
 * cancels the step the same way.
 */
func do_stream_wait[
    client: Client,
    request: codec::Request,
    target_url: str,
    wbuf: mut slice[u8],
    rbuf: mut slice[u8],
    callback_context: i64,
    callback: func[i64, slice[u8]] return[bool],
    wait: func[i64, i64] return[bool],
] return[codec::Response!codec::HttpError from rbuf] {
    return stream_core[client, request, target_url, wbuf, rbuf, callback_context, callback, true, wait];
}

private func no_wait[ctx: i64, fd: i64] return[bool] {
    return true;
}

// a reader that calls the wait hook before a read that would block
store WaitSource {
    inner:        reader::reader;
    fd:           i64;
    tls:          i64; // the TlsStream (plaintext it holds needs no wait), or 0
    ctx:          i64;
    wait:         func[i64, i64] return[bool];
    hooked:       i64; // a HookRuntime for TLS record reads, or 0
    mut canceled: bool;
}

private @unsafe func wait_read_callback[impl: i64, buf: i64, len: i64] return[i64] {
    expr w = bitcast[impl, ptr[WaitSource]];
    if[w.canceled] {
        return 0 - errno::ECANCELED;
    };
    mut held: i64 = 0;
    if[w.tls != 0] {
        set held = bitcast[w.tls, ptr[tls::TlsStream]].buffered[];
    };
    if[held == 0 && !w.wait[w.ctx, w.fd]] {
        set w.canceled = true;
        return 0 - errno::ECANCELED;
    };
    if[w.tls != 0 && w.hooked != 0] {
        // the rest of a record may arrive later than its first byte: read
        // it through the hook too, so a stall mid-record stays cancelable
        // (no deadline: a stream may run long; the hook decides)
        expr rt: concurrency::runtime = bitcast[w.hooked, ptr[HookRuntime]];
        match bitcast[w.tls, ptr[tls::TlsStream]].read_deadline[rt, view[bitcast[buf, ptr[u8]], len], 0] {
            Ok[n] => { return n; },
            Err[e] => {
                if[e == error::IOError.Canceled] {
                    set w.canceled = true;
                    return 0 - errno::ECANCELED;
                };
                if[e == error::IOError.UnexpectedEof] { return 0 - errno::EIO; };
                return 0 - errno::EIO;
            },
        };
    };
    return w.inner.read_fn[w.inner.impl, buf, len];
}

/*
 * The wait hook as a runtime, for the steps before the response: name
 * resolution, the TCP connect, the TLS handshake and the request write all
 * take a runtime, so through this one they wait in HOOK_SLICE_NS slices and
 * run wait[ctx, -1] (look, never block) between them. A hook that says stop
 * cancels the step, which ends as Canceled.
 */
const HOOK_SLICE_NS: i64 = 50000000;

store HookState {
    ctx: i64;
    // the caller's hook, which runs on this thread only: called from the
    // runtime's isolated ops, so stored with that level (bitcast)
    wait:         isolated func[i64, i64] return[bool];
    mut canceled: bool;
}

private isolated @unsafe func hook_stopped[state: i64] return[bool] {
    expr h = bitcast[state, ptr[HookState]];
    if[h.canceled] { return true; };
    if[!h.wait[h.ctx, 0 - 1]] { set h.canceled = true; };
    return h.canceled;
}

private isolated func hook_slice_end[deadline: i64] return[i64] {
    expr s = concurrency::now_ns[] + HOOK_SLICE_NS;
    if[deadline != 0 && deadline < s] { return deadline; };
    return s;
}

store[concurrency::runtime] HookRuntime {
    private inner:     concurrency::handle;
    private mut state: i64; // the HookState

    isolated op reserve[self: HookRuntime, size: i64] return[i64] {
        return self.inner.runtime[].reserve[size];
    }

    isolated op slot[self: HookRuntime, fr: i64] return[i64] {
        return self.inner.runtime[].slot[fr];
    }

    isolated op launch[self: HookRuntime, fr: i64, code: rawptr, env: rawptr] return[bool] {
        return self.inner.runtime[].launch[fr, code, env];
    }

    isolated op await[self: HookRuntime, fr: i64] {
        self.inner.runtime[].await[fr];
    }

    isolated op request_cancel[self: HookRuntime, fr: i64] {
        self.inner.runtime[].request_cancel[fr];
    }

    isolated op release[self: HookRuntime, fr: i64] {
        self.inner.runtime[].release[fr];
    }

    isolated op cancel_requested[self: HookRuntime] return[bool] {
        @unsafe { if[hook_stopped[self.state]] { return true; }; };
        return self.inner.runtime[].cancel_requested[];
    }

    isolated op yield_now[self: HookRuntime] {
        self.inner.runtime[].yield_now[];
    }

    isolated op read[self: HookRuntime, fd: i64, buf: i64, len: i64] return[i64] {
        if[self.wait_fd_until[fd, 1, 0] != concurrency::FD_READY] { return 0 - concurrency::ECANCELED; };
        return self.inner.runtime[].read[fd, buf, len];
    }

    isolated op write[self: HookRuntime, fd: i64, buf: i64, len: i64] return[i64] {
        if[self.wait_fd_until[fd, 4, 0] != concurrency::FD_READY] { return 0 - concurrency::ECANCELED; };
        return self.inner.runtime[].write[fd, buf, len];
    }

    isolated op wait_fd[self: HookRuntime, fd: i64, ev: i64] return[bool] {
        return self.wait_fd_until[fd, ev, 0] == concurrency::FD_READY;
    }

    isolated op wait_fd_until[self: HookRuntime, fd: i64, ev: i64, deadline: i64] return[i64] {
        limit {
            @unsafe { if[hook_stopped[self.state]] { return concurrency::FD_CANCELED; }; };
            expr r = self.inner.runtime[].wait_fd_until[fd, ev, hook_slice_end[deadline]];
            if[r != concurrency::FD_TIMEOUT] { return r; };
            if[deadline != 0 && concurrency::now_ns[] >= deadline] { return concurrency::FD_TIMEOUT; };
        };
        return concurrency::FD_CANCELED;
    }

    isolated op sleep[self: HookRuntime, ns: i64] {
        if[ns <= 0] { return; };
        expr until = concurrency::now_ns[] + ns;
        limit {
            if[self.cancel_requested[]] { return; };
            expr left = until - concurrency::now_ns[];
            if[left <= 0] { return; };
            mut step = left;
            if[step > HOOK_SLICE_NS] { set step = HOOK_SLICE_NS; };
            self.inner.runtime[].sleep[step];
        };
    }

    isolated op park[self: HookRuntime, a: i64, v: i64, deadline: i64, cancelable: bool] return[i64] {
        if[!cancelable] { return self.inner.runtime[].park[a, v, deadline, false]; };
        @unsafe { if[hook_stopped[self.state]] { return concurrency::PARK_CANCELED; }; };
        expr r = self.inner.runtime[].park[a, v, hook_slice_end[deadline], true];
        if[r == concurrency::PARK_TIMEOUT] {
            if[deadline != 0 && concurrency::now_ns[] >= deadline] { return concurrency::PARK_TIMEOUT; };
            return concurrency::PARK_WOKEN;
        };
        return r;
    }

    isolated op unpark[self: HookRuntime, a: i64, n: i64] {
        self.inner.runtime[].unpark[a, n];
    }

    isolated op await_until[self: HookRuntime, fr: i64, deadline: i64] return[bool] {
        return self.inner.runtime[].await_until[fr, deadline];
    }
}

// an I/O error from a hooked step as the client's error
private func hooked_io_error[e: error::IOError] return[codec::HttpError] {
    if[e == error::IOError.Canceled] { return codec::HttpError.Canceled; };
    if[e == error::IOError.Timeout] { return codec::HttpError.Timeout; };
    return codec::HttpError.Io;
}

private func hooked_dial_error[e: error::IOError] return[codec::HttpError] {
    if[e == error::IOError.Canceled] { return codec::HttpError.Canceled; };
    if[e == error::IOError.Timeout] { return codec::HttpError.Timeout; };
    return codec::HttpError.ConnectFailed;
}

private func hooked_connect_tls[
    rt: noescape concurrency::runtime,
    hostname: str,
    port: str,
    deadline_ns: i64,
    roots_pem: str,
] return[own tls::TlsStream!codec::HttpError] {
    expr p = proxy::for_host[true, hostname, port];
    if[p.bad] { return Err[codec::HttpError.InvalidUrl]; };
    if[p.host.len > 0] {
        mut hp: array[u8, 300];
        mut request: array[u8, 1024];
        expr k   = tunnel_request[p, hostname, port, hp[..], request[..]]?;
        expr via = tls::Via[host = p.host, port = p.port, request = request[0 until k] as str];
        match tls::tls_connect_via_on[rt, via, hostname, port, deadline_ns, roots_pem] {
            Ok[stream] => { return Ok[stream]; },
            Err[e] => { return Err[tls_http_error[e]]; },
        };
    };
    if[roots_pem.len == 0] {
        match tls::tls_connect_on[rt, hostname, port, deadline_ns] {
            Ok[stream] => { return Ok[stream]; },
            Err[e] => { return Err[tls_http_error[e]]; },
        };
    };
    match tls::tls_connect_with_roots_on[rt, hostname, port, deadline_ns, roots_pem] {
        Ok[stream] => { return Ok[stream]; },
        Err[e] => { return Err[tls_http_error[e]]; },
    };
}

// What the TLS and plain-TCP halves of one streamed exchange share.
store StreamCall {
    deadline:    i64; // clock::clock[] ms, or 0 for no timeout
    left:        i64; // ms left when the dial starts
    deadline_ns: i64; // the same deadline for the runtime, or 0
    use_wait:    bool;
    ctx:         i64;
    callback:    func[i64, slice[u8]] return[bool];
    wait:        func[i64, i64] return[bool];
    hooked:      i64; // the HookRuntime that rt points at
}

// Parse and check a request URL: http or https, with a host.
private func parse_stream_url[target_url: str] return[url::Url!codec::HttpError] {
    mut u = url::url_empty[];
    match url::parse[target_url] {
        Ok[parsed] => { set u = parsed; },
        Err[e] => { return Err[codec::HttpError.InvalidUrl]; },
    };
    if[!strings::equal_fold[u.scheme, "https"] && !strings::equal_fold[u.scheme, "http"]] {
        return Err[codec::HttpError.InvalidUrl];
    };
    if[u.host.len == 0] { return Err[codec::HttpError.InvalidUrl]; };
    return Ok[u];
}

// The request as sent: origin-form target written into target_buf,
// HTTP/1.1, Host, Connection: close and the client's User-Agent.
private func stream_request[
    client: Client,
    request: codec::Request,
    u: url::Url,
    target_buf: mut slice[u8],
] return[codec::Request!codec::HttpError] {
    mut target_len: i64 = 0;
    match u.request_uri_write[target_buf] {
        Ok[n] => { set target_len = n; },
        Err[e] => { return Err[codec::HttpError.BufferTooSmall]; },
    };
    mut req        = request;
    set req.target = target_buf[0 until (target_len as u64)] as str;
    set req.major  = 1;
    set req.minor  = 1;
    req.headers.replace["Host", u.host];
    req.headers.replace["Connection", "close"];
    if[!req.headers.has["User-Agent"] && client.user_agent.len > 0] {
        req.headers.add["User-Agent", client.user_agent];
    };
    return Ok[req];
}

private func encode_request[req: codec::Request, wbuf: mut slice[u8]] return[i64!codec::HttpError] {
    match codec::write_request[req, wbuf] {
        Ok[n] => { return Ok[n]; },
        Err[e] => {
            if[e == codec::WriteError.BufferTooSmall] { return Err[codec::HttpError.BufferTooSmall]; };
            return Err[codec::HttpError.InvalidRequest];
        },
    };
}

// Read the response head and pump the body to the callback. With a wait
// hook, reads go through it; a hook that gave up reports Canceled.
private func stream_response[
    inner: reader::reader,
    fd: i64,
    tls_at: i64,
    hooked_at: i64,
    rbuf: mut slice[u8],
    call: StreamCall,
] return[codec::Response!codec::HttpError] {
    mut source = inner;
    mut ws = WaitSource[
        inner = inner,
        fd = fd,
        tls = tls_at,
        ctx = call.ctx,
        wait = call.wait,
        hooked = hooked_at,
        canceled = false,
    ];
    if[call.use_wait] {
        @unsafe { set source = reader::reader_new[bitcast[addr[ws], i64], wait_read_callback]; };
    };
    match read_stream_head[source, rbuf] {
        Ok[head] => {
            match pump_stream_body[source, head, rbuf, call.ctx, call.callback] {
                Ok[response] => { return Ok[response]; },
                Err[e] => { return Err[canceled_or[ws, e]]; },
            };
        },
        Err[e] => { return Err[canceled_or[ws, e]]; },
    };
}

private func stream_tls[
    rt: noescape concurrency::runtime,
    client: Client,
    hostname: str,
    port: str,
    req: codec::Request,
    wbuf: mut slice[u8],
    rbuf: mut slice[u8],
    call: StreamCall,
] return[codec::Response!codec::HttpError from rbuf] {
    mut secure: tls::TlsStream;
    if[call.use_wait] {
        set secure = hooked_connect_tls[rt, hostname, port, call.deadline_ns, client.tls_roots]?;
    } else {
        set secure = connect_tls[hostname, port, call.left, client.tls_roots]?;
    };
    if[call.deadline != 0] {
        expr tls_left = remaining_ms[call.deadline];
        if[tls_left < 0] { secure.close[]; return Err[codec::HttpError.Timeout]; };
        match secure.set_read_timeout[tls_left] {
            Ok[n] => {},
            Err[e] => { secure.close[]; return Err[codec::HttpError.Io]; },
        };
        match secure.set_write_timeout[tls_left] {
            Ok[n] => {},
            Err[e] => { secure.close[]; return Err[codec::HttpError.Io]; },
        };
    };
    expr request_len = match encode_request[req, wbuf] {
        Ok[n] => n,
        Err[e] => { secure.close[]; return Err[e]; },
    };
    if[call.use_wait] {
        match secure.write_deadline[rt, wbuf[0 until (request_len as u64)], call.deadline_ns] {
            Ok[n] => {},
            Err[e] => { secure.close[]; return Err[hooked_io_error[e]]; },
        };
    } else {
        match secure.write_all[wbuf[0 until (request_len as u64)]] {
            Ok[n] => {},
            Err[e] => { secure.close[]; return Err[tls_http_error[e]]; },
        };
    };
    mut tls_at: i64 = 0;
    @unsafe { set tls_at = bitcast[addr[secure], i64]; };
    match stream_response[secure.as_reader[], secure.raw_fd[], tls_at, call.hooked, rbuf, call] {
        Ok[response] => { secure.close[]; return Ok[response]; },
        Err[e] => { secure.close[]; return Err[e]; },
    };
}

private func stream_tcp[
    rt: noescape concurrency::runtime,
    hostport: str,
    req: codec::Request,
    wbuf: mut slice[u8],
    rbuf: mut slice[u8],
    call: StreamCall,
] return[codec::Response!codec::HttpError from rbuf] {
    mut stream: tcp::TcpStream;
    if[call.use_wait] {
        match dial::dial_tcp_deadline_on[rt, "tcp", hostport, call.deadline_ns] {
            Ok[s] => { set stream = s; },
            Err[e] => { return Err[hooked_dial_error[e]]; },
        };
    } else {
        set stream = connect[hostport, call.left]?;
    };
    if[call.deadline != 0] {
        expr tcp_left = remaining_ms[call.deadline];
        if[tcp_left < 0] { stream.close[]; return Err[codec::HttpError.Timeout]; };
        match stream.set_read_timeout[tcp_left] {
            Ok[n] => {},
            Err[e] => { stream.close[]; return Err[codec::HttpError.Io]; },
        };
        match stream.set_write_timeout[tcp_left] {
            Ok[n] => {},
            Err[e] => { stream.close[]; return Err[codec::HttpError.Io]; },
        };
    };
    if[call.use_wait] {
        expr request_len = match encode_request[req, wbuf] {
            Ok[n] => n,
            Err[e] => { stream.close[]; return Err[e]; },
        };
        match async::write_all[addr[stream], rt, wbuf[0 until (request_len as u64)], call.deadline_ns] {
            Ok[n] => {},
            Err[e] => { stream.close[]; return Err[hooked_io_error[e]]; },
        };
    } else {
        match codec::write_request_to[addr[stream], req, wbuf] {
            Ok[n] => {},
            Err[e] => { stream.close[]; return Err[e]; },
        };
    };
    match stream_response[stream.as_reader[], stream.raw_fd[], 0, 0, rbuf, call] {
        Ok[response] => { stream.close[]; return Ok[response]; },
        Err[e] => { stream.close[]; return Err[e]; },
    };
}

private func stream_core[
    client: Client,
    request: codec::Request,
    target_url: str,
    wbuf: mut slice[u8],
    rbuf: mut slice[u8],
    callback_context: i64,
    callback: func[i64, slice[u8]] return[bool],
    use_wait: bool,
    wait: func[i64, i64] return[bool],
] return[codec::Response!codec::HttpError from rbuf] {
    mut deadline: i64 = 0;
    if[client.timeout_ms > 0] {
        set deadline = clock::clock[] + client.timeout_ms;
    };
    expr u       = parse_stream_url[target_url]?;
    expr use_tls = strings::equal_fold[u.scheme, "https"];
    mut port     = u.port[];
    if[port.len == 0] {
        if[use_tls] { set port = "443"; } else { set port = "80"; };
    };
    mut hostport_buf: array[u8, 300];
    mut hostport_len: i64 = 0;
    match ipnet::join_host_port[u.hostname[], port, hostport_buf[..]] {
        Ok[n] => { set hostport_len = n; },
        Err[e] => { return Err[codec::HttpError.InvalidUrl]; },
    };
    mut target_buf: array[u8, 2048];
    expr req  = stream_request[client, request, u, target_buf[..]]?;
    expr left = remaining_ms[deadline];
    if[left < 0] { return Err[codec::HttpError.Timeout]; };

    // with a wait hook, the steps before the response go through it too
    mut hook_state: HookState;
    @unsafe {
        set hook_state = HookState[
            ctx = callback_context,
            wait = bitcast[wait, isolated func[i64, i64] return[bool]],
            canceled = false,
        ];
    };
    mut blocking = threaded::threaded_new[];
    mut hooked   = HookRuntime[inner = concurrency::handle_of[addr[blocking]], state = 0];
    @unsafe { set hooked.state = bitcast[addr[hook_state], i64]; };
    expr rt: concurrency::runtime = addr[hooked];
    mut deadline_ns: i64          = 0;
    if[left > 0] { set deadline_ns = concurrency::now_ns[] + left * 1000000; };
    mut hooked_at: i64 = 0;
    @unsafe { set hooked_at = bitcast[addr[hooked], i64]; };
    expr call = StreamCall[
        deadline = deadline,
        left = left,
        deadline_ns = deadline_ns,
        use_wait = use_wait,
        ctx = callback_context,
        callback = callback,
        wait = wait,
        hooked = hooked_at,
    ];
    if[use_tls] {
        return stream_tls[rt, client, u.hostname[], port, req, wbuf, rbuf, call];
    };
    expr hostport = hostport_buf[0 until (hostport_len as u64)] as str;
    expr p        = proxy::for_host[false, u.hostname[], port];
    if[p.bad] { return Err[codec::HttpError.InvalidUrl]; };
    if[p.host.len == 0] {
        return stream_tcp[rt, hostport, req, wbuf, rbuf, call];
    };
    mut proxy_buf: array[u8, 300];
    mut absolute: array[u8, 2400];
    mut auth: array[u8, 512];
    mut sent        = req;
    expr n          = absolute_target[hostport, req.target, absolute[..]]?;
    set sent.target = absolute[0 until n] as str;
    if[p.login.len > 0] {
        expr k = proxy::authorization[p.login, auth[..]];
        if[k < 0] { return Err[codec::HttpError.BufferTooSmall]; };
        sent.headers.replace["Proxy-Authorization", auth[0 until k] as str];
    };
    match ipnet::join_host_port[p.host, p.port, proxy_buf[..]] {
        Ok[n] => { return stream_tcp[rt, proxy_buf[0 until n] as str, sent, wbuf, rbuf, call]; },
        Err[e] => { return Err[codec::HttpError.InvalidUrl]; },
    };
}

// the wait hook gave up: that, whatever error the read reported
private func canceled_or[ws: WaitSource, e: codec::HttpError] return[codec::HttpError] {
    if[ws.canceled] {
        return codec::HttpError.Canceled;
    };
    return e;
}

func client_new[] return[Client] {
    return Client[
        timeout_ms = 0,
        max_redirects = 10,
        user_agent = "Sigma-http-client/1.1",
        tls_roots = "",
    ];
}

// Use an explicit PEM trust bundle for HTTPS (for private PKI or testing).
func client_new_with_roots[roots_pem: str] return[Client] {
    return Client[
        timeout_ms = 0,
        max_redirects = 10,
        user_agent = "Sigma-http-client/1.1",
        tls_roots = roots_pem,
    ];
}

// remaining ms before deadline (0: none), or -1 when it has passed
private func remaining_ms[deadline: i64] return[i64] {
    if[deadline == 0] {
        return 0;
    };
    expr left = deadline - clock::clock[];
    if[left <= 0] {
        return 0 - 1;
    };
    return left;
}

// One request/response exchange on a fresh connection.
private func send_once[
    c: Client,
    request: codec::Request,
    u: url::Url,
    deadline: i64,
    wbuf: mut slice[u8],
    rbuf: mut slice[u8],
] return[codec::Response!codec::HttpError from rbuf] {
    expr use_tls = strings::equal_fold[u.scheme, "https"];
    if[!use_tls && !strings::equal_fold[u.scheme, "http"]] {
        return Err[codec::HttpError.InvalidUrl];
    };
    if[u.host.len == 0] {
        return Err[codec::HttpError.InvalidUrl];
    };
    mut port = u.port[];
    if[port.len == 0] {
        if[use_tls] { set port = "443"; } else { set port = "80"; };
    };
    mut hp_buf: array[u8, 300];
    mut hp_n: i64 = 0;
    match ipnet::join_host_port[u.hostname[], port, hp_buf[..]] {
        Ok[k] => { set hp_n = k; },
        Err[e] => { return Err[codec::HttpError.InvalidUrl]; },
    };
    mut target_buf: array[u8, 2048];
    mut target_n: i64 = 0;
    match u.request_uri_write[target_buf[..]] {
        Ok[k] => { set target_n = k; },
        Err[e] => { return Err[codec::HttpError.BufferTooSmall]; },
    };
    mut req        = request;
    set req.target = target_buf[0 until (target_n as u64)] as str;
    set req.major  = 1;
    set req.minor  = 1;
    req.headers.replace["Host", u.host];
    if[!req.headers.has["User-Agent"] && c.user_agent.len > 0] {
        req.headers.add["User-Agent", c.user_agent];
    };
    req.headers.replace["Connection", "close"];

    expr left = remaining_ms[deadline];
    if[left < 0] {
        return Err[codec::HttpError.Timeout];
    };
    expr hostport = hp_buf[0 until (hp_n as u64)] as str;
    if[use_tls] {
        mut secure = connect_tls[u.hostname[], port, left, c.tls_roots]?;
        // The TLS handshake consumes part of the request's overall deadline.
        // Refresh the blocking socket timeouts before HTTP request/response I/O.
        if[deadline != 0] {
            expr tls_left = remaining_ms[deadline];
            if[tls_left < 0] { secure.close[]; return Err[codec::HttpError.Timeout]; };
            match secure.set_read_timeout[tls_left] {
                Ok[n] => {},
                Err[e] => { secure.close[]; return Err[codec::HttpError.Io]; },
            };
            match secure.set_write_timeout[tls_left] {
                Ok[n] => {},
                Err[e] => { secure.close[]; return Err[codec::HttpError.Io]; },
            };
        };
        mut request_len: i64 = 0;
        match codec::write_request[req, wbuf] {
            Ok[n] => { set request_len = n; },
            Err[e] => {
                secure.close[];
                match e {
                    BufferTooSmall => { return Err[codec::HttpError.BufferTooSmall]; },
                    _ => { return Err[codec::HttpError.InvalidRequest]; },
                };
            },
        };
        match secure.write_all[wbuf[0 until (request_len as u64)]] {
            Ok[n] => {},
            Err[e] => { secure.close[]; return Err[tls_http_error[e]]; },
        };
        mut tls_reader = secure.as_reader[];
        match codec::read_response_reader[tls_reader, rbuf, strings::equal[req.method, "HEAD"]] {
            Ok[response] => { secure.close[]; return Ok[response]; },
            Err[e] => { secure.close[]; return Err[e]; },
        };
    };
    expr p = proxy::for_host[false, u.hostname[], port];
    if[p.bad] { return Err[codec::HttpError.InvalidUrl]; };
    mut proxy_buf: array[u8, 300];
    mut absolute: array[u8, 2400];
    mut auth: array[u8, 512];
    mut dial_to = hostport;
    if[p.host.len > 0] {
        match ipnet::join_host_port[p.host, p.port, proxy_buf[..]] {
            Ok[n] => { set dial_to = proxy_buf[0 until n] as str; },
            Err[e] => { return Err[codec::HttpError.InvalidUrl]; },
        };
        expr n         = absolute_target[hostport, req.target, absolute[..]]?;
        set req.target = absolute[0 until n] as str;
        if[p.login.len > 0] {
            expr k = proxy::authorization[p.login, auth[..]];
            if[k < 0] { return Err[codec::HttpError.BufferTooSmall]; };
            req.headers.replace["Proxy-Authorization", auth[0 until k] as str];
        };
    };
    mut stream = connect[dial_to, left]?;
    if[deadline != 0] {
        expr left2 = remaining_ms[deadline];
        if[left2 < 0] {
            stream.close[];
            return Err[codec::HttpError.Timeout];
        };
        match stream.set_read_timeout[left2] {
            Ok[k] => {},
            Err[e] => {
                stream.close[];
                return Err[codec::HttpError.Io];
            },
        };
        match stream.set_write_timeout[left2] {
            Ok[k] => {},
            Err[e] => {
                stream.close[];
                return Err[codec::HttpError.Io];
            },
        };
    };
    match codec::write_request_to[addr[stream], req, wbuf] {
        Ok[k] => {},
        Err[e] => {
            stream.close[];
            return Err[e];
        },
    };
    match codec::read_response[stream, rbuf, strings::equal[req.method, "HEAD"]] {
        Ok[r] => {
            stream.close[];
            return Ok[r];
        },
        Err[e] => {
            stream.close[];
            return Err[e];
        },
    };
}

private func tls_http_error[e: tls::TlsError] return[codec::HttpError] {
    match e {
        tls::TlsError.Timeout => { return codec::HttpError.Timeout; },
        tls::TlsError.Canceled => { return codec::HttpError.Canceled; },
        tls::TlsError.Truncated => { return codec::HttpError.Incomplete; },
        tls::TlsError.ConnectFailed => { return codec::HttpError.ConnectFailed; },
        tls::TlsError.InvalidHost => { return codec::HttpError.InvalidUrl; },
        tls::TlsError.Certificate => { return codec::HttpError.CertificateError; },
        tls::TlsError.CertificateVerify => { return codec::HttpError.CertificateError; },
        tls::TlsError.Finished => { return codec::HttpError.CertificateError; },
        _ => { return codec::HttpError.TlsHandshake; },
    };
}

// the CONNECT request for hostname:port into out; its length
private func tunnel_request[
    p: proxy::Proxy,
    hostname: str,
    port: str,
    hp: mut slice[u8],
    out: mut slice[u8],
] return[i64!codec::HttpError] {
    match ipnet::join_host_port[hostname, port, hp] {
        Ok[n] => {
            expr k = proxy::connect_request[p, hp[0 until n] as str, out];
            if[k < 0] { return Err[codec::HttpError.BufferTooSmall]; };
            return Ok[k];
        },
        Err[e] => { return Err[codec::HttpError.InvalidUrl]; },
    };
}

// A plain-http request through a proxy names the whole URL: write
// "http://" hostport path into out; its length.
private func absolute_target[
    hostport: str,
    path: str,
    out: mut slice[u8],
] return[i64!codec::HttpError] {
    expr scheme = "http://";
    expr total  = (scheme.len + hostport.len + path.len) as i64;
    if[total > (out.len as i64)] { return Err[codec::HttpError.BufferTooSmall]; };
    mut n = 0;
    over[i = 0 until scheme.len] { set out[n] = scheme[i]; set n += 1; };
    over[i = 0 until hostport.len] { set out[n] = hostport[i]; set n += 1; };
    over[i = 0 until path.len] { set out[n] = path[i]; set n += 1; };
    return Ok[n];
}

private func connect_tls[
    hostname: str,
    port: str,
    timeout_ms: i64,
    roots_pem: str,
] return[own tls::TlsStream!codec::HttpError] {
    expr p = proxy::for_host[true, hostname, port];
    if[p.bad] { return Err[codec::HttpError.InvalidUrl]; };
    if[p.host.len > 0] {
        mut hp: array[u8, 300];
        mut request: array[u8, 1024];
        expr k   = tunnel_request[p, hostname, port, hp[..], request[..]]?;
        expr via = tls::Via[host = p.host, port = p.port, request = request[0 until k] as str];
        match tls::tls_connect_via[via, hostname, port, timeout_ms, roots_pem] {
            Ok[stream] => { return Ok[stream]; },
            Err[e] => { return Err[tls_http_error[e]]; },
        };
    };
    if[roots_pem.len == 0] {
        match tls::tls_connect[hostname, port, timeout_ms] {
            Ok[stream] => { return Ok[stream]; },
            Err[e] => { return Err[tls_http_error[e]]; },
        };
    };
    match tls::tls_connect_with_roots[hostname, port, timeout_ms, roots_pem] {
        Ok[stream] => { return Ok[stream]; },
        Err[e] => { return Err[tls_http_error[e]]; },
    };
}

private func connect[hostport: str, timeout_ms: i64] return[own tcp::TcpStream!codec::HttpError] {
    if[timeout_ms > 0] {
        match dial::dial_tcp_timeout["tcp", hostport, timeout_ms] {
            Ok[s] => { return Ok[s]; },
            Err[e] => {
                match e {
                    Timeout => { return Err[codec::HttpError.Timeout]; },
                    _ => { return Err[codec::HttpError.ConnectFailed]; },
                };
            },
        };
    };
    match dial::dial_tcp["tcp", hostport] {
        Ok[s] => { return Ok[s]; },
        Err[e] => { return Err[codec::HttpError.ConnectFailed]; },
    };
}

// Go's http.Get / Head / Post / DefaultClient.Do
func get[target_url: str, wbuf: mut slice[u8], rbuf: mut slice[u8]] return[codec::Response!codec::HttpError from rbuf] {
    return client_new[].get[target_url, wbuf, rbuf];
}

func head[
    target_url: str,
    wbuf: mut slice[u8],
    rbuf: mut slice[u8],
] return[codec::Response!codec::HttpError from rbuf] {
    return client_new[].head[target_url, wbuf, rbuf];
}

func post[
    target_url: str,
    content_type: str,
    body: str,
    wbuf: mut slice[u8],
    rbuf: mut slice[u8],
] return[codec::Response!codec::HttpError from rbuf] {
    return client_new[].post[target_url, content_type, body, wbuf, rbuf];
}

func do[
    request: codec::Request,
    target_url: str,
    wbuf: mut slice[u8],
    rbuf: mut slice[u8],
] return[codec::Response!codec::HttpError from rbuf] {
    return client_new[].do[request, target_url, wbuf, rbuf];
}
