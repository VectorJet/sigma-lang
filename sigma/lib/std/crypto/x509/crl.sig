/*
 * std/crypto/x509/crl — CRL parsing and CRL-based revocation (RFC 5280 §5, §6.3).
 */

mode[functional];

use[std::crypto::der];
use[std::crypto::error];
use[std::crypto::x509];

const REV_UNKNOWN: i64 = 0;
const REV_GOOD: i64    = 1;
const REV_REVOKED: i64 = 2;
const ALL_REASONS: i64 = 0x1fe; // ReasonFlags bits 1..8

// write a DER length header; returns bytes written or -1
internal func put_tl[out: mut slice[u8], at: i64, tag: u8, len: i64] return[i64] {
    if[at + 4 > (out.len as i64)] { return 0 - 1; };
    set out[at] = tag;
    if[len < 128] { set out[at + 1] = len as u8; return 2; };
    if[len < 256] { set out[at + 1] = 0x81; set out[at + 2] = len as u8; return 3; };
    if[len < 65536] {
        set out[at + 1] = 0x82; set out[at + 2] = (len >> 8) as u8; set out[at + 3] = (len & 255) as u8;
        return 4;
    };
    return 0 - 1;
}

internal func put_raw[out: mut slice[u8], at: i64, v: slice[u8]] return[i64] {
    if[at + (v.len as i64) > (out.len as i64)] { return 0 - 1; };
    over[i = 0 until v.len] { set out[(at as u64) + i] = v[i]; };
    return v.len as i64;
}

// Expand a DistributionPointName ([0] fullName or [1] nameRelativeToCRLIssuer)
// into concatenated GeneralName TLVs; relative names are appended to `base`
// (a Name TLV). Returns the length written, -1 on error.
private func expand_dp_name[b: slice[u8], dpn: der::Tlv, base: slice[u8], out: mut slice[u8]] return[i64] {
    if[dpn.tag == 0xa0] { return put_raw[out, 0, content[b, dpn]]; };
    if[dpn.tag != 0xa1] { return 0 - 1; };
    mut bn = der::tlv[];
    match der::expect[base, 0, SEQUENCE, bn] { Ok[x] => {}, Err[e] => { return 0 - 1; } };
    // body = base RDNs ++ SET { the [1] IMPLICIT RDN contents }
    mut body: array[u8, 2048];
    mut n = put_raw[body[..], 0, content[base, bn]];
    if[n < 0] { return 0 - 1; };
    expr h = put_tl[body[..], n, SET, dpn.len];
    if[h < 0] { return 0 - 1; };
    set n += h;
    expr w = put_raw[body[..], n, content[b, dpn]];
    if[w < 0] { return 0 - 1; };
    set n += w;
    mut seq: array[u8, 2056];
    expr sh = put_tl[seq[..], 0, SEQUENCE, n];
    if[sh < 0 || put_raw[seq[..], sh, body[0 until (n as u64)]] < 0] { return 0 - 1; };
    expr oh = put_tl[out, 0, 0xa4, sh + n];
    if[oh < 0 || put_raw[out, oh, seq[0 until ((sh + n) as u64)]] < 0] { return 0 - 1; };
    return oh + sh + n;
}

private func gn_equal[a: slice[u8], at: der::Tlv, b: slice[u8], bt: der::Tlv] return[bool] {
    if[at.tag != bt.tag] { return false; };
    if[at.tag == 0xa4] {
        mut na = der::tlv[];
        mut nb = der::tlv[];
        match der::expect[a, at.start, SEQUENCE, na] { Ok[x] => {}, Err[e] => { return false; } };
        match der::expect[b, bt.start, SEQUENCE, nb] { Ok[x] => {}, Err[e] => { return false; } };
        return names_equal[whole[a, at.start, na], whole[b, bt.start, nb]];
    };
    return bytes_eq[content[a, at], content[b, bt]];
}

