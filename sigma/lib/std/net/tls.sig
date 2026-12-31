/*
 * std/net/tls — a TLS 1.3 client stream (RFC 8446).
 *
 * Current interoperable profile:
 *   TLS 1.3 + TLS_AES_128_GCM_SHA256 + X25519
 *   server authentication: system CA bundle + RFC 5280 path validation
 *   CertificateVerify: RSA-PSS-SHA256/384/512, ECDSA P-256/P-384, Ed25519
 *
 *   mut s = net::tls_connect["example.com", "443", 10000]?;
 *   s.write_all["GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n"]?;
 *   expr n = s.read[response[..]]?;
 *
 * `timeout_ms` is applied to connect, reads and writes; 0 means no timeout.
 * No client certificate, PSK, 0-RTT, ALPN, certificate compression, or
 * HelloRetryRequest support. The client does not silently downgrade to TLS
 * 1.2. TCP EOF without close_notify is reported as truncation.
 */

mode[functional];

use[std::net::tcp];
use[std::net::async];
use[std::io::concurrency];
use[std::io::threaded];
use[std::alloc::allocator];
use[alloc_slice from std::alloc::allocator];
use[free_slice from std::alloc::allocator];
use[std::alloc::heap];
use[std::net::dial];
use[std::net::ipnet];
use[std::io::reader];
use[std::platform::syscall::errno];
use[std::fs::error];
use[std::collections::text];
use[std::time::clock];
use[std::crypto::tls13];
use[std::crypto::x509];
use[std::crypto::hash];
use[std::crypto::ct];
use[std::crypto::error as crypto_error];
use[std::text::idna];

const RECORD_HEADER: i64 = 5;
const MAX_RECORD: i64    = 16640;
const MAX_PLAINTEXT: i64 = 16384;
// Record scratch lives on the heap, not the stack: an async TLS stream runs
// on task stacks, and a record plus its plaintext is ~33 KiB.
const RX_RECORD_CAP: i64      = 16645;
const RX_PLAIN_CAP: i64       = 16640;
const RX_BLOCK: i64           = 16384 + 16645 + 16640;
const TX_RECORD_CAP: i64      = 16405;
const MAX_HANDSHAKE: i64      = 262144;
const TRANSCRIPT_CAP: i64     = 262144;
const DER_CAP: i64            = 524288;
const CERT_CAP: i64           = 512;
const CONTENT_CCS: u8         = 20;
const CONTENT_ALERT: u8       = 21;
const CONTENT_HANDSHAKE: u8   = 22;
const CONTENT_APPLICATION: u8 = 23;

errset TlsError {
    InvalidHost;
    ConnectFailed;
    Timeout;
    Io;
    Truncated;
    Malformed;
    Unsupported;
    Protocol;
    Alert;
    Certificate;
    CertificateVerify;
    Finished;
    ServerHelloRead;
    KeyAgreement;
    KeySchedule;
    EncryptedExtensionsRead;
    EncryptedExtensionsParse;
    CertificateMessageRead;
    CertificateVerifyRead;
    ServerFinishedRead;
    BufferTooSmall;
    OutOfMemory;
    Closed;
    Canceled;
}

private func read_u16[b: slice[u8], at: i64] return[u16] {
    return ((b[at] as u16) << 8) | (b[at + 1] as u16);
}

private func read_u24[b: slice[u8], at: i64] return[i64] {
    return (((b[at] as i64) << 16) | ((b[at + 1] as i64) << 8) | (b[at + 2] as i64));
}

private func put_u16[b: mut slice[u8], at: i64, v: u16] {
    set b[at]     = (v >> 8) as u8;
    set b[at + 1] = (v & 255) as u8;
}

private func put_u24[b: mut slice[u8], at: i64, v: i64] {
    set b[at]     = ((v >> 16) & 255) as u8;
    set b[at + 1] = ((v >> 8) & 255) as u8;
    set b[at + 2] = (v & 255) as u8;
}

private func read_exact[s: mut tcp::TcpStream, out: mut slice[u8]] return[i64!TlsError] {
    match s.read_exact[out] {
        Ok[n] => { return Ok[n]; },
        Err[e] => {
            if[e == error::IOError.UnexpectedEof] { return Err[TlsError.Truncated]; };
            if[e == error::IOError.Timeout || e == error::IOError.WouldBlock] { return Err[TlsError.Timeout]; };
            return Err[TlsError.Io];
        },
    };
}

private func crypto_len[result: i64!crypto_error::CryptoError] return[i64!TlsError] {
    match result {
        Ok[n] => { return Ok[n]; },
        Err[e] => { return Err[TlsError.Protocol]; },
    };
}

// Close the connected socket on every handshake-stage failure. swap leaves an
// inert descriptor in the caller's slot, so there is no double close.
private func close_tcp[s: mut tcp::TcpStream] {
    s.close[];
}

private func close_on_tls_error[
    stream: mut tcp::TcpStream,
    result: i64!TlsError,
] return[i64!TlsError] {
    match result {
        Ok[n] => { return Ok[n]; },
        Err[e] => { close_tcp[stream]; return Err[e]; },
    };
}

private func close_on_crypto_error[
    stream: mut tcp::TcpStream,
    result: i64!crypto_error::CryptoError,
] return[i64!TlsError] {
    match result {
        Ok[n] => { return Ok[n]; },
        Err[e] => { close_tcp[stream]; return Err[TlsError.Protocol]; },
    };
}

private func write_all[s: mut tcp::TcpStream, data: slice[u8]] return[i64!TlsError] {
    match s.write_all[data] {
        Ok[n] => { return Ok[n]; },
        Err[e] => {
            if[e == error::IOError.Timeout || e == error::IOError.WouldBlock] { return Err[TlsError.Timeout]; };
            return Err[TlsError.Io];
        },
    };
}

private func tls_io_error[e: TlsError] return[error::IOError] {
    return match e {
        Timeout => error::IOError.Timeout,
        Canceled => error::IOError.Canceled,
        Truncated => error::IOError.UnexpectedEof,
        Closed => error::IOError.BrokenPipe,
        _ => error::IOError.Other,
    };
}

private func read_exact_on[
    rt: noescape concurrency::runtime,
    s: mut tcp::TcpStream,
    out: mut slice[u8],
    deadline_ns: i64,
] return[i64!TlsError] {
    match async::read_exact[addr[s], rt, out, deadline_ns] {
        Ok[n] => { return Ok[n]; },
        Err[e] => {
            if[e == error::IOError.Timeout] { return Err[TlsError.Timeout]; };
            if[e == error::IOError.Canceled] { return Err[TlsError.Canceled]; };
            if[e == error::IOError.UnexpectedEof] { return Err[TlsError.Truncated]; };
            return Err[TlsError.Io];
        },
    };
}

private func write_all_on[
    rt: noescape concurrency::runtime,
    s: mut tcp::TcpStream,
    data: slice[u8],
    deadline_ns: i64,
] return[i64!TlsError] {
    match async::write_all[addr[s], rt, data, deadline_ns] {
        Ok[n] => { return Ok[n]; },
        Err[e] => {
            if[e == error::IOError.Timeout] { return Err[TlsError.Timeout]; };
            if[e == error::IOError.Canceled] { return Err[TlsError.Canceled]; };
            return Err[TlsError.Io];
        },
    };
}

