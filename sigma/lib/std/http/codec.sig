/*
 * std/http/codec — the allocation-free HTTP/1.x message codec behind
 * std::http. Parsed strings borrow the caller's input buffer; output is
 * written into a caller-owned buffer.
 *
 * Scope: HTTP/1.0 and HTTP/1.1 start lines, bounded headers, Content-Length
 * and chunked framing (with trailers), strict CRLF, request/response
 * encoding, Go's status table, CanonicalHeaderKey, Connection-token
 * keep-alive rules, cookies, and path parameters for the router. Ambiguous
 * framing (Content-Length with Transfer-Encoding, any coding but chunked)
 * is rejected rather than guessed, as request smuggling defence.
 */

mode[functional];

use[std::core::strings];
use[std::net::tcp];
use[std::io::reader];
use[std::core::errors];

const MAX_HEADERS: i64 = 64;

errset ParseError {
    Incomplete;
    InvalidLineEnding;
    InvalidStartLine;
    InvalidMethod;
    InvalidTarget;
    UnsupportedVersion;
    InvalidStatus;
    InvalidHeaderName;
    InvalidHeaderValue;
    TooManyHeaders;
    InvalidContentLength;
    ConflictingContentLength;
    FramingConflict;
    UnsupportedTransferEncoding;
    UnframedResponse;
    InvalidChunk;
}

errset WriteError {
    BufferTooSmall;
    InvalidMethod;
    InvalidTarget;
    InvalidHeaderName;
    InvalidHeaderValue;
    InvalidStatus;
    InvalidContentLength;
    UnsupportedTransferEncoding;
}

errset HttpError {
    InvalidRequest;
    Incomplete;
    MessageTooLarge;
    Io;
    BufferTooSmall;
    InvalidResponse;
    InvalidUrl;
    UnsupportedScheme;
    TooManyRedirects;
    Timeout;
    ConnectFailed;
    TlsHandshake;
    CertificateError;
    Canceled; // a stream's wait hook gave up (do_stream_wait)
}

const MAX_PARAMS: i64 = 8;

// ---- token and line validation ---------------------------------------------------------------

private func token_char[c: u8] return[bool] {
    return strings::is_alnum[c] || c == 33 || c == 35 || c == 36 || c == 37 ||
        c == 38 || c == 39 || c == 42 || c == 43 || c == 45 || c == 46 ||
        c == 94 || c == 95 || c == 96 || c == 124 || c == 126;
}

private func valid_token[s: str] return[bool] {
    if[s.len == 0] {
        return false;
    };
    over[i = 0 until s.len] {
        if[!token_char[s[i]]] {
            return false;
        };
    };
    return true;
}

private func valid_target[s: str] return[bool] {
    if[s.len == 0] {
        return false;
    };
    over[i = 0 until s.len] {
        if[s[i] <= 32 || s[i] == 127] {
            return false;
        };
    };
    return true;
}

private func valid_field_value[s: str] return[bool] {
    over[i = 0 until s.len] {
        expr c = s[i] as i64;
        if[(c < 32 && c != 9) || c == 127] {
            return false;
        };
    };
    return true;
}

// Return the CR offset, -1 for an incomplete line, or -2 for a bare LF/CR.
private func line_end[s: str, start_at: i64] return[i64] {
    mut i = start_at;
    limit[i < (s.len as i64)][i += 1] {
        if[s[i] == 10] {
            if[i == start_at || s[i - 1] != 13] {
                return 0 - 2;
            };
            return i - 1;
        };
        if[s[i] == 13 && (i + 1) < (s.len as i64) && s[i + 1] != 10] {
            return 0 - 2;
        };
    };
    return 0 - 1;
}

private func trim_ows[s: str] return[str] {
    mut first: u64 = 0;
    mut last       = s.len;
    limit[first < last && (s[first] == 32 || s[first] == 9)][first += 1] {
    };
    limit[last > first && (s[last - 1] == 32 || s[last - 1] == 9)] {
        set last -= 1;
    };
    return s[first until last];
}

private func version_code[s: str] return[i64] {
    if[strings::equal[s, "HTTP/1.0"]] {
        return 10;
    };
    if[strings::equal[s, "HTTP/1.1"]] {
        return 11;
    };
    return 0 - 1;
}

// ---- headers ----------------------------------------------------------------------------------

store HeaderField {
    name:  str;
    value: str;
}

store Headers {
    mut fields: array[HeaderField, 64];
    mut len:    i64;

    op count[self: Headers] return[i64] {
        return self.len;
    }

    op add[self: Headers, name: str, value: str] return[bool] {
        if[self.len >= MAX_HEADERS || !valid_token[name] || !valid_field_value[value]] {
            return false;
        };
        set self.fields[self.len] = HeaderField[name = name, value = value];
        set self.len += 1;
        return true;
    }

    // Replace all values for name with one value, or append it when absent.
    op replace[self: Headers, name: str, value: str] return[bool] {
        if[!valid_token[name] || !valid_field_value[value]] {
            return false;
        };
        mut found  = false;
        mut i: i64 = 0;
        limit[i < self.len] {
            if[strings::equal_fold[self.fields[i].name, name]] {
                if[!found] {
                    set self.fields[i] = HeaderField[name = self.fields[i].name, value = value];
                    set found          = true;
                    set i += 1;
                } else {
                    mut j = i;
                    limit[j + 1 < self.len][j += 1] {
                        set self.fields[j] = self.fields[j + 1];
                    };
                    set self.len -= 1;
                };
            } else {
                set i += 1;
            };
        };
        if[!found] {
            return self.add[name, value];
        };
        return true;
    }

    // Return the first matching value. Header names are ASCII case-insensitive.
    op get[self: Headers, name: str] return[str] {
        over[i = 0 until self.len] {
            if[strings::equal_fold[self.fields[i].name, name]] {
                return self.fields[i].value;
            };
        };
        return "";
    }

    // remove every field called name (Go's Header.Del)
    op del[self: Headers, name: str] {
        mut w: i64 = 0;
        over[i = 0 until self.len] {
            if[!strings::equal_fold[self.fields[i].name, name]] {
                set self.fields[w] = self.fields[i];
                set w += 1;
            };
        };
        set self.len = w;
    }

    // Does a comma-separated list header carry token (case-insensitive),
    // across every field of that name? (Go's headerValuesContainsToken)
    op has_token[self: Headers, name: str, token: str] return[bool] {
        over[i = 0 until self.len] {
            if[strings::equal_fold[self.fields[i].name, name]] {
                mut rest = self.fields[i].value;
                limit[rest.len > 0] {
                    mut item   = rest;
                    expr comma = strings::find_byte[rest, 44];
                    if[comma >= 0] {
                        set item = rest[0 until (comma as u64)];
                        set rest = rest[(comma as u64) + 1 until rest.len];
                    } else {
                        set rest = "";
                    };
                    if[strings::equal_fold[trim_ows[item], token]] {
                        return true;
                    };
                };
            };
        };
        return false;
    }

    op has[self: Headers, name: str] return[bool] {
        over[i = 0 until self.len] {
            if[strings::equal_fold[self.fields[i].name, name]] {
                return true;
            };
        };
        return false;
    }

    op name[self: Headers, index: i64] return[str] {
        if[index < 0 || index >= self.len] {
            return "";
        };
        return self.fields[index].name;
    }

    op value[self: Headers, index: i64] return[str] {
        if[index < 0 || index >= self.len] {
            return "";
        };
        return self.fields[index].value;
    }
}