// two concatenated GeneralName lists share a name
private func gn_lists_intersect[a: slice[u8], b: slice[u8]] return[bool] {
    mut pa: i64 = 0;
    limit[pa < (a.len as i64)] {
        mut ta = der::tlv[];
        match der::read[a, pa, ta] { Ok[x] => {}, Err[e] => { return false; } };
        mut pb: i64 = 0;
        limit[pb < (b.len as i64)] {
            mut tb = der::tlv[];
            match der::read[b, pb, tb] { Ok[x] => {}, Err[e] => { return false; } };
            if[gn_equal[a, ta, b, tb]] { return true; };
            set pb = tb.next;
        };
        set pa = ta.next;
    };
    return false;
}

// a GeneralNames list contains a directoryName equal to Name `n`
private func gn_list_has_dn[b: slice[u8], list: der::Tlv, n: slice[u8]] return[bool] {
    mut at = list.start;
    limit[at < list.next] {
        mut g = der::tlv[];
        match der::read[b, at, g] { Ok[x] => {}, Err[e] => { return false; } };
        if[g.tag == 0xa4] {
            mut dn = der::tlv[];
            match der::expect[b, g.start, SEQUENCE, dn] { Ok[x] => {}, Err[e] => { return false; } };
            if[names_equal[whole[b, g.start, dn], n]] { return true; };
        };
        set at = g.next;
    };
    return false;
}

private func reason_bits[b: slice[u8], t: der::Tlv] return[i64] {
    // [n] IMPLICIT BIT STRING ReasonFlags
    mut v: i64 = 0;
    if[t.len < 1] { return 0; };
    over[k = 0 until 9] {
        expr octet = 1 + (k as i64) / 8;
        if[octet < t.len && (b[t.start + octet] & ((0x80 >> ((k as i64) % 8)) as u8)) != 0] {
            set v |= 1 << (k as i64);
        };
    };
    return v & ALL_REASONS;
}

// A parsed CertificateList, offsets into its buffer.
store Crl {
    mut ok:           bool;
    mut tbs_at:       i64;
    mut tbs_len:      i64;
    mut sig:          SigParams;
    mut sig_at:       i64;
    mut sig_len:      i64;
    mut issuer_at:    i64;
    mut issuer_len:   i64;
    mut this_update:  array[u8, 15];
    mut next_update:  array[u8, 15];
    mut has_next:     bool;
    mut revoked_at:   i64; // revokedCertificates SEQUENCE TLV, 0 len when absent
    mut revoked_len:  i64;
    mut unknown_crit: bool;
    mut is_delta:     bool;
    mut base_number:  array[u8, 21];
    mut base_len:     i64;
    mut number:       array[u8, 21];
    mut number_len:   i64;
    mut has_idp:      bool;
    mut idp_at:       i64; // IssuingDistributionPoint SEQUENCE TLV
    mut idp_len:      i64;
    mut akid_at:      i64;
    mut akid_len:     i64;
}

private func crl_record[] return[Crl] {
    return Crl[
        ok = false,
        tbs_at = 0,
        tbs_len = 0,
        sig = sig_params[],
        sig_at = 0,
        sig_len = 0,
        issuer_at = 0,
        issuer_len = 0,
        has_next = false,
        revoked_at = 0,
        revoked_len = 0,
        unknown_crit = false,
        is_delta = false,
        base_len = 0,
        number_len = 0,
        has_idp = false,
        idp_at = 0,
        idp_len = 0,
        akid_at = 0,
        akid_len = 0,
    ];
}

private func copy_int[b: slice[u8], t: der::Tlv, out: mut slice[u8]] return[i64] {
    if[t.tag != INTEGER || t.len < 1 || t.len > 21] { return 0 - 1; };
    over[i = 0 until (t.len as u64)] { set out[i] = b[(t.start as u64) + i]; };
    return t.len;
}

// big-endian non-negative INTEGER contents: -1, 0, 1
private func int_cmp[a: slice[u8], b: slice[u8]] return[i64] {
    mut sa: u64 = 0;
    mut sb: u64 = 0;
    limit[sa + 1 < a.len && a[sa] == 0] { set sa += 1; };
    limit[sb + 1 < b.len && b[sb] == 0] { set sb += 1; };
    expr la = a.len - sa;
    expr lb = b.len - sb;
    if[la != lb] { if[la < lb] { return 0 - 1; }; return 1; };
    over[i = 0 until la] {
        if[a[sa + i] < b[sb + i]] { return 0 - 1; };
        if[a[sa + i] > b[sb + i]] { return 1; };
    };
    return 0;
}

