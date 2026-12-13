/*
 * std/crypto/x509/ct — Certificate Transparency SCT checks (RFC 6962).
 */

mode[functional];

use[std::crypto::der];
use[std::crypto::sha2];
use[std::crypto::x509];

private func be[b: slice[u8], at: i64, n: i64] return[i64] {
    mut v: i64 = 0;
    over[i = 0 until (n as u64)] { set v = (v << 8) | (b[(at as u64) + i] as i64); };
    return v;
}

// the precertificate TBSCertificate: the certificate's TBS without the SCT
// list extension, with every enclosing length re-encoded
private func precert_tbs[b: slice[u8], c: Certificate, out: mut slice[u8]] return[i64] {
    if[c.x.sct_ext_len == 0 || c.x.ext_len == 0] { return 0 - 1; };
    mut tbs  = der::tlv[];
    mut wrap = der::tlv[];
    mut exts = der::tlv[];
    match der::expect[b, c.tbs_at, SEQUENCE, tbs] { Ok[x] => {}, Err[e] => { return 0 - 1; } };
    match der::expect[b, c.x.ext_at, 0xa3, wrap] { Ok[x] => {}, Err[e] => { return 0 - 1; } };
    match der::expect[b, wrap.start, SEQUENCE, exts] { Ok[x] => {}, Err[e] => { return 0 - 1; } };
    expr exts_len = exts.len - c.x.sct_ext_len;
    if[exts_len <= 0] { return 0 - 1; };
    mut seq_hdr: i64 = 2;
    if[exts_len >= 128] { set seq_hdr = 3; };
    if[exts_len >= 256] { set seq_hdr = 4; };
    expr wrap_len     = seq_hdr + exts_len;
    mut wrap_hdr: i64 = 2;
    if[wrap_len >= 128] { set wrap_hdr = 3; };
    if[wrap_len >= 256] { set wrap_hdr = 4; };
    expr head    = span[b, tbs.start, c.x.ext_at - tbs.start];
    expr tbs_len = (head.len as i64) + wrap_hdr + wrap_len;
    mut at: i64  = 0;
    mut w        = put_tl[out, at, SEQUENCE, tbs_len];
    if[w < 0] { return 0 - 1; };
    set at += w;
    set w = put_raw[out, at, head];
    if[w < 0] { return 0 - 1; };
    set at += w;
    set w = put_tl[out, at, 0xa3, wrap_len];
    if[w < 0] { return 0 - 1; };
    set at += w;
    set w = put_tl[out, at, SEQUENCE, exts_len];
    if[w < 0] { return 0 - 1; };
    set at += w;
    set w = put_raw[out, at, span[b, exts.start, c.x.sct_ext_at - exts.start]];
    if[w < 0] { return 0 - 1; };
    set at += w;
    expr after = c.x.sct_ext_at + c.x.sct_ext_len;
    set w      = put_raw[out, at, span[b, after, exts.next - after]];
    if[w < 0] { return 0 - 1; };
    return at + w;
}

// the log whose id (SHA-256 of its SPKI) is `id`; writes its offset/length
private func find_log[logs: slice[u8], id: slice[u8], out: mut slice[i64]] return[bool] {
    mut at: i64 = 0;
    limit[at < (logs.len as i64)] {
        mut t = der::tlv[];
        match der::expect[logs, at, SEQUENCE, t] { Ok[x] => {}, Err[e] => { return false; } };
        mut d: array[u8, 32];
        sha2::sha256[whole[logs, at, t], d[..]];
        if[bytes_eq[d[..], id]] { set out[0] = at; set out[1] = t.next - at; return true; };
        set at = t.next;
    };
    return false;
}