private func append_bytes[out: mut slice[u8], used: i64, data: slice[u8]] return[i64] {
    if[used < 0 || used + (data.len as i64) > (out.len as i64)] { return 0 - 1; };
    over[i = 0 until data.len] { set out[(used as u64) + i] = data[i]; };
    return used + (data.len as i64);
}

private func pending_consume[pending: mut slice[u8], used: i64, n: i64] return[i64] {
    if[n < 0 || n > used] { return 0 - 1; };
    expr left = used - n;
    over[i = 0 until (left as u64)] { set pending[i] = pending[(n as u64) + i]; };
    return left;
}

store HandshakeRead {
    message_len: i64;
    pending_len: i64;
    ccs_seen:    bool;
}

// Read one complete handshake message, retaining any later messages from the
// same TLS record in `pending`. `traffic` is only used after ServerHello.
private func read_handshake[
    rt: noescape concurrency::runtime,
    deadline_ns: i64,
    stream: mut tcp::TcpStream,
    traffic: mut tls13::TrafficKey,
    encrypted: bool,
    ccs_seen: bool,
    pending: mut slice[u8],
    pending_len: i64,
    record: mut slice[u8],
    plain: mut slice[u8],
] return[HandshakeRead!TlsError] {
    mut plen     = pending_len;
    mut seen_ccs = ccs_seen;
    limit {
        if[plen >= 4] {
            expr body_len = read_u24[pending, 1];
            if[body_len < 0 || body_len + 4 > (pending.len as i64)] { return Err[TlsError.BufferTooSmall]; };
            if[plen >= body_len + 4] { return Ok[HandshakeRead[
                message_len = body_len + 4,
                pending_len = plen,
                ccs_seen = seen_ccs,
            ]]; };
        };
        if[record.len < (RECORD_HEADER as u64) || plain.len < (MAX_RECORD as u64)] {
            return Err[TlsError.BufferTooSmall];
        };
        read_exact_on[rt, stream, record[0 until 5], deadline_ns]?;
        expr length = read_u16[record, 3] as i64;
        if[length < 1 || length > MAX_RECORD || length + 5 > (record.len as i64)] {
            return Err[TlsError.Malformed];
        };
        read_exact_on[rt, stream, record[5 until ((length + 5) as u64)], deadline_ns]?;
        expr version = read_u16[record, 1];
        if[version != 0x0303 && version != 0x0301] { return Err[TlsError.Protocol]; };
        if[record[0] == CONTENT_CCS] {
            if[seen_ccs || length != 1 || record[5] != 1] { return Err[TlsError.Protocol]; };
            set seen_ccs = true;
            continue;
        };
        mut got: i64 = 0;
        if[encrypted] {
            if[record[0] != CONTENT_APPLICATION || version != 0x0303] { return Err[TlsError.Protocol]; };
            mut kind: array[u8, 1];
            match tls13::record_open[traffic, record[0 until ((length + 5) as u64)], plain, kind[..]] {
                Ok[n] => {
                    if[kind[0] != CONTENT_HANDSHAKE] { return Err[TlsError.Protocol]; };
                    set got = n;
                },
                Err[e] => { return Err[TlsError.Protocol]; },
            };
        } else {
            if[record[0] == CONTENT_ALERT] { return Err[TlsError.Alert]; };
            if[record[0] != CONTENT_HANDSHAKE] { return Err[TlsError.Protocol]; };
            over[i = 0 until (length as u64)] { set plain[i] = record[5 + i]; };
            set got = length;
        };
        if[got == 0] { return Err[TlsError.Protocol]; };
        expr next_pending = append_bytes[pending, plen, plain[0 until (got as u64)]];
        if[next_pending < 0] { return Err[TlsError.BufferTooSmall]; };
        set plen = next_pending;
    };
    return Err[TlsError.Protocol];
}

// Deadline expiry and cancellation keep their identity through the
// handshake; other read failures report the stage that failed.
private func stage_error[e: TlsError, stage: TlsError] return[TlsError] {
    if[e == TlsError.Timeout || e == TlsError.Canceled] { return e; };
    return stage;
}

private func append_transcript[transcript: mut slice[u8], used: i64, message: slice[u8]] return[i64!TlsError] {
    expr next = append_bytes[transcript, used, message];
    if[next < 0] { return Err[TlsError.BufferTooSmall]; };
    return Ok[next];
}

private func consume_handshake[pending: mut slice[u8], used: i64, n: i64] return[i64!TlsError] {
    expr next = pending_consume[pending, used, n];
    if[next < 0] { return Err[TlsError.Protocol]; };
    return Ok[next];
}

private func put_two[out: mut slice[u8], at: i64, value: i64] {
    set out[at]     = (48 + value / 10) as u8;
    set out[at + 1] = (48 + value % 10) as u8;
}

private func put_four[out: mut slice[u8], at: i64, value: i64] {
    set out[at]     = (48 + value / 1000) as u8;
    set out[at + 1] = (48 + (value / 100) % 10) as u8;
    set out[at + 2] = (48 + (value / 10) % 10) as u8;
    set out[at + 3] = (48 + value % 10) as u8;
}

// x509::Options.now is a 15-byte UTC GeneralizedTime without separators.
private func utc_now[out: mut slice[u8]] return[bool] {
    if[out.len < 15] { return false; };
    expr epoch = clock::now[];
    mut days   = epoch / 86400;
    mut rem    = epoch % 86400;
    if[rem < 0] { set days -= 1; set rem += 86400; };
    expr z    = days + 719468;
    expr era  = z / 146097;
    expr doe  = z - era * 146097;
    expr yoe  = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    mut year  = yoe + era * 400;
    expr doy  = doe - (365 * yoe + yoe / 4 - yoe / 100);
    expr mp   = (5 * doy + 2) / 153;
    expr day  = doy - (153 * mp + 2) / 5 + 1;
    mut month = mp + 3;
    if[mp >= 10] { set month = mp - 9; };
    if[month <= 2] { set year += 1; };
    if[year < 1 || year > 9999] { return false; };
    expr hour   = rem / 3600;
    expr minute = (rem % 3600) / 60;
    expr second = rem % 60;
    put_four[out, 0, year];
    put_two[out, 4, month];
    put_two[out, 6, day];
    put_two[out, 8, hour];
    put_two[out, 10, minute];
    put_two[out, 12, second];
    set out[14] = 90;
    return true;
}

private func verify_peer_chain[
    hostname: str,
    roots_pem: str,
    der: mut slice[u8],
    der_used: i64,
    certs: mut slice[x509::Certificate],
    peer_count: i64,
] return[i64!TlsError] {
    mut root_count: i64 = 0;
    match x509::parse_pem_bundle_append[roots_pem, der, der_used, certs, peer_count] {
        Ok[n] => { set root_count = n; },
        Err[e] => { return Err[TlsError.Certificate]; },
    };
    if[root_count < 1] { return Err[TlsError.Certificate]; };
    over[i = 0 until (root_count as u64)] {
        set certs[(peer_count as u64) + i].trusted = true;
    };
    mut now_bytes: array[u8, 16];
    if[!utc_now[now_bytes[..]]] { return Err[TlsError.Certificate]; };
    mut opts         = x509::options[now_bytes[0 until 15] as str];
    set opts.host    = hostname;
    set opts.purpose = x509::Purpose.ServerAuth;
    expr status      = x509::verify[der, certs, peer_count + root_count, opts];
    if[status != x509::Status.Valid] { return Err[TlsError.Certificate]; };
    return Ok[root_count];
}