// parse the CRL at `at`; returns the offset after it
func parse_crl_at[b: slice[u8], at: i64, crl: Crl] return[i64!error::CryptoError] {
    set crl.ok = false;
    mut root   = der::tlv[];
    der::expect[b, at, SEQUENCE, root]?;
    mut tbs = der::tlv[];
    der::expect[b, root.start, SEQUENCE, tbs]?;
    set crl.tbs_at  = root.start;
    set crl.tbs_len = tbs.next - root.start;
    mut alg         = der::tlv[];
    der::expect[b, tbs.next, SEQUENCE, alg]?;
    parse_signature_params[b, alg, crl.sig]?;
    mut sig = der::tlv[];
    der::expect[b, alg.next, BIT_STRING, sig]?;
    if[sig.next != root.next || sig.len < 2 || b[sig.start] != 0] { return Err[error::CryptoError.Malformed]; };
    set crl.sig_at  = sig.start + 1;
    set crl.sig_len = sig.len - 1;
    mut pos         = tbs.start;
    mut f           = der::tlv[];
    der::read[b, pos, f]?;
    mut v2 = false;
    if[f.tag == INTEGER] {
        if[f.len != 1 || b[f.start] != 1] { return Err[error::CryptoError.Malformed]; };
        set v2  = true;
        set pos = f.next;
    };
    mut inner = der::tlv[];
    der::expect[b, pos, SEQUENCE, inner]?;
    if[!bytes_eq[b[pos until inner.next], b[tbs.next until alg.next]]] { return Err[error::CryptoError.Malformed]; };
    set pos    = inner.next;
    mut issuer = der::tlv[];
    der::expect[b, pos, SEQUENCE, issuer]?;
    set crl.issuer_at  = pos;
    set crl.issuer_len = issuer.next - pos;
    set pos            = issuer.next;
    mut tu             = der::tlv[];
    der::read[b, pos, tu]?;
    if[!read_time[b, tu, crl.this_update[..]]] { return Err[error::CryptoError.Malformed]; };
    set pos = tu.next;
    if[pos < tbs.next] {
        der::read[b, pos, f]?;
        if[f.tag == 0x17 || f.tag == 0x18] {
            if[!read_time[b, f, crl.next_update[..]]] { return Err[error::CryptoError.Malformed]; };
            set crl.has_next = true;
            set pos          = f.next;
        };
    };
    if[pos < tbs.next] {
        der::read[b, pos, f]?;
        if[f.tag == SEQUENCE] {
            set crl.revoked_at  = pos;
            set crl.revoked_len = f.next - pos;
            // validate entries
            mut e_at = f.start;
            limit[e_at < f.next] {
                mut e = der::tlv[];
                der::expect[b, e_at, SEQUENCE, e]?;
                mut sn = der::tlv[];
                der::expect[b, e.start, INTEGER, sn]?;
                mut rd = der::tlv[];
                der::read[b, sn.next, rd]?;
                mut tmp: array[u8, 15];
                if[!read_time[b, rd, tmp[..]]] { return Err[error::CryptoError.Malformed]; };
                if[rd.next != e.next] {
                    if[!v2] { return Err[error::CryptoError.Malformed]; };
                    mut exts = der::tlv[];
                    der::expect[b, rd.next, SEQUENCE, exts]?;
                    if[exts.next != e.next] { return Err[error::CryptoError.Malformed]; };
                    mut x_at = exts.start;
                    limit[x_at < exts.next] {
                        mut x = der::tlv[];
                        der::expect[b, x_at, SEQUENCE, x]?;
                        mut xo = der::tlv[];
                        der::expect[b, x.start, OID, xo]?;
                        mut xn = der::tlv[];
                        der::read[b, xo.next, xn]?;
                        if[xn.tag == BOOLEAN && bool_value[b, xn] == 1 &&
                            !oid_is[b, xo, OID_CERT_ISSUER[..]] && !oid_is[b, xo, OID_REASON_CODE[..]] &&
                            !oid_is[b, xo, OID_INVALIDITY_DATE[..]]] {
                            set crl.unknown_crit = true;
                        };
                        set x_at = x.next;
                    };
                };
                set e_at = e.next;
            };
            set pos = f.next;
        };
    };
    if[pos < tbs.next] {
        der::read[b, pos, f]?;
        if[f.tag != 0xa0 || !v2 || f.next != tbs.next] { return Err[error::CryptoError.Malformed]; };
        mut exts = der::tlv[];
        der::expect[b, f.start, SEQUENCE, exts]?;
        if[exts.next != f.next] { return Err[error::CryptoError.Malformed]; };
        mut x_at = exts.start;
        limit[x_at < exts.next] {
            mut x = der::tlv[];
            der::expect[b, x_at, SEQUENCE, x]?;
            mut xo = der::tlv[];
            der::expect[b, x.start, OID, xo]?;
            mut field    = xo.next;
            mut critical = false;
            mut xn       = der::tlv[];
            der::read[b, field, xn]?;
            if[xn.tag == BOOLEAN] {
                if[bool_value[b, xn] != 1] { return Err[error::CryptoError.Malformed]; };
                set critical = true;
                set field    = xn.next;
            };
            mut val = der::tlv[];
            der::expect[b, field, OCTET_STRING, val]?;
            if[oid_is[b, xo, OID_CRL_NUMBER[..]]] {
                mut num = der::tlv[];
                der::expect[b, val.start, INTEGER, num]?;
                set crl.number_len = copy_int[b, num, crl.number[..]];
                if[crl.number_len < 0] { return Err[error::CryptoError.Malformed]; };
            } elif[oid_is[b, xo, OID_DELTA_CRL[..]]] {
                mut num = der::tlv[];
                der::expect[b, val.start, INTEGER, num]?;
                set crl.base_len = copy_int[b, num, crl.base_number[..]];
                if[crl.base_len < 0] { return Err[error::CryptoError.Malformed]; };
                set crl.is_delta = true;
            } elif[oid_is[b, xo, OID_ISSUING_DP[..]]] {
                mut idp = der::tlv[];
                der::expect[b, val.start, SEQUENCE, idp]?;
                set crl.has_idp = true;
                set crl.idp_at  = val.start;
                set crl.idp_len = idp.next - val.start;
            } elif[oid_is[b, xo, OID_AUTHORITY_KEY_ID[..]]] {
                mut seq = der::tlv[];
                der::expect[b, val.start, SEQUENCE, seq]?;
                mut k_at = seq.start;
                limit[k_at < seq.next] {
                    mut kf = der::tlv[];
                    der::read[b, k_at, kf]?;
                    if[kf.tag == 0x80] { set crl.akid_at = kf.start; set crl.akid_len = kf.len; };
                    set k_at = kf.next;
                };
            } elif[oid_is[b, xo, OID_FRESHEST_CRL[..]] || oid_is[b, xo, OID_ISSUER_ALT_NAME[..]] ||
                oid_is[b, xo, OID_AIA[..]]] {
                if[critical] { set crl.unknown_crit = true; };
            } else {
                if[critical] { set crl.unknown_crit = true; };
            };
            set x_at = x.next;
        };
        set pos = f.next;
    };
    if[pos != tbs.next] { return Err[error::CryptoError.Malformed]; };
    set crl.ok = true;
    return Ok[root.next];
}

