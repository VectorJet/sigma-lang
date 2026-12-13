/*
 * std/crypto/x509/ocsp — OCSP response checking (RFC 6960) and the revocation entry point.
 */

mode[functional];

use[std::crypto::der];
use[std::crypto::hash];
use[std::crypto::x509];

private func ocsp_hash_alg[b: slice[u8], alg: der::Tlv, out: mut slice[hash::Algorithm]] return[bool] {
    match parse_hash_alg[b, alg, out] { Ok[k] => { return k; }, Err[e] => { return false; } };
}

// responderID matches certificate r (in cb)
private func responder_is[rb: slice[u8], rid: der::Tlv, cb: slice[u8], r: Certificate] return[bool] {
    if[rid.tag == 0xa1] {
        mut nm = der::tlv[];
        match der::expect[rb, rid.start, SEQUENCE, nm] { Ok[x] => {}, Err[e] => { return false; } };
        return names_equal[whole[rb, rid.start, nm], subject_of[cb, r]];
    };
    if[rid.tag == 0xa2] {
        mut kh = der::tlv[];
        match der::expect[rb, rid.start, OCTET_STRING, kh] { Ok[x] => {}, Err[e] => { return false; } };
        if[kh.len != 20] { return false; };
        mut d: array[u8, 20];
        hash::digest[hash::Algorithm.Sha1, span[cb, r.x.key_at, r.x.key_len], d[..]];
        return bytes_eq[content[rb, kh], d[..]];
    };
    return false;
}