// TLS 1.3 CertificateVerify parser: scheme || opaque16 signature.
private func verify_server_certificate_signature[
    message: slice[u8],
    transcript: slice[u8],
    der: slice[u8],
    leaf: x509::Certificate,
] return[bool] {
    if[message.len < 8 || message[0] != 15 || read_u24[message, 1] != (message.len as i64) - 4] {
        return false;
    };
    expr scheme  = read_u16[message, 4];
    expr sig_len = read_u16[message, 6] as i64;
    if[sig_len < 1 || sig_len + 8 != (message.len as i64)] { return false; };
    mut th: array[u8, 32];
    hash::digest[hash::Algorithm.Sha256, transcript, th[..]];
    mut signed: array[u8, 160];
    match tls13::certificate_verify_input[th[..], signed[..]] {
        Ok[n] => {
            return tls13::verify_certificate_verify[
                scheme,
                signed[0 until (n as u64)],
                message[8 until (message.len as u64)],
                der,
                leaf,
            ];
        },
        Err[e] => { return false; },
    };
}

private @unsafe func tls_rx_store[base: i64, index: i64, value: u8] {
    expr bytes       = bitcast[base, ptr[u8]];
    set bytes[index] = value;
}

private @unsafe func tls_rx_load[base: i64, index: i64] return[u8] {
    expr bytes = bitcast[base, ptr[u8]];
    return bytes[index];
}