// Count SCTs in a TLS SignedCertificateTimestampList that verify for the
// entry; distinct log ids are recorded in `seen` (32 bytes each).
private func count_scts[
    list: slice[u8],
    entry_type: i64,
    entry: slice[u8],
    issuer_key_hash: slice[u8],
    logs: slice[u8],
    now_ms: i64,
    seen: mut slice[u8],
    nseen: mut slice[i64],
] {
    if[list.len < 2] { return; };
    expr total = be[list, 0, 2];
    if[total + 2 != (list.len as i64)] { return; };
    mut at: i64 = 2;
    limit[at + 2 <= (list.len as i64)] {
        expr len = be[list, at, 2];
        expr s   = at + 2;
        set at   = s + len;
        if[at > (list.len as i64) || len < 47] { return; };
        expr sct = span[list, s, len];
        if[sct[0] != 0] { continue; };
        expr log_id  = sct[1 until 33];
        expr ts      = be[sct, 33, 8];
        expr ext_len = be[sct, 41, 2];
        mut p        = 43 + ext_len;
        if[p + 4 > len] { continue; };
        expr hash_alg = sct[p];
        expr sig_alg  = sct[p + 1];
        expr sig_len  = be[sct, p + 2, 2];
        if[p + 4 + sig_len != len || hash_alg != 4 || ts > now_ms] { continue; };
        expr sig = span[sct, p + 4, sig_len];
        mut log: array[i64, 2];
        if[!find_log[logs, log_id, log[..]]] { continue; };
        // the signed structure (RFC 6962 §3.2)
        mut msg: array[u8, 16384];
        mut m: i64 = 0;
        set msg[0] = 0; // version v1
        set msg[1] = 0; // certificate_timestamp
        over[i = 0 until 8] { set msg[2 + i] = sct[33 + i]; };
        set msg[10] = 0;
        set msg[11] = entry_type as u8;
        set m       = 12;
        if[entry_type == 1] {
            if[put_raw[msg[..], m, issuer_key_hash] < 0] { continue; };
            set m += 32;
        };
        expr el = entry.len as i64;
        if[m + 3 + el + 2 + ext_len > 16384] { continue; };
        set msg[m]     = (el >> 16) as u8;
        set msg[m + 1] = ((el >> 8) & 255) as u8;
        set msg[m + 2] = (el & 255) as u8;
        set m += 3;
        put_raw[msg[..], m, entry];
        set m += el;
        set msg[m]     = (ext_len >> 8) as u8;
        set msg[m + 1] = (ext_len & 255) as u8;
        set m += 2;
        put_raw[msg[..], m, span[sct, 43, ext_len]];
        set m += ext_len;
        mut sp = sig_params[];
        if[sig_alg == 3] {
            set sp.alg = SignatureAlgorithm.EcdsaSha256;
        } elif[sig_alg == 1] {
            set sp.alg = SignatureAlgorithm.RsaSha256;
        } else {
            continue;
        };
        if[!verify_raw[sp, msg[0 until (m as u64)], sig, span[logs, log[0], log[1]]]] { continue; };
        mut dup = false;
        over[j = 0 until (nseen[0] as u64)] {
            if[bytes_eq[seen[(j * 32) until (j * 32 + 32)], log_id]] { set dup = true; };
        };
        if[!dup && nseen[0] < 16] {
            over[i = 0 until 32] { set seen[nseen[0] * 32 + i] = log_id[i]; };
            set nseen[0] += 1;
        };
    };
}

// number of distinct trusted logs with a valid SCT for leaf (issued by issuer)
func valid_sct_count[b: slice[u8], leaf: Certificate, issuer: Certificate, opts: Options] return[i64] {
    mut nn: array[u8, 15];
    if[!now_norm[opts.now, nn[..]]] { return 0; };
    expr now_ms = epoch_ms[nn[..]];
    expr logs   = opts.ct_logs as slice[u8];
    mut seen: array[u8, 512];
    mut nseen: array[i64, 1];
    if[leaf.x.sct_len > 0] {
        mut ikh: array[u8, 32];
        sha2::sha256[span[b, issuer.spki_at, issuer.spki_len], ikh[..]];
        mut tbs: array[u8, 16384];
        expr tl = precert_tbs[b, leaf, tbs[..]];
        if[tl > 0] {
            count_scts[
                span[
                    b,
                    leaf.x.sct_at,
                    leaf.x.sct_len,
                ],
                1,
                tbs[0 until (tl as u64)],
                ikh[..],
                logs,
                now_ms,
                seen[..],
                nseen[..],
            ];
        };
    };
    expr tls = opts.tls_scts as slice[u8];
    if[tls.len > 0] {
        count_scts[tls, 0, span[b, leaf.der_at, leaf.der_len], b[0 until 0], logs, now_ms, seen[..], nseen[..]];
    };
    return nseen[0];
}