func headers_new[] return[Headers] {
    return Headers[len = 0];
}

/*
 * Message framing: the Content-Length (>= 0), FRAMING_NONE when neither
 * header is present, or FRAMING_CHUNKED. Duplicate Content-Length fields
 * must agree; Transfer-Encoding must be exactly one "chunked" field and may
 * not appear with Content-Length (RFC 9112 §6.1; Go's transfer.go).
 */
const FRAMING_NONE: i64    = 0 - 1;
const FRAMING_CHUNKED: i64 = 0 - 2;

private func body_framing[h: Headers] return[i64!ParseError] {
    mut found: i64 = 0 - 1;
    over[i = 0 until h.len] {
        if[strings::equal_fold[h.fields[i].name, "Content-Length"]] {
            expr s = h.fields[i].value;
            if[s.len == 0] {
                return Err[ParseError.InvalidContentLength];
            };
            mut n: i64 = 0;
            over[j = 0 until s.len] {
                if[!strings::is_digit[s[j]]] {
                    return Err[ParseError.InvalidContentLength];
                };
                expr digit = (s[j] - 48) as i64;
                if[n > (9223372036854775807 - digit) / 10] {
                    return Err[ParseError.InvalidContentLength];
                };
                set n = n * 10 + digit;
            };
            if[found >= 0 && found != n] {
                return Err[ParseError.ConflictingContentLength];
            };
            set found = n;
        };
    };
    expr te = header_count[h, "Transfer-Encoding"];
    if[te > 0] {
        if[found >= 0] {
            return Err[ParseError.FramingConflict];
        };
        if[te > 1 || !strings::equal_fold[trim_ows[h.get["Transfer-Encoding"]], "chunked"]] {
            return Err[ParseError.UnsupportedTransferEncoding];
        };
        return Ok[FRAMING_CHUNKED];
    };
    return Ok[found];
}

private func header_count[h: Headers, name: str] return[i64] {
    mut count: i64 = 0;
    over[i = 0 until h.len] {
        if[strings::equal_fold[h.fields[i].name, name]] {
            set count += 1;
        };
    };
    return count;
}

// ---- message types -----------------------------------------------------------------------------

store Param {
    name:  str;
    value: str;
}

// Path wildcards captured by the router (Go's Request.PathValue).
store Params {
    mut items: array[Param, 8];
    mut len:   i64;

    op get[self: Params, name: str] return[str] {
        over[i = 0 until self.len] {
            if[strings::equal[self.items[i].name, name]] {
                return self.items[i].value;
            };
        };
        return "";
    }

    op add[self: Params, name: str, value: str] return[bool] {
        if[self.len >= MAX_PARAMS] {
            return false;
        };
        set self.items[self.len] = Param[name = name, value = value];
        set self.len += 1;
        return true;
    }
}

func params_new[] return[Params] {
    return Params[len = 0];
}

store Request {
    mut method:  str;
    mut target:  str;
    mut major:   i64;
    mut minor:   i64;
    mut headers: Headers;
    // The body. parse_request leaves a chunked body in wire form (see
    // chunked); read_request and serve_conn decode it in place, so a
    // handler always sees the decoded bytes.
    mut body:    str;
    mut chunked: bool;
    // Number of wire bytes occupied by this message, including its body.
    mut consumed: i64;
    // Bytes buffered when it was read (read_request_from): those past
    // consumed are the start of the next, pipelined request.
    mut buffered: i64;
    mut params:   Params;

    // Path of the target: origin-form up to '?', or the path of an
    // absolute-form target (Go's URL.EscapedPath).
    op path[self: Request] return[str] {
        mut t = self.target;
        if[!strings::starts_with[t, "/"]] {
            expr scheme_end = strings::find[t, "://"];
            if[scheme_end > 0] {
                expr after = t[((scheme_end + 3) as u64) until t.len];
                expr slash = strings::find_byte[after, 47];
                if[slash < 0] {
                    return "/";
                };
                set t = after[(slash as u64) until after.len];
            };
        };
        expr q = strings::find_byte[t, 63];
        if[q >= 0] {
            return t[0 until (q as u64)];
        };
        return t;
    }

    // The raw query without '?' (Go's URL.RawQuery)
    op raw_query[self: Request] return[str] {
        expr q = strings::find_byte[self.target, 63];
        if[q < 0] {
            return "";
        };
        return self.target[(q as u64) + 1 until self.target.len];
    }

    op host[self: Request] return[str] {
        return self.headers.get["Host"];
    }

    // A wildcard the router matched (Go's PathValue)
    op path_value[self: Request, name: str] return[str] {
        return self.params.get[name];
    }

    // The value of cookie name from the Cookie header(s), "" when absent
    // (Go's Request.Cookie, without unquoting).
    op cookie[self: Request, name: str] return[str] {
        over[i = 0 until self.headers.len] {
            if[strings::equal_fold[self.headers.fields[i].name, "Cookie"]] {
                mut rest = self.headers.fields[i].value;
                limit[rest.len > 0] {
                    mut item  = rest;
                    expr semi = strings::find_byte[rest, 59];
                    if[semi >= 0] {
                        set item = rest[0 until (semi as u64)];
                        set rest = rest[(semi as u64) + 1 until rest.len];
                    } else {
                        set rest = "";
                    };
                    set item = trim_ows[item];
                    expr eq  = strings::find_byte[item, 61];
                    if[eq > 0 && strings::equal[item[0 until (eq as u64)], name]] {
                        mut v = item[(eq as u64) + 1 until item.len];
                        if[v.len >= 2 && v[0] == 34 && v[v.len - 1] == 34] {
                            set v = v[1 until v.len - 1];
                        };
                        return v;
                    };
                };
            };
        };
        return "";
    }

    // Persistent connection after this request? HTTP/1.1 unless
    // "Connection: close"; HTTP/1.0 only with "Connection: keep-alive".
    op keep_alive[self: Request] return[bool] {
        if[self.headers.has_token["Connection", "close"]] {
            return false;
        };
        if[self.minor == 0] {
            return self.headers.has_token["Connection", "keep-alive"];
        };
        return true;
    }

    op expects_continue[self: Request] return[bool] {
        return self.minor == 1 && self.headers.has_token["Expect", "100-continue"];
    }
}