store[async::AsyncStream] TlsStream {
    mut tcp:       own tcp::TcpStream;
    mut read_key:  tls13::TrafficKey;
    mut write_key: tls13::TrafficKey;
    mut rx_addr:   i64; // RX_BLOCK: plaintext | record scratch | open scratch
    mut tx_addr:   i64; // TX_RECORD_CAP seal scratch (writes may overlap reads)
    mut rx_len:    i64;
    mut rx_at:     i64;
    mut rx_closed: bool;
    mut tx_closed: bool;

    // AsyncStream plaintext read. One absolute deadline covers every TLS
    // record header/body and any KeyUpdate response triggered while reading.
    op read_deadline[
        self: TlsStream,
        rt: noescape concurrency::runtime,
        out: mut slice[u8],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        if[self.rx_closed || out.len == 0] { return Ok[0]; };
        if[self.rx_at < self.rx_len] {
            expr available = self.rx_len - self.rx_at;
            mut take       = out.len as i64;
            if[take > available] { set take = available; };
            over[i = 0 until (take as u64)] {
                @unsafe { set out[i] = tls_rx_load[self.rx_addr, self.rx_at + (i as i64)]; };
            };
            set self.rx_at += take;
            return Ok[take];
        };
        set self.rx_len = 0;
        set self.rx_at  = 0;
        mut record: mut slice[u8];
        mut plain: mut slice[u8];
        @unsafe {
            set record = view[bitcast[self.rx_addr + MAX_PLAINTEXT, ptr[u8]], RX_RECORD_CAP];
            set plain  = view[bitcast[self.rx_addr + MAX_PLAINTEXT + RX_RECORD_CAP, ptr[u8]], RX_PLAIN_CAP];
        };
        limit {
            mut kind: array[u8, 1];
            match read_exact_on[rt, self.tcp, record[0 until 5], deadline_ns] {
                Ok[n] => {},
                Err[e] => { return Err[tls_io_error[e]]; },
            };
            expr length = read_u16[record, 3] as i64;
            if[record[0] != CONTENT_APPLICATION || read_u16[record, 1] != 0x0303 ||
                length < 17 || length > MAX_RECORD] { return Err[error::IOError.Other]; };
            match read_exact_on[rt, self.tcp, record[5 until ((length + 5) as u64)], deadline_ns] {
                Ok[n] => {},
                Err[e] => { return Err[tls_io_error[e]]; },
            };
            expr n = match tls13::record_open[
                self.read_key,
                record[0 until ((length + 5) as u64)],
                plain[..],
                kind[..],
            ] {
                Ok[v] => v,
                Err[e] => { return Err[error::IOError.Other]; },
            };
            if[kind[0] == CONTENT_APPLICATION] {
                if[n == 0] { continue; };
                if[n > MAX_PLAINTEXT] { return Err[error::IOError.Other]; };
                over[i = 0 until (n as u64)] { @unsafe { tls_rx_store[self.rx_addr, i as i64, plain[i]]; }; };
                set self.rx_len = n;
                mut take        = out.len as i64;
                if[take > n] { set take = n; };
                over[i = 0 until (take as u64)] { @unsafe { set out[i] = tls_rx_load[self.rx_addr, i as i64]; }; };
                set self.rx_at = take;
                return Ok[take];
            } elif[kind[0] == CONTENT_ALERT] {
                if[n != 2] { return Err[error::IOError.Other]; };
                if[plain[1] == 0] {
                    set self.rx_closed = true;
                    return Ok[0];
                };
                return Err[error::IOError.Other];
            } elif[kind[0] == CONTENT_HANDSHAKE] {
                mut at: i64 = 0;
                limit[at < n] {
                    if[at + 4 > n] { return Err[error::IOError.Other]; };
                    expr body  = read_u24[plain, at + 1];
                    expr total = body + 4;
                    if[body < 0 || at + total > n] { return Err[error::IOError.Other]; };
                    if[plain[at] == 4] {
                        // NewSessionTicket: parse its frame and ignore it.
                    } elif[plain[at] == 24] {
                        if[body != 1 || plain[at + 4] > 1] { return Err[error::IOError.Other]; };
                        expr request_update = plain[at + 4];
                        if[request_update == 1] {
                            mut key_update: array[u8, 5];
                            set key_update[0] = 24;
                            set key_update[3] = 1;
                            set key_update[4] = 0;
                            mut response: array[u8, 64];
                            expr rn = match tls13::record_seal[
                                self.write_key,
                                CONTENT_HANDSHAKE,
                                key_update[..],
                                response[..],
                            ] {
                                Ok[v] => v,
                                Err[e] => { return Err[error::IOError.Other]; },
                            };
                            match write_all_on[rt, self.tcp, response[0 until (rn as u64)], deadline_ns] {
                                Ok[k] => {},
                                Err[e] => { return Err[tls_io_error[e]]; },
                            };
                            match self.write_key.update[] {
                                Ok[k] => {},
                                Err[e] => { return Err[error::IOError.Other]; },
                            };
                        };
                        match self.read_key.update[] {
                            Ok[k] => {},
                            Err[e] => { return Err[error::IOError.Other]; },
                        };
                    } else {
                        return Err[error::IOError.Other];
                    };
                    set at += total;
                };
                continue;
            } else {
                return Err[error::IOError.Other];
            };
        };
        return Err[error::IOError.Other];
    }

    // AsyncStream plaintext write. A single deadline spans record sealing
    // and every partial socket write across the entire application payload.
    op write_deadline[
        self: TlsStream,
        rt: noescape concurrency::runtime,
        data: slice[u8],
        deadline_ns: i64,
    ] return[i64!error::IOError] {
        if[self.tx_closed] { return Err[error::IOError.BrokenPipe]; };
        mut done: i64 = 0;
        expr total    = data.len as i64;
        limit[done < total] {
            mut take = total - done;
            if[take > 16383] { set take = 16383; };
            mut record: mut slice[u8];
            @unsafe { set record = view[bitcast[self.tx_addr, ptr[u8]], TX_RECORD_CAP]; };
            expr n = match tls13::record_seal[
                self.write_key,
                CONTENT_APPLICATION,
                data[(done as u64) until ((done + take) as u64)],
                record[..],
            ] {
                Ok[v] => v,
                Err[e] => { return Err[error::IOError.Other]; },
            };
            match write_all_on[rt, self.tcp, record[0 until (n as u64)], deadline_ns] {
                Ok[k] => {},
                Err[e] => { return Err[tls_io_error[e]]; },
            };
            set done += take;
        };
        return Ok[done];
    }

    // Read application plaintext. Authenticated close_notify is EOF; a raw
    // TCP EOF is a truncation error, not a successful end of the TLS stream.
    op read[self: TlsStream, out: mut slice[u8]] return[i64!TlsError] {
        if[self.rx_closed] { return Ok[0]; };
        if[out.len == 0] { return Ok[0]; };
        if[self.rx_at < self.rx_len] {
            expr available = self.rx_len - self.rx_at;
            mut take       = out.len as i64;
            if[take > available] { set take = available; };
            over[i = 0 until (take as u64)] {
                @unsafe { set out[i] = tls_rx_load[self.rx_addr, self.rx_at + (i as i64)]; };
            };
            set self.rx_at += take;
            return Ok[take];
        };
        set self.rx_len = 0;
        set self.rx_at  = 0;
        mut record: mut slice[u8];
        mut plain: mut slice[u8];
        @unsafe {
            set record = view[bitcast[self.rx_addr + MAX_PLAINTEXT, ptr[u8]], RX_RECORD_CAP];
            set plain  = view[bitcast[self.rx_addr + MAX_PLAINTEXT + RX_RECORD_CAP, ptr[u8]], RX_PLAIN_CAP];
        };
        limit {
            mut kind: array[u8, 1];
            read_exact[self.tcp, record[0 until 5]]?;
            expr length = read_u16[record, 3] as i64;
            if[record[0] != CONTENT_APPLICATION || read_u16[record, 1] != 0x0303 ||
                length < 17 || length > MAX_RECORD] { return Err[TlsError.Protocol]; };
            read_exact[self.tcp, record[5 until ((length + 5) as u64)]]?;
            expr n = crypto_len[tls13::record_open[
                self.read_key,
                record[0 until ((length + 5) as u64)],
                plain[..],
                kind[..],
            ]]?;
            if[kind[0] == CONTENT_APPLICATION] {
                if[n == 0] { continue; };
                if[n > MAX_PLAINTEXT] { return Err[TlsError.Protocol]; };
                over[i = 0 until (n as u64)] { @unsafe { tls_rx_store[self.rx_addr, i as i64, plain[i]]; }; };
                set self.rx_len = n;
                mut take        = out.len as i64;
                if[take > n] { set take = n; };
                over[i = 0 until (take as u64)] { @unsafe { set out[i] = tls_rx_load[self.rx_addr, i as i64]; }; };
                set self.rx_at = take;
                return Ok[take];
            } elif[kind[0] == CONTENT_ALERT] {
                if[n != 2] { return Err[TlsError.Protocol]; };
                if[plain[1] == 0] {
                    set self.rx_closed = true;
                    return Ok[0];
                };
                return Err[TlsError.Alert];
            } elif[kind[0] == CONTENT_HANDSHAKE] {
                mut at: i64 = 0;
                limit[at < n] {
                    if[at + 4 > n] { return Err[TlsError.Protocol]; };
                    expr body  = read_u24[plain, at + 1];
                    expr total = body + 4;
                    if[body < 0 || at + total > n] { return Err[TlsError.Protocol]; };
                    if[plain[at] == 4] {
                        // NewSessionTicket: parse its frame and ignore it.
                    } elif[plain[at] == 24] {
                        if[body != 1 || plain[at + 4] > 1] { return Err[TlsError.Protocol]; };
                        expr request_update = plain[at + 4];
                        if[request_update == 1] {
                            mut key_update: array[u8, 5];
                            set key_update[0] = 24;
                            set key_update[3] = 1;
                            set key_update[4] = 0;
                            mut response: array[u8, 64];
                            expr rn = crypto_len[tls13::record_seal[
                                self.write_key,
                                CONTENT_HANDSHAKE,
                                key_update[..],
                                response[..],
                            ]]?;
                            write_all[self.tcp, response[0 until (rn as u64)]]?;
                            crypto_len[self.write_key.update[]]?;
                        };
                        crypto_len[self.read_key.update[]]?;
                    } else {
                        return Err[TlsError.Protocol];
                    };
                    set at += total;
                };
                continue;
            } else {
                return Err[TlsError.Protocol];
            };
        };
        return Err[TlsError.Protocol];
    }

    // Write all application bytes, split at the TLSPlaintext limit.
    op write_all[self: TlsStream, data: slice[u8]] return[i64!TlsError] {
        if[self.tx_closed] { return Err[TlsError.Closed]; };
        mut done: i64 = 0;
        expr total    = data.len as i64;
        limit[done < total] {
            mut take = total - done;
            if[take > 16383] { set take = 16383; };
            mut record: mut slice[u8];
            @unsafe { set record = view[bitcast[self.tx_addr, ptr[u8]], TX_RECORD_CAP]; };
            expr n = crypto_len[tls13::record_seal[
                self.write_key,
                CONTENT_APPLICATION,
                data[(done as u64) until ((done + take) as u64)],
                record[..],
            ]]?;
            write_all[self.tcp, record[0 until (n as u64)]]?;
            set done += take;
        };
        return Ok[done];
    }

    op write[self: TlsStream, data: slice[u8]] return[i64!TlsError] {
        return self.write_all[data];
    }

    // Set the underlying socket's blocking I/O timeout. Zero disables it.
    op set_read_timeout[self: TlsStream, timeout_ms: i64] return[i64!TlsError] {
        match self.tcp.set_read_timeout[timeout_ms] {
            Ok[n] => { return Ok[n]; },
            Err[e] => { return Err[TlsError.Io]; },
        };
    }

    op set_write_timeout[self: TlsStream, timeout_ms: i64] return[i64!TlsError] {
        match self.tcp.set_write_timeout[timeout_ms] {
            Ok[n] => { return Ok[n]; },
            Err[e] => { return Err[TlsError.Io]; },
        };
    }

    // the TCP descriptor, for waiting on it alongside others (poll)
    op raw_fd[self: TlsStream] return[i64] {
        return self.tcp.raw_fd[];
    }

    // plaintext already decrypted and not yet read: a read returns it without
    // touching the socket, so a caller polling raw_fd must drain this first
    op buffered[self: TlsStream] return[i64] {
        return self.rx_len - self.rx_at;
    }

    // A reader view for generic codecs. It borrows this TlsStream; keep the
    // stream alive and at a stable address for as long as the reader is used.
    op as_reader[self: noescape ptr[TlsStream]] return[reader::reader] {
        @unsafe {
            return reader::reader_new[bitcast[self, i64], tls_read_callback];
        };
    }

    // Send an authenticated close_notify before closing the TCP descriptor.
    op close[self: mut TlsStream] {
        if[!self.tx_closed] {
            mut alert: array[u8, 2] = [1, 0];
            mut record: array[u8, 64];
            match tls13::record_seal[self.write_key, CONTENT_ALERT, alert[..], record[..]] {
                Ok[n] => { match self.tcp.write_all[record[0 until (n as u64)]] { Ok[k] => {}, Err[e] => {}, }; },
                Err[e] => {},
            };
            set self.tx_closed = true;
        };
        expr tcp = swap[self.tcp, tcp::tcp_stream_closed[]];
        tcp.close[];
        if[self.rx_addr != 0] {
            @unsafe {
                mut rx_bytes = view[bitcast[self.rx_addr, ptr[u8]], MAX_PLAINTEXT];
                ct::zero[rx_bytes];
                heap::default_allocator[].free_addr[self.rx_addr, RX_BLOCK, 16];
            };
            set self.rx_addr = 0;
        };
        if[self.tx_addr != 0] {
            @unsafe {
                mut tx_bytes = view[bitcast[self.tx_addr, ptr[u8]], TX_RECORD_CAP];
                ct::zero[tx_bytes];
                heap::default_allocator[].free_addr[self.tx_addr, TX_RECORD_CAP, 16];
            };
            set self.tx_addr = 0;
        };
        set self.rx_closed = true;
    }
}