// status of certs[path[k]] from one DER OCSPResponse at rb[at]
private func ocsp_one[
    b: slice[u8],
    cert: Certificate,
    issuer: Certificate,
    rb: slice[u8],
    at: i64,
    nn: slice[u8],
] return[i64] {
    mut resp = der::tlv[];
    mut st   = der::tlv[];
    match der::expect[rb, at, SEQUENCE, resp] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    match der::expect[rb, resp.start, ENUMERATED, st] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    if[st.len != 1 || rb[st.start] != 0 || st.next >= resp.next] { return REV_UNKNOWN; };
    mut wrap   = der::tlv[];
    mut rbytes = der::tlv[];
    mut rtype  = der::tlv[];
    mut octets = der::tlv[];
    match der::expect[rb, st.next, 0xa0, wrap] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    match der::expect[rb, wrap.start, SEQUENCE, rbytes] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    match der::expect[rb, rbytes.start, OID, rtype] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    if[!oid_is[rb, rtype, OID_OCSP_BASIC[..]]] { return REV_UNKNOWN; };
    match der::expect[rb, rtype.next, OCTET_STRING, octets] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    mut basic = der::tlv[];
    mut tbs   = der::tlv[];
    mut alg   = der::tlv[];
    mut sig   = der::tlv[];
    match der::expect[rb, octets.start, SEQUENCE, basic] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    if[basic.next != octets.next] { return REV_UNKNOWN; };
    expr tbs_at = basic.start;
    match der::expect[rb, tbs_at, SEQUENCE, tbs] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    match der::expect[rb, tbs.next, SEQUENCE, alg] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    match der::expect[rb, alg.next, BIT_STRING, sig] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    if[sig.len < 2 || rb[sig.start] != 0] { return REV_UNKNOWN; };
    mut sp = sig_params[];
    match parse_signature_params[rb, alg, sp] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    expr tbs_bytes = whole[rb, tbs_at, tbs];
    expr sig_bytes = rb[((sig.start + 1) as u64) until (sig.next as u64)];
    // ResponseData
    mut pos = tbs.start;
    mut f   = der::tlv[];
    match der::read[rb, pos, f] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    if[f.tag == 0xa0] {
        mut v = der::tlv[];
        match der::expect[rb, f.start, INTEGER, v] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        if[v.len != 1 || rb[v.start] != 0] { return REV_UNKNOWN; };
        set pos = f.next;
    };
    mut rid = der::tlv[];
    match der::read[rb, pos, rid] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    mut produced = der::tlv[];
    match der::expect[rb, rid.next, GENERALIZED, produced] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    mut responses = der::tlv[];
    match der::expect[rb, produced.next, SEQUENCE, responses] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
    if[responses.next < tbs.next] {
        // responseExtensions [1]: only the nonce is understood
        mut ew = der::tlv[];
        match der::expect[rb, responses.next, 0xa1, ew] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        if[ext_has_unknown_critical[rb, ew, OID_OCSP_NONCE[..]]] { return REV_UNKNOWN; };
    };
    // the signer: the issuer itself, or a delegated responder it issued
    mut signed = false;
    if[responder_is[rb, rid, b, issuer] &&
        verify_raw[sp, tbs_bytes, sig_bytes, span[b, issuer.spki_at, issuer.spki_len]]] {
        set signed = true;
    };
    if[!signed && sig.next < basic.next] {
        mut cw = der::tlv[];
        mut cs = der::tlv[];
        match der::expect[rb, sig.next, 0xa0, cw] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        match der::expect[rb, cw.start, SEQUENCE, cs] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        mut c_at = cs.start;
        limit[c_at < cs.next && !signed] {
            mut r = certificate[];
            match parse_at[rb, c_at, r] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
            if[responder_is[rb, rid, rb, r] && r.has_eku && r.x.ocsp_signing && !r.unknown_critical &&
                (!r.has_key_usage || r.digital_signature) &&
                names_equal[issuer_of[rb, r], subject_of[b, issuer]] &&
                valid_at[rb, r, nn as str] &&
                verify_cross[rb, r, b, issuer] &&
                verify_raw[sp, tbs_bytes, sig_bytes, span[rb, r.spki_at, r.spki_len]]] {
                set signed = true;
            };
            set c_at = c_at + r.der_len;
        };
    };
    if[!signed] { return REV_UNKNOWN; };
    // SingleResponses
    mut s_at = responses.start;
    limit[s_at < responses.next] {
        mut single = der::tlv[];
        mut cid    = der::tlv[];
        mut halg   = der::tlv[];
        mut nh     = der::tlv[];
        mut kh     = der::tlv[];
        mut sn     = der::tlv[];
        mut cs     = der::tlv[];
        mut tu     = der::tlv[];
        match der::expect[rb, s_at, SEQUENCE, single] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        match der::expect[rb, single.start, SEQUENCE, cid] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        match der::expect[rb, cid.start, SEQUENCE, halg] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        match der::expect[rb, halg.next, OCTET_STRING, nh] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        match der::expect[rb, nh.next, OCTET_STRING, kh] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        match der::expect[rb, kh.next, INTEGER, sn] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        match der::read[rb, cid.next, cs] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        match der::expect[rb, cs.next, GENERALIZED, tu] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
        mut ha: array[hash::Algorithm, 1] = [hash::Algorithm.Sha1];
        if[ocsp_hash_alg[rb, halg, ha[..]] && bytes_eq[content[rb, sn], span[b, cert.x.serial_at, cert.x.serial_len]]] {
            expr hl = hash::digest_len[ha[0]];
            mut d1: array[u8, 64];
            mut d2: array[u8, 64];
            hash::digest[ha[0], subject_of[b, issuer], d1[0 until (hl as u64)]];
            hash::digest[ha[0], span[b, issuer.x.key_at, issuer.x.key_len], d2[0 until (hl as u64)]];
            if[bytes_eq[content[rb, nh], d1[0 until (hl as u64)]] && bytes_eq[content[rb, kh], d2[0 until (hl as u64)]]] {
                mut this_u: array[u8, 15];
                mut next_u: array[u8, 15];
                mut has_next = false;
                if[!read_time[rb, tu, this_u[..]]] { return REV_UNKNOWN; };
                mut p = tu.next;
                if[p < single.next] {
                    mut g = der::tlv[];
                    match der::read[rb, p, g] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
                    if[g.tag == 0xa0] {
                        mut gt = der::tlv[];
                        match der::expect[
                            rb,
                            g.start,
                            GENERALIZED,
                            gt,
                        ] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
                        if[!read_time[rb, gt, next_u[..]]] { return REV_UNKNOWN; };
                        set has_next = true;
                        set p        = g.next;
                    };
                };
                if[p < single.next] {
                    mut ew = der::tlv[];
                    match der::expect[rb, p, 0xa1, ew] { Ok[x] => {}, Err[e] => { return REV_UNKNOWN; } };
                    if[ext_has_unknown_critical[rb, ew, OID_OCSP_NONCE[..]]] { return REV_UNKNOWN; };
                };
                if[!has_next] {
                    // no nextUpdate: accept a response at most 7 days old
                    if[epoch_ms[nn] - epoch_ms[this_u[..]] > 7 * 86400000] { return REV_UNKNOWN; };
                    over[i = 0 until 15] { set next_u[i] = nn[i]; };
                };
                if[!time_ok[this_u[..], next_u[..], true, nn]] { return REV_UNKNOWN; };
                if[cs.tag == 0x80] { return REV_GOOD; };
                if[cs.tag == 0xa1] { return REV_REVOKED; };
                return REV_UNKNOWN;
            };
        };
        set s_at = single.next;
    };
    return REV_UNKNOWN;
}