store Response {
    mut major:    i64;
    mut minor:    i64;
    mut status:   i64;
    mut reason:   str;
    mut headers:  Headers;
    mut body:     str;
    mut chunked:  bool;
    mut consumed: i64;
}

// A request to send (client side): set target, body and headers on the
// result. Host is added from the URL by the client. (One view parameter, so
// the result may borrow it: Sigma's single-source return rule.)
func request_new[method: str] return[Request] {
    return Request[
        method = method,
        target = "/",
        major = 1,
        minor = 1,
        headers = headers_new[],
        body = "",
        chunked = false,
        consumed = 0,
        buffered = 0,
        params = params_new[],
    ];
}

private func response_has_no_body[status: i64] return[bool] {
    return (status >= 100 && status < 200) || status == 204 || status == 205 || status == 304;
}

// ---- status codes (generated from go/src/net/http/status.go) ------------------------------

const STATUS_CONTINUE: i64                        = 100;
const STATUS_SWITCHING_PROTOCOLS: i64             = 101;
const STATUS_PROCESSING: i64                      = 102;
const STATUS_EARLY_HINTS: i64                     = 103;
const STATUS_OK: i64                              = 200;
const STATUS_CREATED: i64                         = 201;
const STATUS_ACCEPTED: i64                        = 202;
const STATUS_NON_AUTHORITATIVE_INFO: i64          = 203;
const STATUS_NO_CONTENT: i64                      = 204;
const STATUS_RESET_CONTENT: i64                   = 205;
const STATUS_PARTIAL_CONTENT: i64                 = 206;
const STATUS_MULTI_STATUS: i64                    = 207;
const STATUS_ALREADY_REPORTED: i64                = 208;
const STATUS_IM_USED: i64                         = 226;
const STATUS_MULTIPLE_CHOICES: i64                = 300;
const STATUS_MOVED_PERMANENTLY: i64               = 301;
const STATUS_FOUND: i64                           = 302;
const STATUS_SEE_OTHER: i64                       = 303;
const STATUS_NOT_MODIFIED: i64                    = 304;
const STATUS_USE_PROXY: i64                       = 305;
const STATUS_TEMPORARY_REDIRECT: i64              = 307;
const STATUS_PERMANENT_REDIRECT: i64              = 308;
const STATUS_BAD_REQUEST: i64                     = 400;
const STATUS_UNAUTHORIZED: i64                    = 401;
const STATUS_PAYMENT_REQUIRED: i64                = 402;
const STATUS_FORBIDDEN: i64                       = 403;
const STATUS_NOT_FOUND: i64                       = 404;
const STATUS_METHOD_NOT_ALLOWED: i64              = 405;
const STATUS_NOT_ACCEPTABLE: i64                  = 406;
const STATUS_PROXY_AUTH_REQUIRED: i64             = 407;
const STATUS_REQUEST_TIMEOUT: i64                 = 408;
const STATUS_CONFLICT: i64                        = 409;
const STATUS_GONE: i64                            = 410;
const STATUS_LENGTH_REQUIRED: i64                 = 411;
const STATUS_PRECONDITION_FAILED: i64             = 412;
const STATUS_REQUEST_ENTITY_TOO_LARGE: i64        = 413;
const STATUS_REQUEST_URI_TOO_LONG: i64            = 414;
const STATUS_UNSUPPORTED_MEDIA_TYPE: i64          = 415;
const STATUS_REQUESTED_RANGE_NOT_SATISFIABLE: i64 = 416;
const STATUS_EXPECTATION_FAILED: i64              = 417;
const STATUS_TEAPOT: i64                          = 418;
const STATUS_MISDIRECTED_REQUEST: i64             = 421;
const STATUS_UNPROCESSABLE_ENTITY: i64            = 422;
const STATUS_LOCKED: i64                          = 423;
const STATUS_FAILED_DEPENDENCY: i64               = 424;
const STATUS_TOO_EARLY: i64                       = 425;
const STATUS_UPGRADE_REQUIRED: i64                = 426;
const STATUS_PRECONDITION_REQUIRED: i64           = 428;
const STATUS_TOO_MANY_REQUESTS: i64               = 429;
const STATUS_REQUEST_HEADER_FIELDS_TOO_LARGE: i64 = 431;
const STATUS_UNAVAILABLE_FOR_LEGAL_REASONS: i64   = 451;
const STATUS_INTERNAL_SERVER_ERROR: i64           = 500;
const STATUS_NOT_IMPLEMENTED: i64                 = 501;
const STATUS_BAD_GATEWAY: i64                     = 502;
const STATUS_SERVICE_UNAVAILABLE: i64             = 503;
const STATUS_GATEWAY_TIMEOUT: i64                 = 504;
const STATUS_HTTP_VERSION_NOT_SUPPORTED: i64      = 505;
const STATUS_VARIANT_ALSO_NEGOTIATES: i64         = 506;
const STATUS_INSUFFICIENT_STORAGE: i64            = 507;
const STATUS_LOOP_DETECTED: i64                   = 508;
const STATUS_NOT_EXTENDED: i64                    = 510;
const STATUS_NETWORK_AUTHENTICATION_REQUIRED: i64 = 511;

// Go's http.StatusText; "" for an unknown code.
func status_text[code: i64] return[str] {
    if[code == 100] { return "Continue"; };
    if[code == 101] { return "Switching Protocols"; };
    if[code == 102] { return "Processing"; };
    if[code == 103] { return "Early Hints"; };
    if[code == 200] { return "OK"; };
    if[code == 201] { return "Created"; };
    if[code == 202] { return "Accepted"; };
    if[code == 203] { return "Non-Authoritative Information"; };
    if[code == 204] { return "No Content"; };
    if[code == 205] { return "Reset Content"; };
    if[code == 206] { return "Partial Content"; };
    if[code == 207] { return "Multi-Status"; };
    if[code == 208] { return "Already Reported"; };
    if[code == 226] { return "IM Used"; };
    if[code == 300] { return "Multiple Choices"; };
    if[code == 301] { return "Moved Permanently"; };
    if[code == 302] { return "Found"; };
    if[code == 303] { return "See Other"; };
    if[code == 304] { return "Not Modified"; };
    if[code == 305] { return "Use Proxy"; };
    if[code == 307] { return "Temporary Redirect"; };
    if[code == 308] { return "Permanent Redirect"; };
    if[code == 400] { return "Bad Request"; };
    if[code == 401] { return "Unauthorized"; };
    if[code == 402] { return "Payment Required"; };
    if[code == 403] { return "Forbidden"; };
    if[code == 404] { return "Not Found"; };
    if[code == 405] { return "Method Not Allowed"; };
    if[code == 406] { return "Not Acceptable"; };
    if[code == 407] { return "Proxy Authentication Required"; };
    if[code == 408] { return "Request Timeout"; };
    if[code == 409] { return "Conflict"; };
    if[code == 410] { return "Gone"; };
    if[code == 411] { return "Length Required"; };
    if[code == 412] { return "Precondition Failed"; };
    if[code == 413] { return "Request Entity Too Large"; };
    if[code == 414] { return "Request URI Too Long"; };
    if[code == 415] { return "Unsupported Media Type"; };
    if[code == 416] { return "Requested Range Not Satisfiable"; };
    if[code == 417] { return "Expectation Failed"; };
    if[code == 418] { return "I'm a teapot"; };
    if[code == 421] { return "Misdirected Request"; };
    if[code == 422] { return "Unprocessable Entity"; };
    if[code == 423] { return "Locked"; };
    if[code == 424] { return "Failed Dependency"; };
    if[code == 425] { return "Too Early"; };
    if[code == 426] { return "Upgrade Required"; };
    if[code == 428] { return "Precondition Required"; };
    if[code == 429] { return "Too Many Requests"; };
    if[code == 431] { return "Request Header Fields Too Large"; };
    if[code == 451] { return "Unavailable For Legal Reasons"; };
    if[code == 500] { return "Internal Server Error"; };
    if[code == 501] { return "Not Implemented"; };
    if[code == 502] { return "Bad Gateway"; };
    if[code == 503] { return "Service Unavailable"; };
    if[code == 504] { return "Gateway Timeout"; };
    if[code == 505] { return "HTTP Version Not Supported"; };
    if[code == 506] { return "Variant Also Negotiates"; };
    if[code == 507] { return "Insufficient Storage"; };
    if[code == 508] { return "Loop Detected"; };
    if[code == 510] { return "Not Extended"; };
    if[code == 511] { return "Network Authentication Required"; };
    return "";
}