// reader::reader callback: impl is the address of a live TlsStream.
private @unsafe func tls_read_callback[impl: i64, dst: i64, len: i64] return[i64] {
    expr stream = bitcast[impl, ptr[TlsStream]];
    mut out     = view[bitcast[dst, ptr[u8]], len];
    match stream.read[out] {
        Ok[n] => { return n; },
        Err[e] => {
            if[e == TlsError.Timeout] { return 0 - errno::EAGAIN; };
            if[e == TlsError.Truncated] { return 0 - errno::EIO; };
            return 0 - errno::EIO;
        },
    };
}

/*
 * Connect and complete a full TLS 1.3 server-authenticated handshake using
 * the Debian-family system CA bundle. DNS names are IDNA-normalized for both
 * SNI and resolution.
 * IDNA-normalize hostname into ascii; its length.
 */
private func host_ascii_of[hostname: str, ascii: mut slice[u8]] return[i64!TlsError] {
    mut ascii_len: i64 = 0;
    match idna::to_ascii[hostname, ascii] {
        Ok[n] => { set ascii_len = n; },
        Err[e] => { return Err[TlsError.InvalidHost]; },
    };
    if[ascii_len < 1 || ascii_len > 253] { return Err[TlsError.InvalidHost]; };
    return Ok[ascii_len];
}

/*
 * Resolve and connect. Kept out of tls_connect_inner's frame: the resolver
 * chain is deep, and stack depth matters on task stacks. No
 * placeholder socket is created: a failed dummy connect must never be part
 * of the success path.
 */
private func tls_dial[
    rt: noescape concurrency::runtime,
    connect_on_rt: bool,
    hostname: str,
    port: str,
    timeout_ms: i64,
    deadline_ns: i64,
] return[own tcp::TcpStream!TlsError] {
    if[hostname.len == 0 || port.len == 0 || timeout_ms < 0] {
        return Err[TlsError.InvalidHost];
    };
    mut ascii: array[u8, 255];
    expr ascii_len  = host_ascii_of[hostname, ascii[..]]?;
    expr host_ascii = ascii[0 until (ascii_len as u64)] as str;
    mut hostport: array[u8, 320];
    mut hostport_len: i64 = 0;
    match ipnet::join_host_port[host_ascii, port, hostport[..]] {
        Ok[n] => { set hostport_len = n; },
        Err[e] => { return Err[TlsError.InvalidHost]; },
    };
    mut tcp_stream: tcp::TcpStream;
    if[connect_on_rt] {
        match dial::dial_tcp_deadline_on[rt, "tcp", hostport[0 until (hostport_len as u64)] as str, deadline_ns] {
            Ok[s] => { set tcp_stream = s; },
            Err[e] => {
                if[e == error::IOError.Timeout] { return Err[TlsError.Timeout]; };
                if[e == error::IOError.Canceled] { return Err[TlsError.Canceled]; };
                return Err[TlsError.ConnectFailed];
            },
        };
    } elif[timeout_ms > 0] {
        match dial::dial_tcp_timeout["tcp", hostport[0 until (hostport_len as u64)] as str, timeout_ms] {
            Ok[s] => { set tcp_stream = s; },
            Err[e] => {
                if[e == error::IOError.Timeout] { return Err[TlsError.Timeout]; };
                return Err[TlsError.ConnectFailed];
            },
        };
    } else {
        match dial::dial_tcp["tcp", hostport[0 until (hostport_len as u64)] as str] {
            Ok[s] => { set tcp_stream = s; },
            Err[e] => { return Err[TlsError.ConnectFailed]; },
        };
    };
    if[timeout_ms > 0] {
        match tcp_stream.set_read_timeout[timeout_ms] { Ok[n] => {}, Err[e] => { tcp_stream.close[]; return Err[TlsError.Io]; } };
        match tcp_stream.set_write_timeout[timeout_ms] { Ok[n] => {}, Err[e] => { tcp_stream.close[]; return Err[TlsError.Io]; } };
    };
    return Ok[tcp_stream];
}

// Progress through the server's handshake flight: bytes buffered in
// `pending`, bytes appended to the transcript, and whether a middlebox
// ChangeCipherSpec has been skipped.
store HandshakeState {
    mut pending_len:    i64;
    mut transcript_len: i64;
    mut ccs_seen:       bool;
}

// Read the next handshake message into the front of `pending` and return its
// length. Closes the stream on failure; `stage` names the failing read.
private func next_message[
    rt: noescape concurrency::runtime,
    deadline_ns: i64,
    tcp_stream: mut tcp::TcpStream,
    key: mut tls13::TrafficKey,
    encrypted: bool,
    hs: mut HandshakeState,
    pending: mut slice[u8],
    record: mut slice[u8],
    plain: mut slice[u8],
    stage: TlsError,
] return[i64!TlsError] {
    match read_handshake[
        rt,
        deadline_ns,
        tcp_stream,
        key,
        encrypted,
        hs.ccs_seen,
        pending,
        hs.pending_len,
        record,
        plain,
    ] {
        Ok[v] => {
            set hs.pending_len = v.pending_len;
            set hs.ccs_seen    = v.ccs_seen;
            return Ok[v.message_len];
        },
        Err[e] => { tcp_stream.close[]; return Err[stage_error[e, stage]]; },
    };
}