// IDP fields; returns false if the IDP is malformed
store Idp {
    mut dp_at:        i64; // DistributionPointName TLV ([0] wrapper content), -1 absent
    mut user_only:    bool;
    mut ca_only:      bool;
    mut some_reasons: i64; // -1 when absent
    mut indirect:     bool;
    mut attr_only:    bool;
}

private func parse_idp[b: slice[u8], crl: Crl, out: Idp] return[bool] {
    set out.dp_at        = 0 - 1;
    set out.user_only    = false;
    set out.ca_only      = false;
    set out.some_reasons = 0 - 1;
    set out.indirect     = false;
    set out.attr_only    = false;
    if[!crl.has_idp] { return true; };
    mut seq = der::tlv[];
    match der::expect[b, crl.idp_at, SEQUENCE, seq] { Ok[x] => {}, Err[e] => { return false; } };
    mut at = seq.start;
    limit[at < seq.next] {
        mut f = der::tlv[];
        match der::read[b, at, f] { Ok[x] => {}, Err[e] => { return false; } };
        if[f.tag == 0xa0] {
            set out.dp_at = f.start;
        } elif[f.tag == 0x81 || f.tag == 0x82 || f.tag == 0x84 || f.tag == 0x85] {
            if[f.len != 1 || b[f.start] != 0xff] { return false; };
            if[f.tag == 0x81] { set out.user_only = true; };
            if[f.tag == 0x82] { set out.ca_only = true; };
            if[f.tag == 0x84] { set out.indirect = true; };
            if[f.tag == 0x85] { set out.attr_only = true; };
        } elif[f.tag == 0x83] {
            set out.some_reasons = reason_bits[b, f];
        } else {
            return false;
        };
        set at = f.next;
    };
    return true;
}

