// std/http: HTTP/1.x codec, client validation, routing, and persistent server.
// expect-out: request GET /hello HTTP/1.1 example.test five hello 81
// expect-out: request-write GET /hello HTTP/1.1 true
// expect-out: response 200 OK text/plain hello
// expect-out: response-write true
// expect-out: head-write true
// expect-out: no-content-write true
// expect-out: reject true true true true true true true
// expect-out: http10-te true true
// expect-out: chunked-valid Wikipedia true
// expect-out: chunked-errors true true true
// expect-out: client-errors true true
// expect-out: no-body 204 0 27
// expect-out: mux true
// expect-out: persistent 2 true true
// expect-out: server 200 pong true
use[std::io];
use[std::core::strings];
use[std::http];
use[std::net];
use[std::fs::error];

func echo_handler[request: http::Request] return[http::Response] {
    mut response = http::response_new[200, "pong"];
    response.headers.add["Content-Type", "text/plain"];
    response.headers.add["Connection", "keep-alive"];
    response.headers.add["connection", "upgrade"];
    return response;
}

func mux_handler[request: http::Request] return[http::Response] {
    return http::response_new[200, "mux"];
}

func mux_test[] return[bool] {
    mut mux = http::mux_new[];
    if[!mux.handle["GET /hello/{name}", mux_handler]] {
        return false;
    };
    mut request = http::request_new["GET"];
    set request.target = "/hello/world";
    request.headers.add["Host", "local"];
    mut scratch: array[u8, 2048];

    expr matched = mux.serve[request, scratch[..]];
    if[matched.status != 200 || !strings::equal[matched.body, "mux"]] {
        return false;
    };

    // The Location value is backed by caller storage and must remain valid
    // until the response is consumed.
    set request.target = "/a/../b?x=1";
    expr redirect = mux.serve[request, scratch[..]];
    if[redirect.status != 301 ||
       !strings::equal[redirect.headers.get["Location"], "/b?x=1"]] {
        return false;
    };

    set request.method = "POST";
    set request.target = "/hello/world";
    expr method_error = mux.serve[request, scratch[..]];
    return method_error.status == 405 &&
           strings::equal[method_error.headers.get["Allow"], "GET, HEAD"];
}

func server_test[] return[bool!error::IOError] {
    mut listener = net::tcp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]]?;
    expr bound = listener.local_addr[]?;
    mut client = net::tcp_connect_timeout[bound, 1000]?;
    client.write_all["GET /server HTTP/1.1\r\nHost: local\r\n\r\n" as slice[u8]]?;
    mut input: array[u8, 2048];
    mut output: array[u8, 2048];
    match http::serve_once[addr[listener], input[..], output[..], echo_handler] {
        Ok[n] => {
            mut response_buf: array[u8, 2048];
            expr got = client.read[response_buf[..]]?;
            match http::parse_response[response_buf[0 until (got as u64)] as str] {
                Ok[r] => {
                    expr ok = r.status == 200 && strings::equal[r.body, "pong"] &&
                              strings::equal[r.headers.get["connection"], "close"] && r.headers.count[] == 3;
                    io::print["server ", r.status, " ", r.body, " ", ok, "\n"];
                    client.close[];
                    listener.close[];
                    return Ok[ok];
                },
                Err[e] => {
                    client.close[];
                    listener.close[];
                    return Ok[false];
                },
            };
        },
        Err[e] => {
            client.close[];
            listener.close[];
            return Ok[false];
        },
    };
    client.close[];
    listener.close[];
    return Ok[false];
}

func persistent_server_test[] return[bool!error::IOError] {
    mut listener = net::tcp_bind[net::socket_addr_v4[net::ipv4_loopback[], 0]]?;
    expr bound = listener.local_addr[]?;
    mut client = net::tcp_connect_timeout[bound, 1000]?;
    client.write_all[
        "GET /ping HTTP/1.1\r\nHost: local\r\n\r\nGET /ping HTTP/1.1\r\nHost: local\r\nConnection: close\r\n\r\n"
        as slice[u8]]?;
    mut mux = http::mux_new[];
    if[!mux.handle["GET /ping", mux_handler]] {
        client.close[];
        listener.close[];
        return Ok[false];
    };
    mut input: array[u8, 2048];
    mut output: array[u8, 2048];
    mut served: i64 = 0;
    match http::serve[addr[listener], addr[mux], input[..], output[..], 1, 1000] {
        Ok[n] => { set served = n; },
        Err[e] => {
            client.close[];
            listener.close[];
            return Ok[false];
        },
    };
    listener.close[];
    mut response_buf: array[u8, 2048];
    mut got: i64 = 0;
    mut eof = false;
    limit[!eof && got < 2048] {
        match client.read[response_buf[(got as u64) until response_buf.len]] {
            Ok[n] => {
                if[n == 0] {
                    set eof = true;
                } else {
                    set got += n;
                };
            },
            Err[e] => {
                client.close[];
                return Ok[false];
            },
        };
    };
    client.close[];
    if[served != 2] {
        return Ok[false];
    };
    match http::parse_response[response_buf[0 until (got as u64)] as str] {
        Ok[first] => {
            if[first.consumed >= got || !strings::equal[first.body, "mux"] || first.status != 200] {
                return Ok[false];
            };
            match http::parse_response[
                response_buf[(first.consumed as u64) until (got as u64)] as str] {
                Ok[second] => {
                    return Ok[second.status == 200 && strings::equal[second.body, "mux"] &&
                              strings::equal[second.headers.get["connection"], "close"]];
                },
                Err[e] => { return Ok[false]; },
            };
        },
        Err[e] => { return Ok[false]; },
    };
}