// Append the current `msg_len`-byte message to the transcript and drop it
// from `pending`. Closes the stream on failure.
private func absorb_message[
    tcp_stream: mut tcp::TcpStream,
    hs: mut HandshakeState,
    transcript: mut slice[u8],
    pending: mut slice[u8],
    msg_len: i64,
] return[i64!TlsError] {
    set hs.transcript_len = close_on_tls_error[
        tcp_stream,
        append_transcript[transcript, hs.transcript_len, pending[0 until (msg_len as u64)]],
    ]?;
    set hs.pending_len = close_on_tls_error[tcp_stream, consume_handshake[pending, hs.pending_len, msg_len]]?;
    return Ok[msg_len];
}

// X25519 agreement and the handshake key schedule; wipes the ephemeral
// private key and shared secret on every path.
private func derive_handshake_schedule[
    tcp_stream: mut tcp::TcpStream,
    hello: tls13::ClientHello,
    server_hello: tls13::ServerHello,
    transcript: slice[u8],
    schedule: mut tls13::KeySchedule,
] return[i64!TlsError] {
    mut shared: array[u8, 32];
    match tls13::shared_secret[hello, server_hello, shared[..]] {
        Ok[n] => {},
        Err[e] => { ct::zero[hello.private_key[..]]; tcp_stream.close[]; return Err[TlsError.KeyAgreement]; },
    };
    ct::zero[hello.private_key[..]];
    match tls13::handshake_key_schedule[shared[..], transcript, schedule] {
        Ok[n] => {}, Err[e] => { ct::zero[shared[..]]; tcp_stream.close[]; return Err[TlsError.KeySchedule]; },
    };
    ct::zero[shared[..]];
    return Ok[0];
}

// Seal and send client Finished (handshake keys, transcript through server
// Finished), then wipe the handshake-stage secrets.
private func send_client_finished[
    rt: noescape concurrency::runtime,
    deadline_ns: i64,
    tcp_stream: mut tcp::TcpStream,
    schedule: mut tls13::KeySchedule,
    client_hs_key: mut tls13::TrafficKey,
    transcript: slice[u8],
] return[i64!TlsError] {
    mut th: array[u8, 32];
    hash::digest[hash::Algorithm.Sha256, transcript, th[..]];
    mut verify: array[u8, 32];
    close_on_crypto_error[tcp_stream, tls13::finished_verify_data[schedule.client_handshake[..], th[..], verify[..]]]?;
    mut client_finished: array[u8, 36];
    set client_finished[0] = 20;
    set client_finished[3] = 32;
    over[i = 0 until 32] { set client_finished[4 + i] = verify[i]; };
    mut finish_record: array[u8, 128];
    expr finish_record_len = close_on_crypto_error[tcp_stream, tls13::record_seal[
        client_hs_key,
        CONTENT_HANDSHAKE,
        client_finished[..],
        finish_record[..],
    ]]?;
    match write_all_on[rt, tcp_stream, finish_record[0 until (finish_record_len as u64)], deadline_ns] {
        Ok[n] => {}, Err[e] => { tcp_stream.close[]; return Err[e]; },
    };
    ct::zero[verify[..]];
    ct::zero[schedule.early_secret[..]];
    ct::zero[schedule.handshake_secret[..]];
    ct::zero[schedule.master_secret[..]];
    ct::zero[schedule.client_handshake[..]];
    ct::zero[schedule.server_handshake[..]];
    return Ok[0];
}

// Wrap a handshaken connection: allocate the record buffers.
private func tls_stream_of[
    tcp_in: own tcp::TcpStream,
    read_key: tls13::TrafficKey,
    write_key: tls13::TrafficKey,
] return[own TlsStream!TlsError] {
    mut tcp_stream = tcp_in;
    mut allocator  = heap::default_allocator[];
    mut rx_addr = match allocator.alloc_addr[RX_BLOCK, 16] {
        Ok[p] => p,
        Err[e] => { tcp_stream.close[]; return Err[TlsError.OutOfMemory]; },
    };
    mut tx_addr = match allocator.alloc_addr[TX_RECORD_CAP, 16] {
        Ok[p] => p,
        Err[e] => {
            @unsafe { allocator.free_addr[rx_addr, RX_BLOCK, 16]; };
            tcp_stream.close[];
            return Err[TlsError.OutOfMemory];
        },
    };
    return Ok[TlsStream[
        tcp = tcp_stream,
        read_key = read_key,
        write_key = write_key,
        rx_addr = rx_addr,
        tx_addr = tx_addr,
        rx_len = 0,
        rx_at = 0,
        rx_closed = false,
        tx_closed = false,
    ]];
}

// EncryptedExtensions, the certificate chain (validated against roots_pem
// for host_ascii) and CertificateVerify, which binds the leaf key to the
// transcript. Closes the stream on failure.
private func read_server_auth[
    rt: noescape concurrency::runtime,
    deadline_ns: i64,
    tcp_stream: mut tcp::TcpStream,
    server_hs_key: mut tls13::TrafficKey,
    hs: mut HandshakeState,
    host_ascii: str,
    roots_pem: str,
    transcript: mut slice[u8],
    pending: mut slice[u8],
    der: mut slice[u8],
    certs: mut slice[x509::Certificate],
    record: mut slice[u8],
    plain: mut slice[u8],
] return[i64!TlsError] {
    expr ee_len = next_message[
        rt,
        deadline_ns,
        tcp_stream,
        server_hs_key,
        true,
        hs,
        pending,
        record,
        plain,
        TlsError.EncryptedExtensionsRead,
    ]?;
    if[pending[0] != 8] { tcp_stream.close[]; return Err[TlsError.Protocol]; };
    match tls13::parse_encrypted_extensions[pending[0 until (ee_len as u64)]] {
        Ok[n] => {}, Err[e] => { tcp_stream.close[]; return Err[TlsError.EncryptedExtensionsParse]; },
    };
    absorb_message[tcp_stream, hs, transcript, pending, ee_len]?;

    // Certificate chain.
    expr cert_msg_len = next_message[
        rt,
        deadline_ns,
        tcp_stream,
        server_hs_key,
        true,
        hs,
        pending,
        record,
        plain,
        TlsError.CertificateMessageRead,
    ]?;
    if[pending[0] != 11] { tcp_stream.close[]; return Err[TlsError.Protocol]; };
    mut cert_info = match tls13::parse_certificate_message[pending[0 until (cert_msg_len as u64)], der, 0, certs] {
        Ok[v] => v,
        Err[e] => { tcp_stream.close[]; return Err[TlsError.Certificate]; },
    };
    absorb_message[tcp_stream, hs, transcript, pending, cert_msg_len]?;
    close_on_tls_error[
        tcp_stream,
        verify_peer_chain[host_ascii, roots_pem, der, cert_info.used, certs, cert_info.count],
    ]?;

    // CertificateVerify authenticates the transcript and the leaf key.
    expr cv_len = next_message[
        rt,
        deadline_ns,
        tcp_stream,
        server_hs_key,
        true,
        hs,
        pending,
        record,
        plain,
        TlsError.CertificateVerifyRead,
    ]?;
    if[pending[0] != 15 || !verify_server_certificate_signature[pending[0 until (cv_len as u64)], transcript[0 until (hs.transcript_len as u64)], der, certs[0]]] {
        tcp_stream.close[]; return Err[TlsError.CertificateVerify];
    };
    absorb_message[tcp_stream, hs, transcript, pending, cv_len]?;
    return Ok[0];
}