// RFC 5280 §6.3.3 (b)–(d): is the CRL in scope for the certificate? Writes
// the reasons this CRL can decide into out[0] (0 when out of scope).
private func crl_scope[
    cb: slice[u8],
    cert: Certificate,
    rb: slice[u8],
    crl: Crl,
    idp: Idp,
    out: mut slice[i64],
] return[bool] {
    set out[0] = 0;
    if[idp.attr_only] { return true; };
    expr cert_is_ca = cert.has_basic_constraints && cert.is_ca;
    if[idp.user_only && cert_is_ca] { return true; };
    if[idp.ca_only && !cert_is_ca] { return true; };
    expr crl_issuer  = span[rb, crl.issuer_at, crl.issuer_len];
    expr cert_issuer = issuer_of[cb, cert];
    mut idp_names: array[u8, 2048];
    mut idp_n: i64 = 0 - 1;
    if[idp.dp_at >= 0] {
        mut dpn = der::tlv[];
        match der::read[rb, idp.dp_at, dpn] { Ok[x] => {}, Err[e] => { return false; } };
        set idp_n = expand_dp_name[rb, dpn, crl_issuer, idp_names[..]];
        if[idp_n < 0] { return false; };
    };
    mut reasons: i64 = 0;
    if[cert.x.crldp_len == 0] {
        // no CRLDP: only a direct CRL from the certificate issuer applies
        if[idp_n >= 0 || !names_equal[crl_issuer, cert_issuer]] { return true; };
        set reasons = ALL_REASONS;
    } else {
        mut seq = der::tlv[];
        match der::expect[cb, cert.x.crldp_at, SEQUENCE, seq] { Ok[x] => {}, Err[e] => { return false; } };
        mut at = seq.start;
        limit[at < seq.next && reasons == 0] {
            mut dp = der::tlv[];
            match der::expect[cb, at, SEQUENCE, dp] { Ok[x] => {}, Err[e] => { return false; } };
            mut dp_name         = der::tlv[];
            mut has_name        = false;
            mut dp_reasons: i64 = ALL_REASONS;
            mut has_issuer      = false;
            mut issuer_list     = der::tlv[];
            mut f_at            = dp.start;
            limit[f_at < dp.next] {
                mut f = der::tlv[];
                match der::read[cb, f_at, f] { Ok[x] => {}, Err[e] => { return false; } };
                if[f.tag == 0xa0] {
                    match der::read[cb, f.start, dp_name] { Ok[x] => {}, Err[e] => { return false; } };
                    set has_name = true;
                } elif[f.tag == 0x81] {
                    set dp_reasons = reason_bits[cb, f];
                } elif[f.tag == 0xa2] {
                    set has_issuer  = true;
                    set issuer_list = f;
                };
                set f_at = f.next;
            };
            mut ok = true;
            if[has_issuer] {
                if[!idp.indirect || !gn_list_has_dn[cb, issuer_list, crl_issuer]] { set ok = false; };
            } elif[!names_equal[crl_issuer, cert_issuer]] {
                set ok = false;
            };
            if[ok && idp_n >= 0] {
                if[has_name] {
                    mut names: array[u8, 2048];
                    mut base = cert_issuer;
                    if[has_issuer] { set base = crl_issuer; };
                    expr nn = expand_dp_name[cb, dp_name, base, names[..]];
                    if[nn < 0 || !gn_lists_intersect[idp_names[0 until (idp_n as u64)], names[0 until (nn as u64)]]] {
                        set ok = false;
                    };
                } elif[has_issuer] {
                    if[!gn_lists_intersect[idp_names[0 until (idp_n as u64)], content[cb, issuer_list]]] {
                        set ok = false;
                    };
                } else {
                    set ok = false;
                };
            };
            if[ok] { set reasons = dp_reasons; };
            set at = dp.next;
        };
    };
    if[idp.some_reasons >= 0] { set reasons = reasons & idp.some_reasons; };
    set out[0] = reasons;
    return true;
}