func response_new[status: i64, body: str] return[Response] {
    return Response[
        major = 1,
        minor = 1,
        status = status,
        reason = status_text[status],
        headers = headers_new[],
        body = body,
        chunked = false,
        consumed = 0,
    ];
}

// Go's http.Error: a text/plain response carrying msg, with nosniff.
func error_response[status: i64, msg: str] return[Response] {
    mut r = response_new[status, msg];
    r.headers.add["Content-Type", "text/plain; charset=utf-8"];
    r.headers.add["X-Content-Type-Options", "nosniff"];
    return r;
}

// Go's http.Redirect (without the HTML body): status 3xx and Location.
func redirect_response[status: i64, location: str] return[Response] {
    mut r = response_new[status, ""];
    r.headers.add["Location", location];
    return r;
}

// Go's textproto.CanonicalMIMEHeaderKey: "content-type" -> "Content-Type".
// Keys with bytes outside the token set are copied unchanged, as in Go.
func canonical_header_key[key: str, buf: mut slice[u8]] return[i64] {
    if[key.len > buf.len] {
        return 0 - 1;
    };
    expr valid = valid_token[key];
    mut upper  = true;
    over[i = 0 until key.len] {
        mut c = key[i];
        if[valid] {
            if[upper] {
                set c = strings::to_upper[c];
            } else {
                set c = strings::to_lower[c];
            };
            set upper = c == 45;
        };
        set buf[i] = c;
    };
    return key.len as i64;
}

// ---- parsing -----------------------------------------------------------------------------------

store HeaderBlock {
    headers: Headers;
    body_at: i64;
}

private func header_block[wire: str, start_at: i64] return[HeaderBlock!ParseError] {
    mut p  = start_at;
    mut hs = headers_new[];
    limit {
        expr end = line_end[wire, p];
        if[end == 0 - 1] {
            return Err[ParseError.Incomplete];
        };
        if[end == 0 - 2] {
            return Err[ParseError.InvalidLineEnding];
        };
        if[end == p] {
            return Ok[HeaderBlock[headers = hs, body_at = p + 2]];
        };
        expr line = wire[p until (end as u64)];
        // Obsolete folded fields are rejected; accepting them differently
        // across proxies and servers is a request-smuggling hazard.
        if[line[0] == 32 || line[0] == 9] {
            return Err[ParseError.InvalidHeaderValue];
        };
        expr colon = strings::find_byte[line, 58];
        if[colon <= 0] {
            return Err[ParseError.InvalidHeaderName];
        };
        expr name = line[0 until (colon as u64)];
        if[!valid_token[name]] {
            return Err[ParseError.InvalidHeaderName];
        };
        expr value = trim_ows[line[(colon as u64) + 1 until line.len]];
        if[!valid_field_value[value]] {
            return Err[ParseError.InvalidHeaderValue];
        };
        if[hs.len >= MAX_HEADERS] {
            return Err[ParseError.TooManyHeaders];
        };
        set hs.fields[hs.len] = HeaderField[name = name, value = value];
        set hs.len += 1;
        set p = end + 2;
    };
}

private func request_line[wire: str] return[Request!ParseError] {
    expr end = line_end[wire, 0];
    if[end == 0 - 1] { return Err[ParseError.Incomplete]; };
    if[end == 0 - 2] { return Err[ParseError.InvalidLineEnding]; };
    expr line = wire[0 until (end as u64)];
    expr s1   = strings::find_byte[line, 32];
    if[s1 <= 0] { return Err[ParseError.InvalidStartLine]; };
    expr rest  = line[(s1 as u64) + 1 until line.len];
    expr s2rel = strings::find_byte[rest, 32];
    if[s2rel <= 0] { return Err[ParseError.InvalidStartLine]; };
    expr s2      = s1 + 1 + s2rel;
    expr method  = line[0 until (s1 as u64)];
    expr target  = line[(s1 as u64) + 1 until (s2 as u64)];
    expr version = line[(s2 as u64) + 1 until line.len];
    if[strings::find_byte[version, 32] >= 0] { return Err[ParseError.InvalidStartLine]; };
    if[!valid_token[method]] { return Err[ParseError.InvalidMethod]; };
    if[!valid_target[target]] { return Err[ParseError.InvalidTarget]; };
    expr vc = version_code[version];
    if[vc < 0] { return Err[ParseError.UnsupportedVersion]; };
    match header_block[wire, end + 2] {
        Ok[block] => {
            expr hs      = block.headers;
            expr body_at = block.body_at;
            // RFC 9112: Transfer-Encoding is an HTTP/1.1 framing mechanism.
            // Go closes HTTP/1.0 messages that carry it rather than trusting
            // an ambiguous length interpretation.
            if[vc == 10 && header_count[hs, "Transfer-Encoding"] > 0] {
                return Err[ParseError.UnsupportedTransferEncoding];
            };
            if[vc == 11] {
                expr host_count = header_count[hs, "Host"];
                if[host_count != 1 || hs.get["Host"].len == 0] {
                    return Err[ParseError.InvalidHeaderValue];
                };
            };
            expr body_len_result = body_framing[hs];
            match body_len_result {
                Ok[declared] => {
                    if[declared == FRAMING_CHUNKED] {
                        expr chunk_end = chunked_extent[wire, body_at]?;
                        return Ok[Request[
                            method = method,
                            target = target,
                            major = 1,
                            minor = vc - 10,
                            headers = hs,
                            body = wire[(body_at as u64) until (chunk_end as u64)],
                            chunked = true,
                            consumed = chunk_end,
                            buffered = chunk_end,
                            params = params_new[],
                        ]];
                    };
                    mut body_len = declared;
                    if[body_len < 0] { set body_len = 0; };
                    if[body_len > (wire.len as i64) - body_at] {
                        return Err[ParseError.Incomplete];
                    };
                    expr body_end = body_at + body_len;
                    return Ok[Request[
                        method = method,
                        target = target,
                        major = 1,
                        minor = vc - 10,
                        headers = hs,
                        body = wire[(body_at as u64) until (body_end as u64)],
                        chunked = false,
                        consumed = body_end,
                        buffered = body_end,
                        params = params_new[],
                    ]];
                },
                Err[e] => { return Err[e]; },
            };
        },
        Err[e] => { return Err[e]; },
    };
}