// Ask the proxy on the other end of s to tunnel: send its CONNECT request and
// read the reply's head, one byte at a time so nothing of the tunnel is taken.
private func open_tunnel[
    rt: noescape concurrency::runtime,
    s: mut tcp::TcpStream,
    request: slice[u8],
    deadline_ns: i64,
] return[i64!TlsError] {
    write_all_on[rt, s, request, deadline_ns]?;
    mut head: array[u8, 4096];
    mut n = 0;
    limit[n < 4096] {
        read_exact_on[rt, s, head[n until n + 1], deadline_ns]?;
        set n += 1;
        if[n >= 4 && head[n - 4] == 13 && head[n - 3] == 10 && head[n - 2] == 13 && head[n - 1] == 10] {
            break;
        };
    };
    // "HTTP/1.x 2.."
    if[n < 13 || head[0] != 72 || head[8] != 32 || head[9] != 50] {
        return Err[TlsError.ConnectFailed];
    };
    return Ok[n];
}

private func tls_connect_inner[
    rt: noescape concurrency::runtime,
    tcp_in: own tcp::TcpStream,
    tunnel: slice[u8],
    hostname: str,
    deadline_ns: i64,
    roots_pem: str,
    transcript: mut slice[u8],
    pending: mut slice[u8],
    der: mut slice[u8],
    certs: mut slice[x509::Certificate],
    record: mut slice[u8],
    plain: mut slice[u8],
] return[own TlsStream!TlsError] {
    mut tcp_stream = tcp_in;
    mut ascii: array[u8, 255];
    expr ascii_len = match host_ascii_of[hostname, ascii[..]] {
        Ok[n] => n,
        Err[e] => { tcp_stream.close[]; return Err[e]; },
    };
    expr host_ascii = ascii[0 until (ascii_len as u64)] as str;
    if[tunnel.len > 0] {
        match open_tunnel[rt, tcp_stream, tunnel, deadline_ns] {
            Ok[n] => {}, Err[e] => { tcp_stream.close[]; return Err[e]; },
        };
    };
    mut client_wire: array[u8, 1024];
    mut hello = match tls13::build_client_hello[host_ascii, client_wire[..]] {
        Ok[h] => h,
        Err[e] => { tcp_stream.close[]; return Err[TlsError.Malformed]; },
    };
    match write_all_on[rt, tcp_stream, client_wire[0 until (hello.message_len as u64)], deadline_ns] {
        Ok[n] => {}, Err[e] => { tcp_stream.close[]; return Err[e]; },
    };
    mut hs = HandshakeState[pending_len = 0, transcript_len = 0, ccs_seen = false];
    set hs.transcript_len = close_on_tls_error[tcp_stream, append_transcript[
        transcript,
        0,
        client_wire[5 until (hello.message_len as u64)],
    ]]?;

    // ServerHello.
    mut empty_traffic = tls13::traffic_key[];
    expr sh_len = next_message[
        rt,
        deadline_ns,
        tcp_stream,
        empty_traffic,
        false,
        hs,
        pending,
        record,
        plain,
        TlsError.ServerHelloRead,
    ]?;
    if[pending[0] != 2] { tcp_stream.close[]; return Err[TlsError.Unsupported]; };
    mut server_hello = match tls13::parse_server_hello[pending[0 until (sh_len as u64)], hello.session_id[..]] {
        Ok[v] => v,
        Err[e] => { tcp_stream.close[]; return Err[TlsError.Unsupported]; },
    };
    absorb_message[tcp_stream, hs, transcript, pending, sh_len]?;
    mut schedule = tls13::key_schedule[];
    derive_handshake_schedule[
        tcp_stream,
        hello,
        server_hello,
        transcript[0 until (hs.transcript_len as u64)],
        schedule,
    ]?;
    mut server_hs_key = tls13::traffic_key[];
    mut client_hs_key = tls13::traffic_key[];
    close_on_crypto_error[tcp_stream, tls13::derive_traffic_key[schedule.server_handshake[..], server_hs_key]]?;
    close_on_crypto_error[tcp_stream, tls13::derive_traffic_key[schedule.client_handshake[..], client_hs_key]]?;

    read_server_auth[
        rt,
        deadline_ns,
        tcp_stream,
        server_hs_key,
        hs,
        host_ascii,
        roots_pem,
        transcript,
        pending,
        der,
        certs,
        record,
        plain,
    ]?;

    // Server Finished is checked against the transcript before it is appended.
    expr fin_len = next_message[
        rt,
        deadline_ns,
        tcp_stream,
        server_hs_key,
        true,
        hs,
        pending,
        record,
        plain,
        TlsError.ServerFinishedRead,
    ]?;
    if[!tls13::verify_finished_message[pending[0 until (fin_len as u64)], schedule.server_handshake[..], transcript[0 until (hs.transcript_len as u64)]]] {
        tcp_stream.close[]; return Err[TlsError.Finished];
    };
    absorb_message[tcp_stream, hs, transcript, pending, fin_len]?;

    // Application traffic secrets are derived after server Finished.
    close_on_crypto_error[
        tcp_stream,
        tls13::application_key_schedule[schedule, transcript[0 until (hs.transcript_len as u64)]],
    ]?;
    mut client_app_key = tls13::traffic_key[];
    mut server_app_key = tls13::traffic_key[];
    close_on_crypto_error[tcp_stream, tls13::derive_traffic_key[schedule.client_application[..], client_app_key]]?;
    close_on_crypto_error[tcp_stream, tls13::derive_traffic_key[schedule.server_application[..], server_app_key]]?;
    send_client_finished[
        rt,
        deadline_ns,
        tcp_stream,
        schedule,
        client_hs_key,
        transcript[0 until (hs.transcript_len as u64)],
    ]?;
    return tls_stream_of[tcp_stream, server_app_key, client_app_key];
}