func main[] return[i64] {
    expr wire = "GET /hello HTTP/1.1\r\nHost: example.test\r\nX-Test: five\r\nContent-Length: 5\r\n\r\nhello";
    match http::parse_request[wire] {
        Ok[request] => {
            io::print["request ", request.method, " ", request.target, " HTTP/1.", request.minor,
                      " ", request.headers.get["host"], " ", request.headers.get["X-TEST"],
                      " ", request.body, " ", request.consumed, "\n"];
            mut out: array[u8, 512];
            match http::write_request[request, out[..]] {
                Ok[n] => {
                    match http::parse_request[out[0 until (n as u64)] as str] {
                        Ok[roundtrip] => {
                            io::print["request-write ", roundtrip.method, " ", roundtrip.target,
                                      " HTTP/1.", roundtrip.minor, " ",
                                      strings::equal[roundtrip.body, "hello"], "\n"];
                        },
                        Err[e] => { io::print["request roundtrip failed\n"]; },
                    };
                },
                Err[e] => { io::print["request write failed\n"]; },
            };
        },
        Err[e] => { io::print["request parse failed\n"]; },
    };

    mut response = http::response_new[200, "hello"];
    response.headers.add["Content-Type", "text/plain"];
    mut out: array[u8, 512];
    match http::write_response[response, out[..]] {
        Ok[n] => {
            match http::parse_response[out[0 until (n as u64)] as str] {
                Ok[parsed] => {
                    io::print["response ", parsed.status, " ", parsed.reason, " ",
                              parsed.headers.get["content-type"], " ", parsed.body, "\n"];
                    io::print["response-write ", parsed.status == 200 &&
                              strings::equal[parsed.body, "hello"], "\n"];
                },
                Err[e] => { io::print["response parse failed\n"]; },
            };
        },
        Err[e] => { io::print["response write failed\n"]; },
    };

    // A HEAD response must fit in a head-sized buffer even when its
    // representation body would not fit in that buffer.
    mut head_response = http::response_new[200, wire];
    mut head_buf: array[u8, 64];
    match http::write_response_head[head_response, head_buf[..]] {
        Ok[n] => {
            expr head = head_buf[0 until (n as u64)] as str;
            io::print["head-write ", n < 64 &&
                      strings::find[head, "Content-Length: 81"] >= 0 &&
                      head[n - 4] == 13 && head[n - 3] == 10 &&
                      head[n - 2] == 13 && head[n - 1] == 10, "\n"];
        },
        Err[e] => { io::print["head-write false\n"]; },
    };

    mut no_content = http::response_new[204, ""];
    mut no_content_buf: array[u8, 128];
    match http::write_response[no_content, no_content_buf[..]] {
        Ok[n] => {
            match http::parse_response[no_content_buf[0 until (n as u64)] as str] {
                Ok[r] => { io::print["no-content-write ", r.status == 204 && r.body.len == 0, "\n"]; },
                Err[e] => { io::print["no-content-write false\n"]; },
            };
        },
        Err[e] => { io::print["no-content-write false\n"]; },
    };

    mut bad_lf = false;
    match http::parse_request["GET / HTTP/1.1\n\n"] {
        Ok[r] => {},
        Err[e] => { set bad_lf = true; },
    };
    mut bad_cl = false;
    match http::parse_request["POST / HTTP/1.1\r\nHost: local\r\nContent-Length: 3\r\nContent-Length: 4\r\n\r\nx"] {
        Ok[r] => {},
        Err[e] => {
            match e {
                ConflictingContentLength => { set bad_cl = true; },
                _ => {},
            };
        },
    };
    mut bad_fold = false;
    match http::parse_request["GET / HTTP/1.1\r\nHost: x\r\n folded\r\n\r\n"] {
        Ok[r] => {},
        Err[e] => { set bad_fold = true; },
    };
    mut bad_te = false;
    match http::parse_request["POST / HTTP/1.1\r\nHost: local\r\nTransfer-Encoding: gzip\r\n\r\n0\r\n\r\n"] {
        Ok[r] => {},
        Err[e] => {
            match e {
                UnsupportedTransferEncoding => { set bad_te = true; },
                _ => {},
            };
        },
    };
    mut missing_host = false;
    match http::parse_request["GET / HTTP/1.1\r\n\r\n"] {
        Ok[r] => {},
        Err[e] => { set missing_host = true; },
    };
    mut duplicate_host = false;
    match http::parse_request["GET / HTTP/1.1\r\nHost: a\r\nHost: b\r\n\r\n"] {
        Ok[r] => {},
        Err[e] => { set duplicate_host = true; },
    };
    mut unframed_response = false;
    match http::parse_response["HTTP/1.1 200 OK\r\n\r\nbody"] {
        Ok[r] => {},
        Err[e] => {
            match e {
                UnframedResponse => { set unframed_response = true; },
                _ => {},
            };
        },
    };
    io::print["reject ", bad_lf, " ", bad_cl, " ", bad_fold, " ", bad_te,
              " ", missing_host, " ", duplicate_host, " ", unframed_response, "\n"];

    mut rejects_http10_request_te = false;
    match http::parse_request[
        "POST / HTTP/1.0\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n"] {
        Ok[r] => {},
        Err[e] => {
            match e {
                UnsupportedTransferEncoding => { set rejects_http10_request_te = true; },
                _ => {},
            };
        },
    };
    mut rejects_http10_response_te = false;
    match http::parse_response[
        "HTTP/1.0 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n0\r\n\r\n"] {
        Ok[r] => {},
        Err[e] => {
            match e {
                UnsupportedTransferEncoding => { set rejects_http10_response_te = true; },
                _ => {},
            };
        },
    };
    io::print["http10-te ", rejects_http10_request_te, " ",
              rejects_http10_response_te, "\n"];

    mut chunk_dst: array[u8, 16];
    match http::decode_chunked[
        "4\r\nWiki\r\n5\r\npedia\r\n0\r\nX-Note: ok\r\n\r\n", chunk_dst[..]] {
        Ok[n] => {
            io::print["chunked-valid ", chunk_dst[0 until (n as u64)] as str, " ",
                      strings::equal[chunk_dst[0 until (n as u64)] as str, "Wikipedia"], "\n"];
        },
        Err[e] => { io::print["chunked-valid failed\n"]; },
    };
    mut bad_chunk_crlf = false;
    match http::decode_chunked["1\r\naXX0\r\n\r\n", chunk_dst[..]] {
        Ok[n] => {},
        Err[e] => { set bad_chunk_crlf = true; },
    };
    mut bad_chunk_trailer = false;
    match http::decode_chunked["0\r\nContent-Length: 1\r\n\r\n", chunk_dst[..]] {
        Ok[n] => {},
        Err[e] => { set bad_chunk_trailer = true; },
    };
    mut bad_chunk_tail = false;
    match http::decode_chunked["1\r\na\r\n0\r\n\r\nx", chunk_dst[..]] {
        Ok[n] => {},
        Err[e] => { set bad_chunk_tail = true; },
    };
    io::print["chunked-errors ", bad_chunk_crlf, " ", bad_chunk_trailer,
              " ", bad_chunk_tail, "\n"];

    mut client_wbuf: array[u8, 64];
    mut client_rbuf: array[u8, 64];
    mut rejects_unsupported_scheme = false;
    match http::get["ftp://example.com/", client_wbuf[..], client_rbuf[..]] {
        Ok[r] => {},
        Err[e] => {
            match e {
                InvalidUrl => { set rejects_unsupported_scheme = true; },
                _ => {},
            };
        },
    };
    mut rejects_bad_url = false;
    match http::get[":bad", client_wbuf[..], client_rbuf[..]] {
        Ok[r] => {},
        Err[e] => {
            match e {
                InvalidUrl => { set rejects_bad_url = true; },
                _ => {},
            };
        },
    };
    io::print["client-errors ", rejects_unsupported_scheme, " ", rejects_bad_url, "\n"];

    match http::parse_response["HTTP/1.1 204 No Content\r\n\r\nHTTP/1.1 200 OK\r\nContent-Length: 1\r\n\r\nx"] {
        Ok[r] => {
            io::print["no-body ", r.status, " ", r.body.len, " ", r.consumed, "\n"];
        },
        Err[e] => { io::print["no-body failed\n"]; },
    };

    io::print["mux ", mux_test[], "\n"];

    match persistent_server_test[] {
        Ok[ok] => { io::print["persistent 2 ", ok, " ", ok, "\n"]; },
        Err[e] => { io::print["persistent 2 false false\n"]; },
    };

    match server_test[] {
        Ok[ok] => {},
        Err[e] => { io::print["server io failed\n"]; },
    };
    return 0;
}