// look the certificate up in the CRL's entries; 2 revoked, 1 removeFromCRL,
// 0 not listed; -1 the list cannot be read
private func crl_lookup[cb: slice[u8], cert: Certificate, rb: slice[u8], crl: Crl, indirect: bool] return[i64] {
    if[crl.revoked_len == 0] { return 0; };
    mut seq = der::tlv[];
    match der::expect[rb, crl.revoked_at, SEQUENCE, seq] { Ok[x] => {}, Err[e] => { return 0 - 1; } };
    expr serial      = span[cb, cert.x.serial_at, cert.x.serial_len];
    expr cert_issuer = issuer_of[cb, cert];
    // the entry issuer starts as the CRL issuer and changes at each certificateIssuer
    mut cur_at    = crl.issuer_at;
    mut cur_len   = crl.issuer_len;
    mut cur_in_gn = false;
    mut at        = seq.start;
    limit[at < seq.next] {
        mut e  = der::tlv[];
        mut sn = der::tlv[];
        mut rd = der::tlv[];
        match der::expect[rb, at, SEQUENCE, e] { Ok[x] => {}, Err[x] => { return 0 - 1; } };
        match der::expect[rb, e.start, INTEGER, sn] { Ok[x] => {}, Err[x] => { return 0 - 1; } };
        match der::read[rb, sn.next, rd] { Ok[x] => {}, Err[x] => { return 0 - 1; } };
        mut reason: i64 = 0;
        if[rd.next < e.next] {
            mut exts = der::tlv[];
            match der::expect[rb, rd.next, SEQUENCE, exts] { Ok[x] => {}, Err[x] => { return 0 - 1; } };
            mut x_at = exts.start;
            limit[x_at < exts.next] {
                mut x  = der::tlv[];
                mut xo = der::tlv[];
                match der::expect[rb, x_at, SEQUENCE, x] { Ok[q] => {}, Err[q] => { return 0 - 1; } };
                match der::expect[rb, x.start, OID, xo] { Ok[q] => {}, Err[q] => { return 0 - 1; } };
                mut field = xo.next;
                mut xn    = der::tlv[];
                match der::read[rb, field, xn] { Ok[q] => {}, Err[q] => { return 0 - 1; } };
                if[xn.tag == BOOLEAN] { set field = xn.next; };
                mut val = der::tlv[];
                match der::expect[rb, field, OCTET_STRING, val] { Ok[q] => {}, Err[q] => { return 0 - 1; } };
                if[oid_is[rb, xo, OID_REASON_CODE[..]]] {
                    mut en = der::tlv[];
                    match der::expect[rb, val.start, ENUMERATED, en] { Ok[q] => {}, Err[q] => { return 0 - 1; } };
                    match small_value[rb, en, ENUMERATED] { Ok[q] => { set reason = q; }, Err[q] => { return 0 - 1; } };
                } elif[oid_is[rb, xo, OID_CERT_ISSUER[..]]] {
                    if[!indirect] { return 0 - 1; };
                    mut gns = der::tlv[];
                    match der::expect[rb, val.start, SEQUENCE, gns] { Ok[q] => {}, Err[q] => { return 0 - 1; } };
                    // the first directoryName names the issuer
                    mut g_at = gns.start;
                    mut got  = false;
                    limit[g_at < gns.next && !got] {
                        mut g = der::tlv[];
                        match der::read[rb, g_at, g] { Ok[q] => {}, Err[q] => { return 0 - 1; } };
                        if[g.tag == 0xa4] {
                            mut dn = der::tlv[];
                            match der::expect[rb, g.start, SEQUENCE, dn] { Ok[q] => {}, Err[q] => { return 0 - 1; } };
                            set cur_at  = g.start;
                            set cur_len = dn.next - g.start;
                            set got     = true;
                        };
                        set g_at = g.next;
                    };
                    if[!got] { return 0 - 1; };
                    set cur_in_gn = true;
                };
                set x_at = x.next;
            };
        };
        if[bytes_eq[content[rb, sn], serial] && names_equal[span[rb, cur_at, cur_len], cert_issuer]] {
            if[reason == 8] { return 1; };
            return 2;
        };
        set at = e.next;
    };
    return 0;
}