func parse_request[wire: str] return[Request!ParseError] {
    return request_line[wire];
}

func parse_response[wire: str] return[Response!ParseError] {
    return parse_response_for[wire, false, false];
}

/*
 * Parse a response; is_head says the request was HEAD. at_eof says the
 * connection has closed, so a response with no framing headers ends there
 * (RFC 9112 §6.3 rule 8). Responses to HEAD, 1xx, 204 and 304 carry no
 * body whatever their headers say.
 */
func parse_response_for[wire: str, is_head: bool, at_eof: bool] return[Response!ParseError] {
    expr end = line_end[wire, 0];
    if[end == 0 - 1] { return Err[ParseError.Incomplete]; };
    if[end == 0 - 2] { return Err[ParseError.InvalidLineEnding]; };
    expr line = wire[0 until (end as u64)];
    expr s1   = strings::find_byte[line, 32];
    if[s1 <= 0] { return Err[ParseError.InvalidStartLine]; };
    expr version = line[0 until (s1 as u64)];
    expr vc      = version_code[version];
    if[vc < 0] { return Err[ParseError.UnsupportedVersion]; };
    expr rest = line[(s1 as u64) + 1 until line.len];
    if[rest.len < 3 || !strings::is_digit[rest[0]] ||
        !strings::is_digit[rest[1]] || !strings::is_digit[rest[2]] ||
        (rest.len > 3 && rest[3] != 32)] {
        return Err[ParseError.InvalidStatus];
    };
    expr status = ((rest[0] - 48) as i64) * 100 +
        ((rest[1] - 48) as i64) * 10 + ((rest[2] - 48) as i64);
    if[status < 100 || status > 599] { return Err[ParseError.InvalidStatus]; };
    mut reason: str = "";
    if[rest.len > 4] { set reason = rest[4 until rest.len]; };
    if[!valid_field_value[reason]] { return Err[ParseError.InvalidStatus]; };
    expr block   = header_block[wire, end + 2]?;
    expr hs      = block.headers;
    expr body_at = block.body_at;
    if[vc == 10 && header_count[hs, "Transfer-Encoding"] > 0] {
        return Err[ParseError.UnsupportedTransferEncoding];
    };
    expr declared = body_framing[hs]?;
    if[response_has_no_body[status]] {
        if[(status >= 100 && status < 200 || status == 204) && declared != FRAMING_NONE] {
            return Err[ParseError.InvalidContentLength];
        };
        if[status == 205 && declared > 0] {
            return Err[ParseError.InvalidContentLength];
        };
    };
    if[response_has_no_body[status] || is_head] {
        return Ok[Response[
            major = 1,
            minor = vc - 10,
            status = status,
            reason = reason,
            headers = hs,
            body = "",
            chunked = false,
            consumed = body_at,
        ]];
    };
    if[declared == FRAMING_CHUNKED] {
        expr chunk_end = chunked_extent[wire, body_at]?;
        return Ok[Response[
            major = 1,
            minor = vc - 10,
            status = status,
            reason = reason,
            headers = hs,
            body = wire[(body_at as u64) until (chunk_end as u64)],
            chunked = true,
            consumed = chunk_end,
        ]];
    };
    if[declared == FRAMING_NONE] {
        if[!at_eof] {
            return Err[ParseError.UnframedResponse];
        };
        return Ok[Response[
            major = 1,
            minor = vc - 10,
            status = status,
            reason = reason,
            headers = hs,
            body = wire[(body_at as u64) until wire.len],
            chunked = false,
            consumed = wire.len as i64,
        ]];
    };
    if[declared > (wire.len as i64) - body_at] {
        return Err[ParseError.Incomplete];
    };
    expr body_end = body_at + declared;
    return Ok[Response[
        major = 1,
        minor = vc - 10,
        status = status,
        reason = reason,
        headers = hs,
        body = wire[(body_at as u64) until (body_end as u64)],
        chunked = false,
        consumed = body_end,
    ]];
}

// ---- chunked transfer coding (RFC 9112 §7.1; Go's internal/chunked.go) -------------------------

// One chunk-size line starting at p: the size, or -1 incomplete / -2 bad.
// Extensions after ';' are ignored and trailing OWS trimmed, as Go does.
store ChunkLine {
    chunk_size: i64;
    next:       i64; // offset of the chunk data
}

private func chunk_line[wire: str, p: i64] return[ChunkLine!ParseError] {
    expr end = line_end[wire, p];
    if[end == 0 - 1] { return Err[ParseError.Incomplete]; };
    if[end == 0 - 2] { return Err[ParseError.InvalidLineEnding]; };
    mut line  = wire[(p as u64) until (end as u64)];
    expr semi = strings::find_byte[line, 59];
    if[semi >= 0] {
        set line = line[0 until (semi as u64)];
    };
    set line = trim_ows[line];
    if[line.len == 0 || line.len > 16] {
        return Err[ParseError.InvalidChunk];
    };
    mut n: i64 = 0;
    over[i = 0 until line.len] {
        expr c     = line[i];
        mut v: i64 = 0 - 1;
        if[c >= 48 && c <= 57] { set v = (c - 48) as i64; };
        if[c >= 97 && c <= 102] { set v = (c - 87) as i64; };
        if[c >= 65 && c <= 70] { set v = (c - 55) as i64; };
        if[v < 0] {
            return Err[ParseError.InvalidChunk];
        };
        if[n > (9223372036854775807 >> 4) ||
            (n == (9223372036854775807 >> 4) && v > 7)] {
            return Err[ParseError.InvalidChunk];
        };
        set n = (n << 4) | v;
    };
    return Ok[ChunkLine[chunk_size = n, next = end + 2]];
}

// RFC 9112 / Go's fixTrailer: these fields would change message framing if
// accepted as trailers, so reject them even though ordinary fields are kept
// allocation-free and are otherwise validated by header_block.
private func valid_chunk_trailers[headers: Headers] return[bool] {
    over[i = 0 until headers.len] {
        expr name = headers.fields[i].name;
        if[strings::equal_fold[name, "Content-Length"] ||
            strings::equal_fold[name, "Transfer-Encoding"] ||
            strings::equal_fold[name, "Trailer"]] {
            return false;
        };
    };
    return true;
}