// an [n] EXPLICIT Extensions wrapper with a critical extension other than `known`
private func ext_has_unknown_critical[b: slice[u8], wrapper: der::Tlv, known: slice[u8]] return[bool] {
    mut seq = der::tlv[];
    match der::expect[b, wrapper.start, SEQUENCE, seq] { Ok[x] => {}, Err[e] => { return true; } };
    mut at = seq.start;
    limit[at < seq.next] {
        mut x  = der::tlv[];
        mut xo = der::tlv[];
        mut xn = der::tlv[];
        match der::expect[b, at, SEQUENCE, x] { Ok[q] => {}, Err[e] => { return true; } };
        match der::expect[b, x.start, OID, xo] { Ok[q] => {}, Err[e] => { return true; } };
        match der::read[b, xo.next, xn] { Ok[q] => {}, Err[e] => { return true; } };
        if[xn.tag == BOOLEAN && bool_value[b, xn] == 1 && !oid_is[b, xo, known]] { return true; };
        set at = x.next;
    };
    return false;
}

private func ocsp_status[b: slice[u8], certs: slice[Certificate], ctx: RevCtx, k: i64, opts: Options] return[i64] {
    expr rb = opts.ocsp as slice[u8];
    mut nn: array[u8, 15];
    if[!now_norm[opts.now, nn[..]]] { return REV_UNKNOWN; };
    expr cert   = certs[ctx.path[k]];
    expr issuer = certs[ctx.path[k + 1]];
    mut best    = REV_UNKNOWN;
    mut at: i64 = 0;
    limit[at < (rb.len as i64)] {
        mut t = der::tlv[];
        match der::read[rb, at, t] { Ok[x] => {}, Err[e] => { return best; } };
        expr r = ocsp_one[b, cert, issuer, rb, at, nn[..]];
        if[r == REV_REVOKED] { return REV_REVOKED; };
        if[r == REV_GOOD] { set best = REV_GOOD; };
        set at = t.next;
    };
    return best;
}

// combined status of certs[ctx.path[k]] (issued by ctx.path[k+1])
internal func revocation_status[
    b: slice[u8],
    certs: slice[Certificate],
    count: i64,
    ctx: RevCtx,
    k: i64,
    opts: Options,
    rdepth: i64,
] return[i64] {
    expr o = ocsp_status[b, certs, ctx, k, opts];
    if[o == REV_REVOKED] { return REV_REVOKED; };
    expr c = crl_status[b, certs, count, ctx, k, opts, rdepth];
    if[c == REV_REVOKED] { return REV_REVOKED; };
    if[o == REV_GOOD || c == REV_GOOD] { return REV_GOOD; };
    return REV_UNKNOWN;
}