internal func time_ok[this_update: slice[u8], next_update: slice[u8], has_next: bool, now: slice[u8]] return[bool] {
    if[compare_time[this_update, now] > 0] { return false; };
    if[!has_next] { return false; };
    return compare_time[now, next_update] <= 0;
}

private func signer_key_usage_ok[c: Certificate] return[bool] {
    return !c.has_key_usage || c.x.crl_sign;
}

store RevCtx {
    mut path: array[i64, 16];
    mut n:    i64;
}

/*
 * Is the CRL signed by an acceptable CRL issuer for certs[path[k]]? The
 * path issuer is tried first; then any record with the CRL issuer's name,
 * cRLSign and a certificate issued by a CA on this path (RFC 5280 §6.3.3 (f)),
 * whose own revocation status is checked one level deep.
 */
private func crl_signer_ok[
    b: slice[u8],
    certs: slice[Certificate],
    count: i64,
    ctx: RevCtx,
    k: i64,
    rb: slice[u8],
    crl: Crl,
    opts: Options,
    rdepth: i64,
] return[bool] {
    expr crl_issuer = span[rb, crl.issuer_at, crl.issuer_len];
    expr tbs        = span[rb, crl.tbs_at, crl.tbs_len];
    expr sig        = span[rb, crl.sig_at, crl.sig_len];
    expr issuer     = certs[ctx.path[k + 1]];
    if[names_equal[crl_issuer, subject_of[b, issuer]] && signer_key_usage_ok[issuer] &&
        verify_raw[crl.sig, tbs, sig, span[b, issuer.spki_at, issuer.spki_len]]] {
        return true;
    };
    if[rdepth >= 2] { return false; };
    mut nn: array[u8, 15];
    if[!now_norm[opts.now, nn[..]]] { return false; };
    mut s: i64 = 0;
    limit[s < count] {
        expr cand = certs[s];
        if[s != ctx.path[k + 1] && names_equal[crl_issuer, subject_of[b, cand]] &&
            signer_key_usage_ok[cand] && !cand.unknown_critical && valid_at[b, cand, opts.now] &&
            verify_raw[crl.sig, tbs, sig, span[b, cand.spki_at, cand.spki_len]]] {
            mut j = k + 1;
            limit[j <= ctx.n] {
                expr ca = certs[ctx.path[j]];
                if[ctx.path[j] != s && s == ctx.path[k] && verify_issued_by[b, cand, ca]] {
                    // the certificate being checked signed this CRL itself
                    return true;
                };
                if[ctx.path[j] != s && verify_issued_by[b, cand, ca]] {
                    // the CRL signer's own status, from its issuer's CRLs
                    // the signer, then the rest of this path up to the anchor
                    mut sub         = RevCtx[n = ctx.n - j + 1];
                    set sub.path[0] = s;
                    mut q           = j;
                    limit[q <= ctx.n] { set sub.path[q - j + 1] = ctx.path[q]; set q += 1; };
                    expr st = revocation_status[b, certs, count, sub, 0, opts, rdepth + 1];
                    if[st == REV_GOOD || (st == REV_UNKNOWN && opts.revocation == RevocationMode.SoftFail)] {
                        return true;
                    };
                };
                set j += 1;
            };
        };
        set s += 1;
    };
    return false;
}