// Where a chunked body starting at `at` ends: after the last chunk and its
// trailer section. Incomplete until all of it is in wire.
func chunked_extent[wire: str, at: i64] return[i64!ParseError] {
    mut p = at;
    limit {
        expr cl = chunk_line[wire, p]?;
        if[cl.chunk_size == 0] {
            expr trailers = header_block[wire, cl.next]?;
            if[!valid_chunk_trailers[trailers.headers]] {
                return Err[ParseError.InvalidChunk];
            };
            return Ok[trailers.body_at];
        };
        if[cl.chunk_size > (wire.len as i64) - cl.next - 2] {
            return Err[ParseError.Incomplete];
        };
        expr data_end = cl.next + cl.chunk_size;
        if[wire[data_end] != 13 || wire[data_end + 1] != 10] {
            return Err[ParseError.InvalidChunk];
        };
        set p = data_end + 2;
    };
}

// Decode a complete chunked body (as parse_* return it) into dst; the
// decoded length. Trailer fields are validated and dropped.
func decode_chunked[chunked_body: str, dst: mut slice[u8]] return[i64!ParseError] {
    // Validate the complete coding (including each data CRLF and trailers)
    // before copying anything to dst.
    expr extent = chunked_extent[chunked_body, 0]?;
    if[extent != (chunked_body.len as i64)] {
        return Err[ParseError.InvalidChunk];
    };
    mut p: i64 = 0;
    mut w: i64 = 0;
    limit {
        expr cl = chunk_line[chunked_body, p]?;
        if[cl.chunk_size == 0] {
            return Ok[w];
        };
        if[w + cl.chunk_size > (dst.len as i64)] {
            return Err[ParseError.InvalidChunk];
        };
        over[i = 0 until (cl.chunk_size as u64)] {
            set dst[w + (i as i64)] = chunked_body[cl.next + (i as i64)];
        };
        set w += cl.chunk_size;
        set p = cl.next + cl.chunk_size + 2;
    };
}

// Decode the chunked body occupying buf[at until end] in place, leaving the
// decoded bytes at buf[at...]; the decoded length. The write cursor never
// passes the read cursor, so the shared buffer is safe.
func decode_chunked_in_place[buf: mut slice[u8], at: i64, end: i64] return[i64!ParseError] {
    if[at < 0 || end < at || end > (buf.len as i64)] {
        return Err[ParseError.InvalidChunk];
    };
    expr wire   = buf[0 until (end as u64)] as str;
    expr extent = chunked_extent[wire, at]?;
    if[extent != end] {
        return Err[ParseError.InvalidChunk];
    };
    mut p = at;
    mut w = at;
    limit {
        expr cl = chunk_line[wire, p]?;
        if[cl.chunk_size == 0] {
            return Ok[w - at];
        };
        over[i = 0 until (cl.chunk_size as u64)] {
            set buf[w + (i as i64)] = buf[cl.next + (i as i64)];
        };
        set w += cl.chunk_size;
        set p = cl.next + cl.chunk_size + 2;
    };
}

// One chunk ("<hex size>\r\n<data>\r\n") into buf; an empty data writes
// the last chunk "0\r\n\r\n". The bytes written.
func write_chunk[data: slice[u8], buf: mut slice[u8]] return[i64!WriteError] {
    expr hexd = "0123456789abcdef";
    mut digits: array[u8, 16];
    mut nd: i64 = 0;
    mut v       = data.len as i64;
    if[v == 0] {
        set digits[0] = 48;
        set nd        = 1;
    };
    limit[v > 0] {
        set digits[nd] = hexd[(v & 15) as u64];
        set nd += 1;
        set v = v >> 4;
    };
    mut need = nd + 2 + (data.len as i64) + 2;
    if[data.len == 0] {
        set need = 5;
    };
    if[need > (buf.len as i64)] {
        return Err[WriteError.BufferTooSmall];
    };
    mut p: i64 = 0;
    mut i      = nd - 1;
    limit[i >= 0][i -= 1] {
        set buf[p] = digits[i];
        set p += 1;
    };
    set buf[p]     = 13;
    set buf[p + 1] = 10;
    set p += 2;
    if[data.len == 0] {
        set buf[p]     = 13;
        set buf[p + 1] = 10;
        return Ok[p + 2];
    };
    over[k = 0 until data.len] {
        set buf[p] = data[k];
        set p += 1;
    };
    set buf[p]     = 13;
    set buf[p + 1] = 10;
    return Ok[p + 2];
}

// ---- serialization -----------------------------------------------------------------------------

private func append_str[buf: mut slice[u8], at: i64, s: str] return[i64] {
    if[at < 0 || at + (s.len as i64) > (buf.len as i64)] {
        return 0 - 1;
    };
    over[i = 0 until s.len] {
        set buf[at + (i as i64)] = s[i];
    };
    return at + (s.len as i64);
}

private func append_i64[buf: mut slice[u8], at: i64, value: i64] return[i64] {
    mut digits: array[u8, 20];
    mut n          = value;
    mut count: i64 = 0;
    if[n == 0] {
        set digits[0] = 48;
        set count     = 1;
    } else {
        limit[n > 0] {
            set digits[count] = ((n % 10) + 48) as u8;
            set count += 1;
            set n = n / 10;
        };
    };
    if[at < 0 || at + count > (buf.len as i64)] { return 0 - 1; };
    mut i: i64 = 0;
    limit[i < count][i += 1] {
        set buf[at + i] = digits[count - i - 1];
    };
    return at + count;
}

private func append_headers[headers: Headers, buf: mut slice[u8], start: i64] return[i64!WriteError] {
    mut p = start;
    over[i = 0 until headers.len] {
        expr name  = headers.fields[i].name;
        expr value = headers.fields[i].value;
        if[!valid_token[name]] { return Err[WriteError.InvalidHeaderName]; };
        if[!valid_field_value[value]] { return Err[WriteError.InvalidHeaderValue]; };
        set p = append_str[buf, p, name];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
        set p = append_str[buf, p, ": "];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
        set p = append_str[buf, p, value];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
        set p = append_str[buf, p, "\r\n"];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    };
    return Ok[p];
}

// FRAMING_CHUNKED when the headers ask for "Transfer-Encoding: chunked",
// else the declared Content-Length (FRAMING_NONE when absent).
private func validate_output_framing[headers: Headers, body_len: i64] return[i64!WriteError] {
    match body_framing[headers] {
        Ok[declared] => {
            if[declared >= 0 && declared != body_len] {
                return Err[WriteError.InvalidContentLength];
            };
            return Ok[declared];
        },
        Err[e] => {
            match e {
                UnsupportedTransferEncoding => { return Err[WriteError.UnsupportedTransferEncoding]; },
                _ => { return Err[WriteError.InvalidContentLength]; },
            };
        },
    };
}

