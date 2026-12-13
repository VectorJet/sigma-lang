// HTTP Content-Encoding integration after message framing.
// flags: --test
// args: -q
// expect-out: test result: ok. 4 passed; 0 failed; 0 filtered out
use[std::http::codec];
use[std::http::encoding];
use[std::comp::error];

func test_gzip_content_encoding[] {
    mut packed: array[u8, 30] = [31, 139, 8, 0, 0, 0, 0, 0, 2, 255,
        203, 72, 205, 201, 201, 87, 200, 192, 78, 42, 2, 0,
        40, 251, 141, 202, 30, 0, 0, 0];
    mut headers = codec::headers_new[];
    headers.add["Content-Encoding", " gzip "];
    mut response = codec::Response[major = 1, minor = 1, status = 200, reason = "OK",
        headers = headers, body = packed[..] as str, chunked = false, consumed = 0];
    mut out: array[u8, 64];
    match encoding::decode_response_body[response, out[..]] {
        Ok[n] => { test::eq[n, 30]; test::eq_str[out[0 until (n as u64)] as str, "hello hello hello hello hello!"]; },
        Err[e] => { test::check[false, "HTTP gzip content encoding"]; },
    };
}

func test_deflate_content_encoding[] {
    mut packed: array[u8, 18] = [120, 218, 203, 72, 205, 201, 201, 87, 200, 192, 78, 42, 2, 0, 174, 22, 11, 6];
    mut headers = codec::headers_new[];
    headers.add["Content-Encoding", "deflate"];
    mut response = codec::Response[major = 1, minor = 1, status = 200, reason = "OK",
        headers = headers, body = packed[..] as str, chunked = false, consumed = 0];
    mut out: array[u8, 64];
    match encoding::decode_response_body[response, out[..]] {
        Ok[n] => { test::eq[n, 30]; test::eq_str[out[0 until (n as u64)] as str, "hello hello hello hello hello!"]; },
        Err[e] => { test::check[false, "HTTP deflate content encoding"]; },
    };
}

func test_identity_content_encoding[] {
    mut headers = codec::headers_new[];
    mut response = codec::Response[major = 1, minor = 1, status = 200, reason = "OK",
        headers = headers, body = "plain body", chunked = false, consumed = 0];
    mut out: array[u8, 16];
    match encoding::decode_response_body[response, out[..]] {
        Ok[n] => { test::eq[n, 10]; test::eq_str[out[0 until (n as u64)] as str, "plain body"]; },
        Err[e] => { test::check[false, "HTTP identity content encoding"]; },
    };
}

func test_unknown_content_encoding[] {
    mut headers = codec::headers_new[];
    headers.add["Content-Encoding", "br"];
    mut response = codec::Response[major = 1, minor = 1, status = 200, reason = "OK",
        headers = headers, body = "encoded", chunked = false, consumed = 0];
    mut out: array[u8, 64];
    match encoding::decode_response_body[response, out[..]] {
        Ok[n] => { test::check[false, "unsupported HTTP coding accepted"]; },
        Err[e] => { test::check[e == error::CompError.UnsupportedVersion, "unsupported HTTP coding error"]; },
    };
    headers.add["Content-Encoding", "identity"];
    match encoding::decode_response_body[response, out[..]] {
        Ok[n] => { test::check[false, "duplicate HTTP coding accepted"]; },
        Err[e] => { test::check[e == error::CompError.UnsupportedVersion, "duplicate HTTP coding error"]; },
    };
}