// Allocate bounded handshake scratch on the heap. Keeping the multi-hundred
// KiB buffers out of local array initializers also keeps RV64 function code
// within the JAL relocation range.
private func tls_connect_alloc[
    rt: noescape concurrency::runtime,
    connect_on_rt: bool,
    hostname: str,
    port: str,
    timeout_ms: i64,
    deadline_ns: i64,
    roots_pem: str,
    via: Via,
] return[own TlsStream!TlsError] {
    mut dial_host = hostname;
    mut dial_port = port;
    if[via.host.len > 0] {
        set dial_host = via.host;
        set dial_port = via.port;
    };
    mut a = heap::default_allocator[];
    match alloc_slice[u8][a, TRANSCRIPT_CAP] {
        Ok[transcript] => {
            match alloc_slice[u8][a, MAX_HANDSHAKE] {
                Ok[pending] => {
                    match alloc_slice[u8][a, DER_CAP] {
                        Ok[der] => {
                            match alloc_slice[x509::Certificate][a, CERT_CAP] {
                                Ok[certs] => {
                                    mut scratch = match alloc_slice[u8][a, RX_RECORD_CAP + RX_PLAIN_CAP] {
                                        Ok[b] => b,
                                        Err[e] => {
                                            free_slice[a, certs];
                                            free_slice[a, der];
                                            free_slice[a, pending];
                                            free_slice[a, transcript];
                                            return Err[TlsError.OutOfMemory];
                                        },
                                    };
                                    expr result = match tls_dial[
                                        rt,
                                        connect_on_rt,
                                        dial_host,
                                        dial_port,
                                        timeout_ms,
                                        deadline_ns,
                                    ] {
                                        Ok[tcp_stream] => tls_connect_inner[
                                            rt,
                                            tcp_stream,
                                            via.request,
                                            hostname,
                                            deadline_ns,
                                            roots_pem,
                                            transcript[..],
                                            pending[..],
                                            der[..],
                                            certs[..],
                                            scratch[0 until (RX_RECORD_CAP as u64)],
                                            scratch[(RX_RECORD_CAP as u64) until ((RX_RECORD_CAP + RX_PLAIN_CAP) as u64)],
                                        ],
                                        Err[e] => Err[e],
                                    };
                                    ct::zero[scratch[..]];
                                    free_slice[a, scratch];
                                    free_slice[a, certs];
                                    free_slice[a, der];
                                    free_slice[a, pending];
                                    free_slice[a, transcript];
                                    return result;
                                },
                                Err[e] => {
                                    free_slice[a, der];
                                    free_slice[a, pending];
                                    free_slice[a, transcript];
                                    return Err[TlsError.OutOfMemory];
                                },
                            };
                        },
                        Err[e] => {
                            free_slice[a, pending];
                            free_slice[a, transcript];
                            return Err[TlsError.OutOfMemory];
                        },
                    };
                },
                Err[e] => {
                    free_slice[a, transcript];
                    return Err[TlsError.OutOfMemory];
                },
            };
        },
        Err[e] => { return Err[TlsError.OutOfMemory]; },
    };
}

// A CONNECT proxy to reach the server through: where it listens, and the
// request (ending in a blank line) that asks it for the tunnel.
store Via {
    host:    str;
    port:    str;
    request: slice[u8];
}

private func no_via[] return[Via] {
    return Via[host = "", port = "", request = ""];
}

// tls_connect_with_roots (roots_pem "" for the system's) through a proxy
func tls_connect_via[
    via: Via,
    hostname: str,
    port: str,
    timeout_ms: i64,
    roots_pem: str,
] return[own TlsStream!TlsError] {
    if[timeout_ms < 0] { return Err[TlsError.InvalidHost]; };
    expr deadline = match async::deadline_after_ms[timeout_ms] {
        Ok[d] => d,
        Err[e] => { return Err[TlsError.InvalidHost]; },
    };
    mut blocking                  = threaded::threaded_new[];
    expr rt: concurrency::runtime = addr[blocking];
    if[roots_pem.len > 0] {
        return tls_connect_alloc[rt, false, hostname, port, timeout_ms, deadline, roots_pem, via];
    };
    match x509::load_system_ca_bundle[] {
        Ok[pem] => {
            expr result = tls_connect_alloc[rt, false, hostname, port, timeout_ms, deadline, pem, via];
            text::free[pem];
            return result;
        },
        Err[e] => { return Err[TlsError.Certificate]; },
    };
}

// the same on a runtime, under one deadline
func tls_connect_via_on[
    rt: noescape concurrency::runtime,
    via: Via,
    hostname: str,
    port: str,
    deadline_ns: i64,
    roots_pem: str,
] return[own TlsStream!TlsError] {
    if[deadline_ns < 0] { return Err[TlsError.InvalidHost]; };
    if[rt.cancel_requested[]] { return Err[TlsError.Canceled]; };
    if[roots_pem.len > 0] {
        return tls_connect_alloc[rt, true, hostname, port, 0, deadline_ns, roots_pem, via];
    };
    match x509::load_system_ca_bundle[] {
        Ok[pem] => {
            expr result = tls_connect_alloc[rt, true, hostname, port, 0, deadline_ns, pem, via];
            text::free[pem];
            return result;
        },
        Err[e] => { return Err[TlsError.Certificate]; },
    };
}

// Blocking connect + handshake. timeout_ms bounds the TCP connect, each
// later stream read/write, and (as one overall deadline) the handshake.
func tls_connect_with_roots[
    hostname: str,
    port: str,
    timeout_ms: i64,
    roots_pem: str,
] return[own TlsStream!TlsError] {
    if[timeout_ms < 0] { return Err[TlsError.InvalidHost]; };
    expr deadline = match async::deadline_after_ms[timeout_ms] {
        Ok[d] => d,
        Err[e] => { return Err[TlsError.InvalidHost]; },
    };
    // The threaded runtime waits by blocking the calling thread in ppoll, so
    // the blocking API shares the deadline-aware handshake below.
    mut blocking                  = threaded::threaded_new[];
    expr rt: concurrency::runtime = addr[blocking];
    return tls_connect_alloc[rt, false, hostname, port, timeout_ms, deadline, roots_pem, no_via[]];
}

/*
 * Runtime-backed connect + handshake: TCP connect, every handshake record
 * read/write and the client Finished suspend through rt (a task parks, its
 * thread does not). One absolute monotonic deadline (0: none) covers the
 * whole connect + handshake; a cancel request gives TlsError.Canceled.
 * Name resolution itself still runs synchronously (hosts file / DNS stub).
 */
func tls_connect_with_roots_on[
    rt: noescape concurrency::runtime,
    hostname: str,
    port: str,
    deadline_ns: i64,
    roots_pem: str,
] return[own TlsStream!TlsError] {
    if[deadline_ns < 0] { return Err[TlsError.InvalidHost]; };
    if[rt.cancel_requested[]] { return Err[TlsError.Canceled]; };
    return tls_connect_alloc[rt, true, hostname, port, 0, deadline_ns, roots_pem, no_via[]];
}

func tls_connect_on[
    rt: noescape concurrency::runtime,
    hostname: str,
    port: str,
    deadline_ns: i64,
] return[own TlsStream!TlsError] {
    match x509::load_system_ca_bundle[] {
        Ok[pem] => {
            expr result = tls_connect_with_roots_on[rt, hostname, port, deadline_ns, pem];
            text::free[pem];
            return result;
        },
        Err[e] => { return Err[TlsError.Certificate]; },
    };
}

// Connect using the platform's configured CA bundle.
func tls_connect[
    hostname: str,
    port: str,
    timeout_ms: i64,
] return[own TlsStream!TlsError] {
    match x509::load_system_ca_bundle[] {
        Ok[pem] => {
            expr result = tls_connect_with_roots[hostname, port, timeout_ms, pem];
            text::free[pem];
            return result;
        },
        Err[e] => { return Err[TlsError.Certificate]; },
    };
}