// The body, framed: as is, or as one chunk plus the last chunk.
private func append_body[buf: mut slice[u8], at: i64, body: str, chunked: bool] return[i64!WriteError] {
    if[!chunked] {
        expr p = append_str[buf, at, body];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
        return Ok[p];
    };
    mut p = at;
    if[body.len > 0] {
        set p += write_chunk[body as slice[u8], buf[(p as u64) until buf.len]]?;
    };
    set p += write_chunk["" as slice[u8], buf[(p as u64) until buf.len]]?;
    return Ok[p];
}

func write_request[request: Request, buf: mut slice[u8]] return[i64!WriteError] {
    if[!valid_token[request.method]] { return Err[WriteError.InvalidMethod]; };
    if[!valid_target[request.target]] { return Err[WriteError.InvalidTarget]; };
    if[request.major != 1 || (request.minor != 0 && request.minor != 1)] {
        return Err[WriteError.InvalidStatus];
    };
    if[request.minor == 1 &&
        (header_count[request.headers, "Host"] != 1 || request.headers.get["Host"].len == 0)] {
        return Err[WriteError.InvalidHeaderValue];
    };
    expr framing = validate_output_framing[request.headers, request.body.len as i64]?;
    mut p: i64   = 0;
    set p        = append_str[buf, p, request.method];
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    set p = append_str[buf, p, " "];
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    set p = append_str[buf, p, request.target];
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    if[request.minor == 0] {
        set p = append_str[buf, p, " HTTP/1.0\r\n"];
    } else {
        set p = append_str[buf, p, " HTTP/1.1\r\n"];
    };
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    match append_headers[request.headers, buf, p] {
        Ok[n] => { set p = n; },
        Err[e] => { return Err[e]; },
    };
    // Go omits Content-Length on bodyless GET/HEAD requests
    if[framing == FRAMING_NONE &&
        (request.body.len > 0 || !(strings::equal[request.method, "GET"] || strings::equal[request.method, "HEAD"]))] {
        set p = append_str[buf, p, "Content-Length: "];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
        set p = append_i64[buf, p, request.body.len as i64];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
        set p = append_str[buf, p, "\r\n"];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    };
    set p = append_str[buf, p, "\r\n"];
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    return append_body[buf, p, request.body, framing == FRAMING_CHUNKED];
}

private func write_response_inner[response: Response, buf: mut slice[u8], include_body: bool] return[i64!WriteError] {
    if[response.major != 1 || (response.minor != 0 && response.minor != 1) ||
        response.status < 100 || response.status > 599] {
        return Err[WriteError.InvalidStatus];
    };
    if[!valid_field_value[response.reason]] { return Err[WriteError.InvalidStatus]; };
    mut framing   = FRAMING_NONE;
    expr bodyless = response_has_no_body[response.status];
    if[bodyless] {
        if[response.body.len > 0 || response.headers.has["Content-Length"] ||
            response.headers.has["Transfer-Encoding"]] {
            return Err[WriteError.InvalidStatus];
        };
    } else {
        set framing = validate_output_framing[response.headers, response.body.len as i64]?;
    };
    mut p: i64 = 0;
    if[response.minor == 0] {
        set p = append_str[buf, p, "HTTP/1.0 "];
    } else {
        set p = append_str[buf, p, "HTTP/1.1 "];
    };
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    set p = append_i64[buf, p, response.status];
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    set p = append_str[buf, p, " "];
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    set p = append_str[buf, p, response.reason];
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    set p = append_str[buf, p, "\r\n"];
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    match append_headers[response.headers, buf, p] {
        Ok[n] => { set p = n; },
        Err[e] => { return Err[e]; },
    };
    if[!bodyless && framing == FRAMING_NONE] {
        set p = append_str[buf, p, "Content-Length: "];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
        set p = append_i64[buf, p, response.body.len as i64];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
        set p = append_str[buf, p, "\r\n"];
        if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    };
    set p = append_str[buf, p, "\r\n"];
    if[p < 0] { return Err[WriteError.BufferTooSmall]; };
    // A HEAD response carries the same representation metadata (including
    // Content-Length) as GET, but never serializes the representation bytes.
    if[!include_body] {
        return Ok[p];
    };
    return append_body[buf, p, response.body, framing == FRAMING_CHUNKED];
}

func write_response[response: Response, buf: mut slice[u8]] return[i64!WriteError] {
    return write_response_inner[response, buf, true];
}

// Write only the status line and headers. In particular, this does not need
// space for response.body, which may be large for a HEAD request.
func write_response_head[response: Response, buf: mut slice[u8]] return[i64!WriteError] {
    return write_response_inner[response, buf, false];
}

// ---- reading messages from a TCP stream ---------------------------------------------------------

// Parse the complete request in buf[0 until len], decoding a chunked body
// in place. buf is the only view parameter, so the Request may borrow it.
// Call once per buffered request: the decode rewrites the body bytes.
func finish_request[buf: mut slice[u8], len: i64] return[Request!HttpError] {
    mut r = request_new["GET"];
    match parse_request[buf[0 until (len as u64)] as str] {
        Ok[request] => { set r = request; },
        Err[e] => { return Err[HttpError.InvalidRequest]; },
    };
    set r.buffered = len;
    if[r.chunked] {
        expr body_at = r.consumed - (r.body.len as i64);
        match decode_chunked_in_place[buf, body_at, r.consumed] {
            Ok[n] => { set r.body = buf[(body_at as u64) until ((body_at + n) as u64)] as str; },
            Err[e] => { return Err[HttpError.InvalidRequest]; },
        };
    };
    return Ok[r];
}

// The response counterpart of finish_request.
func finish_response[buf: mut slice[u8], len: i64, is_head: bool, at_eof: bool] return[Response!HttpError] {
    mut r = response_new[200, ""];
    match parse_response_for[buf[0 until (len as u64)] as str, is_head, at_eof] {
        Ok[response] => { set r = response; },
        Err[e] => { return Err[HttpError.InvalidResponse]; },
    };
    if[r.chunked] {
        expr body_at = r.consumed - (r.body.len as i64);
        match decode_chunked_in_place[buf, body_at, r.consumed] {
            Ok[n] => { set r.body = buf[(body_at as u64) until ((body_at + n) as u64)] as str; },
            Err[e] => { return Err[HttpError.InvalidResponse]; },
        };
    };
    return Ok[r];
}

// Is the head in wire complete, and does it ask for 100-continue?
private func head_expects_continue[wire: str] return[bool] {
    expr head_end = strings::find[wire, "\r\n\r\n"];
    if[head_end < 0] {
        return false;
    };
    if[strings::find[wire[0 until (head_end as u64)], " HTTP/1.1\r\n"] < 0] {
        return false;
    };
    mut rest = wire[0 until ((head_end + 2) as u64)];
    limit[rest.len > 0] {
        expr nl = strings::find[rest, "\r\n"];
        if[nl < 0] {
            return false;
        };
        expr line  = rest[0 until (nl as u64)];
        set rest   = rest[((nl + 2) as u64) until rest.len];
        expr colon = strings::find_byte[line, 58];
        if[colon > 0 && strings::equal_fold[line[0 until (colon as u64)], "Expect"] &&
            strings::equal_fold[trim_ows[line[(colon as u64) + 1 until line.len]], "100-continue"]] {
            return true;
        };
    };
    return false;
}