// status of certs[ctx.path[k]] from the caller's CRLs
internal func crl_status[
    b: slice[u8],
    certs: slice[Certificate],
    count: i64,
    ctx: RevCtx,
    k: i64,
    opts: Options,
    rdepth: i64,
] return[i64] {
    expr cert = certs[ctx.path[k]];
    expr rb   = opts.crls as slice[u8];
    mut nn: array[u8, 15];
    if[!now_norm[opts.now, nn[..]]] { return REV_UNKNOWN; };
    mut mask: i64 = 0;
    mut revoked   = false;
    mut at: i64   = 0;
    limit[at < (rb.len as i64)] {
        mut crl     = crl_record[];
        mut next_at = at;
        match parse_crl_at[rb, at, crl] {
            Ok[x] => { set next_at = x; },
            Err[e] => {
                // skip an unreadable element if its outer TLV is sound
                mut t = der::tlv[];
                match der::read[rb, at, t] { Ok[x] => { set next_at = x; }, Err[q] => { return REV_UNKNOWN; } };
            },
        };
        if[crl.ok && !crl.is_delta && !crl.unknown_crit &&
            time_ok[crl.this_update[..], crl.next_update[..], crl.has_next, nn[..]]] {
            mut idp = Idp[dp_at = 0 - 1];
            mut r: array[i64, 1];
            if[parse_idp[rb, crl, idp] && crl_scope[b, cert, rb, crl, idp, r[..]] &&
                r[0] != 0 && crl_signer_ok[b, certs, count, ctx, k, rb, crl, opts, rdepth]] {
                mut res = crl_lookup[b, cert, rb, crl, idp.indirect];
                if[res >= 0 && opts.use_deltas] {
                    expr d = delta_lookup[b, certs, count, ctx, k, rb, crl, opts, rdepth, nn[..]];
                    if[d == 2] { set res = 2; };
                    if[d == 1] { set res = 0; };
                };
                if[res == 2] { set revoked = true; };
                if[res >= 0] { set mask |= r[0]; };
            };
        };
        set at = next_at;
    };
    if[revoked] { return REV_REVOKED; };
    if[mask == ALL_REASONS] { return REV_GOOD; };
    return REV_UNKNOWN;
}

// a delta CRL for `base`: 2 revoked, 1 removeFromCRL, 0 not listed / none
private func delta_lookup[
    b: slice[u8],
    certs: slice[Certificate],
    count: i64,
    ctx: RevCtx,
    k: i64,
    rb: slice[u8],
    base: Crl,
    opts: Options,
    rdepth: i64,
    nn: slice[u8],
] return[i64] {
    if[base.number_len <= 0] { return 0; };
    expr cert   = certs[ctx.path[k]];
    mut at: i64 = 0;
    limit[at < (rb.len as i64)] {
        mut d       = crl_record[];
        mut next_at = at;
        match parse_crl_at[rb, at, d] {
            Ok[x] => { set next_at = x; },
            Err[e] => {
                mut t = der::tlv[];
                match der::read[rb, at, t] { Ok[x] => { set next_at = x; }, Err[q] => { return 0; } };
            },
        };
        if[d.ok && d.is_delta && !d.unknown_crit && d.number_len > 0 &&
            time_ok[d.this_update[..], d.next_update[..], d.has_next, nn] &&
            names_equal[span[rb, d.issuer_at, d.issuer_len], span[rb, base.issuer_at, base.issuer_len]] &&
            d.has_idp == base.has_idp &&
            (!d.has_idp || bytes_eq[span[rb, d.idp_at, d.idp_len], span[rb, base.idp_at, base.idp_len]]) &&
            int_cmp[d.base_number[0 until (d.base_len as u64)], base.number[0 until (base.number_len as u64)]] <= 0 &&
            int_cmp[d.number[0 until (d.number_len as u64)], base.number[0 until (base.number_len as u64)]] > 0 &&
            crl_signer_ok[b, certs, count, ctx, k, rb, d, opts, rdepth]] {
            mut idp = Idp[dp_at = 0 - 1];
            if[parse_idp[rb, d, idp]] {
                expr res = crl_lookup[b, cert, rb, d, idp.indirect];
                if[res > 0] { return res; };
            };
        };
        set at = next_at;
    };
    return 0;
}