/*
 * Read one request into buf, whose first `used` bytes are already buffered
 * (pipelined leftovers); request.buffered reports the total buffered, so
 * bytes past request.consumed belong to the next request. The stream is
 * passed by value (it is a descriptor), leaving buf the only view the
 * result borrows. A chunked body is
 * decoded in place, so request.body is always the payload. When the client
 * sent "Expect: 100-continue", the interim 100 response is written once the
 * head has arrived.
 */
func read_request_from[stream: tcp::TcpStream, buf: mut slice[u8], used_in: i64] return[Request!HttpError] {
    mut sent_continue = false;
    mut used          = used_in;
    limit {
        if[used > 0] {
            match parse_request[buf[0 until (used as u64)] as str] {
                Ok[request] => {
                    return finish_request[buf, used];
                },
                Err[e] => {
                    match e {
                        Incomplete => {
                            if[!sent_continue && head_expects_continue[buf[0 until (used as u64)] as str]] {
                                set sent_continue = true;
                                match stream.write_all["HTTP/1.1 100 Continue\r\n\r\n" as slice[u8]] {
                                    Ok[k] => {},
                                    Err[e2] => { return Err[HttpError.Io]; },
                                };
                            };
                        },
                        _ => { return Err[HttpError.InvalidRequest]; },
                    };
                },
            };
        };
        if[used >= (buf.len as i64)] {
            return Err[HttpError.MessageTooLarge];
        };
        match stream.read[buf[(used as u64) until buf.len]] {
            Ok[n] => {
                if[n == 0] {
                    return Err[HttpError.Incomplete];
                };
                set used += n;
            },
            Err[e] => {
                match e {
                    Timeout => { return Err[HttpError.Timeout]; },
                    WouldBlock => { return Err[HttpError.Timeout]; },
                    _ => { return Err[HttpError.Io]; },
                };
            },
        };
    };
}

func read_request[stream: tcp::TcpStream, buf: mut slice[u8]] return[Request!HttpError] {
    return read_request_from[stream, buf, 0];
}

// Read one response into buf (Go's ReadResponse); is_head for a HEAD request.
// A body without framing headers runs to end of stream; a chunked body is
// decoded in place.
func read_response[stream: tcp::TcpStream, buf: mut slice[u8], is_head: bool] return[Response!HttpError] {
    mut used: i64 = 0;
    mut eof       = false;
    limit {
        if[used > 0] {
            match parse_response_for[buf[0 until (used as u64)] as str, is_head, eof] {
                Ok[response] => {
                    return finish_response[buf, used, is_head, eof];
                },
                Err[e] => {
                    match e {
                        Incomplete => {},
                        UnframedResponse => {},
                        _ => { return Err[HttpError.InvalidResponse]; },
                    };
                },
            };
        };
        if[eof] {
            return Err[HttpError.Incomplete];
        };
        if[used >= (buf.len as i64)] {
            return Err[HttpError.MessageTooLarge];
        };
        match stream.read[buf[(used as u64) until buf.len]] {
            Ok[n] => {
                if[n == 0] {
                    set eof = true;
                };
                set used += n;
            },
            Err[e] => {
                match e {
                    Timeout => { return Err[HttpError.Timeout]; },
                    WouldBlock => { return Err[HttpError.Timeout]; },
                    _ => { return Err[HttpError.Io]; },
                };
            },
        };
    };
}

// Read one HTTP response through the common reader interface. This lets TCP,
// TLS and other byte streams share the same HTTP parser.
func read_response_reader[
    stream: reader::reader,
    buf: mut slice[u8],
    is_head: bool,
] return[Response!HttpError] {
    mut used: i64 = 0;
    mut eof       = false;
    limit {
        if[used > 0] {
            match parse_response_for[buf[0 until (used as u64)] as str, is_head, eof] {
                Ok[response] => { return finish_response[buf, used, is_head, eof]; },
                Err[e] => {
                    match e {
                        Incomplete => {},
                        UnframedResponse => {},
                        _ => { return Err[HttpError.InvalidResponse]; },
                    };
                },
            };
        };
        if[eof] { return Err[HttpError.Incomplete]; };
        if[used >= (buf.len as i64)] { return Err[HttpError.MessageTooLarge]; };
        @unsafe {
            match stream.read_some[bitcast[addr[buf[used]], i64], (buf.len as i64) - used] {
                Ok[n] => {
                    if[n == 0] { set eof = true; };
                    set used += n;
                },
                Err[e] => {
                    if[e == errors::CoreError.Busy] { return Err[HttpError.Timeout]; };
                    return Err[HttpError.Io];
                },
            };
        };
    };
}

private func write_error[e: WriteError] return[HttpError] {
    match e {
        BufferTooSmall => { return HttpError.BufferTooSmall; },
        _ => { return HttpError.InvalidResponse; },
    };
}

func write_response_to[
    stream: noescape ptr[tcp::TcpStream],
    response: Response,
    buf: mut slice[u8],
] return[i64!HttpError] {
    mut n: i64 = 0;
    match write_response[response, buf] {
        Ok[k] => { set n = k; },
        Err[e] => { return Err[write_error[e]]; },
    };
    match stream.write_all[buf[0 until (n as u64)]] {
        Ok[k] => { return Ok[k]; },
        Err[e] => { return Err[HttpError.Io]; },
    };
}

func write_response_head_to[
    stream: noescape ptr[tcp::TcpStream],
    response: Response,
    buf: mut slice[u8],
] return[i64!HttpError] {
    mut n: i64 = 0;
    match write_response_head[response, buf] {
        Ok[k] => { set n = k; },
        Err[e] => { return Err[write_error[e]]; },
    };
    match stream.write_all[buf[0 until (n as u64)]] {
        Ok[k] => { return Ok[k]; },
        Err[e] => { return Err[HttpError.Io]; },
    };
}

func write_request_to[
    stream: noescape ptr[tcp::TcpStream],
    request: Request,
    buf: mut slice[u8],
] return[i64!HttpError] {
    mut n: i64 = 0;
    match write_request[request, buf] {
        Ok[k] => { set n = k; },
        Err[e] => {
            match e {
                BufferTooSmall => { return Err[HttpError.BufferTooSmall]; },
                _ => { return Err[HttpError.InvalidRequest]; },
            };
        },
    };
    match stream.write_all[buf[0 until (n as u64)]] {
        Ok[k] => { return Ok[k]; },
        Err[e] => { return Err[HttpError.Io]; },
    };
}
