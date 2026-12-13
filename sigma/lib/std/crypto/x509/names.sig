/*
 * std/crypto/x509/names — distinguished-name comparison (RFC 5280 §7.1) and host-name matching (RFC 6125).
 */

mode[functional];

use[std::crypto::der];
use[std::text::idna];
use[std::crypto::x509];

/*
 * RFC 4518 string preparation, approximated with UTS #46 mapping (which is
 * NFKC + case folding per code point) followed by NFC: transcode, map
 * (controls removed, white space to SPACE, case fold), normalise, then
 * insignificant-space handling. Returns -1 when the value cannot be
 * prepared (bad encoding or too long); the caller then compares bytes.
 */
private func prepare_string[tag: u8, v: slice[u8], out: mut slice[u32]] return[i64] {
    mut raw: array[u32, 256];
    mut n: i64 = 0;
    if[tag == 0x0c] {
        set n = idna::decode_utf8[v, raw[..]];
        if[n < 0] { return 0 - 1; };
    } elif[tag == 0x13 || tag == 0x16 || tag == 0x1a || tag == 0x14] {
        if[(v.len as i64) > MAX_STRING] { return 0 - 1; };
        over[i = 0 until v.len] {
            if[tag != 0x14 && v[i] > 127] { return 0 - 1; };
            set raw[n] = v[i] as u32;
            set n += 1;
        };
    } elif[tag == 0x1e] {
        if[(v.len % 2) != 0 || (v.len as i64) > 2 * MAX_STRING] { return 0 - 1; };
        mut i: u64 = 0;
        limit[i < v.len][i += 2] {
            expr cp = ((v[i] as u32) << 8) | (v[i + 1] as u32);
            if[cp >= 0xd800 && cp <= 0xdfff] { return 0 - 1; };
            set raw[n] = cp;
            set n += 1;
        };
    } elif[tag == 0x1c] {
        if[(v.len % 4) != 0 || (v.len as i64) > 4 * MAX_STRING] { return 0 - 1; };
        mut i: u64 = 0;
        limit[i < v.len][i += 4] {
            expr cp = ((v[i] as u32) << 24) | ((v[i + 1] as u32) << 16) | ((v[i + 2] as u32) << 8) | (v[i + 3] as u32);
            if[cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff)] { return 0 - 1; };
            set raw[n] = cp;
            set n += 1;
        };
    } else {
        return 0 - 1;
    };
    // map
    mut mapped: array[u32, 256];
    mut m: i64 = 0;
    over[i = 0 until (n as u64)] {
        expr cp = raw[i];
        if[cp == 0x09 || cp == 0x0a || cp == 0x0b || cp == 0x0c || cp == 0x0d || cp == 0x85 ||
            cp == 0xa0 || cp == 0x1680 || (cp >= 0x2000 && cp <= 0x200a) || cp == 0x2028 ||
            cp == 0x2029 || cp == 0x202f || cp == 0x205f || cp == 0x3000] {
            if[m >= MAX_STRING] { return 0 - 1; };
            set mapped[m] = 32;
            set m += 1;
        } elif[cp < 0x20 || (cp >= 0x7f && cp < 0xa0) || cp == 0xad || cp == 0x200b ||
            cp == 0xfeff || cp == 0x034f || (cp >= 0x180b && cp <= 0x180d) ||
            (cp >= 0xfe00 && cp <= 0xfe0f) || cp == 0xfffc] {
            // removed (controls, soft hyphen, ZWSP, variation selectors, …)
        } else {
            expr k = idna::case_fold[cp, mapped[(m as u64) until 256]];
            if[k < 0] { return 0 - 1; };
            set m += k;
        };
    };
    set m = idna::nfc[mapped[..], m];
    if[m < 0] { return 0 - 1; };
    // insignificant space handling: trim, collapse inner runs to one space
    mut o: i64        = 0;
    mut pending_space = false;
    over[i = 0 until (m as u64)] {
        expr cp = mapped[i];
        if[cp == 32] {
            if[o > 0] { set pending_space = true; };
        } else {
            if[pending_space] {
                if[o >= (out.len as i64)] { return 0 - 1; };
                set out[o] = 32;
                set o += 1;
                set pending_space = false;
            };
            if[o >= (out.len as i64)] { return 0 - 1; };
            set out[o] = cp;
            set o += 1;
        };
    };
    return o;
}

private func is_string_tag[tag: u8] return[bool] {
    return tag == 0x0c || tag == 0x13 || tag == 0x14 || tag == 0x16 || tag == 0x1a ||
        tag == 0x1c || tag == 0x1e;
}

// two AttributeValues match: string types after preparation, others by DER
private func value_equal[a: slice[u8], at: der::Tlv, b: slice[u8], bt: der::Tlv] return[bool] {
    if[at.tag == bt.tag && bytes_eq[content[a, at], content[b, bt]]] { return true; };
    if[!is_string_tag[at.tag] || !is_string_tag[bt.tag]] { return false; };
    mut pa: array[u32, 256];
    mut pb: array[u32, 256];
    expr na = prepare_string[at.tag, content[a, at], pa[..]];
    expr nb = prepare_string[bt.tag, content[b, bt], pb[..]];
    if[na < 0 || nb < 0 || na != nb] { return false; };
    over[i = 0 until (na as u64)] {
        if[pa[i] != pb[i]] { return false; };
    };
    return true;
}

// AttributeTypeAndValue SEQUENCEs at a and b
private func ava_equal[a: slice[u8], a_at: i64, b: slice[u8], b_at: i64] return[bool] {
    mut sa = der::tlv[];
    mut sb = der::tlv[];
    mut ta = der::tlv[];
    mut tb = der::tlv[];
    mut va = der::tlv[];
    mut vb = der::tlv[];
    match der::expect[a, a_at, SEQUENCE, sa] { Ok[n] => {}, Err[e] => { return false; } };
    match der::expect[b, b_at, SEQUENCE, sb] { Ok[n] => {}, Err[e] => { return false; } };
    match der::expect[a, sa.start, OID, ta] { Ok[n] => {}, Err[e] => { return false; } };
    match der::expect[b, sb.start, OID, tb] { Ok[n] => {}, Err[e] => { return false; } };
    if[!bytes_eq[content[a, ta], content[b, tb]]] { return false; };
    match der::read[a, ta.next, va] { Ok[n] => {}, Err[e] => { return false; } };
    match der::read[b, tb.next, vb] { Ok[n] => {}, Err[e] => { return false; } };
    if[va.next != sa.next || vb.next != sb.next] { return false; };
    return value_equal[a, va, b, vb];
}

// RelativeDistinguishedName SETs: same size, each AVA of a matches a distinct AVA of b
private func rdn_equal[a: slice[u8], ra: der::Tlv, b: slice[u8], rb: der::Tlv] return[bool] {
    if[ra.tag != SET || rb.tag != SET] { return false; };
    mut used: array[bool, 16];
    mut count_a: i64 = 0;
    mut at           = ra.start;
    limit[at < ra.next] {
        mut ava = der::tlv[];
        match der::read[a, at, ava] { Ok[n] => {}, Err[e] => { return false; } };
        if[count_a >= 16] { return false; };
        mut found  = false;
        mut k: i64 = 0;
        mut bt     = rb.start;
        limit[bt < rb.next && !found] {
            mut bava = der::tlv[];
            match der::read[b, bt, bava] { Ok[n] => {}, Err[e] => { return false; } };
            if[k >= 16] { return false; };
            if[!used[k] && ava_equal[a, at, b, bt]] {
                set used[k] = true;
                set found   = true;
            };
            set k += 1;
            set bt = bava.next;
        };
        if[!found] { return false; };
        set count_a += 1;
        set at = ava.next;
    };
    // b has no extra AVAs
    mut count_b: i64 = 0;
    mut bt           = rb.start;
    limit[bt < rb.next] {
        mut bava = der::tlv[];
        match der::read[b, bt, bava] { Ok[n] => {}, Err[e] => { return false; } };
        set count_b += 1;
        set bt = bava.next;
    };
    return count_a == count_b;
}

// Does Name b start with every RDN of Name a (a == b when `exact`)?
internal func name_prefix[a: slice[u8], b: slice[u8], exact: bool] return[bool] {
    mut na = der::tlv[];
    mut nb = der::tlv[];
    match der::expect[a, 0, SEQUENCE, na] { Ok[n] => {}, Err[e] => { return false; } };
    match der::expect[b, 0, SEQUENCE, nb] { Ok[n] => {}, Err[e] => { return false; } };
    mut pa = na.start;
    mut pb = nb.start;
    limit[pa < na.next] {
        if[pb >= nb.next] { return false; };
        mut ra = der::tlv[];
        mut rb = der::tlv[];
        match der::read[a, pa, ra] { Ok[n] => {}, Err[e] => { return false; } };
        match der::read[b, pb, rb] { Ok[n] => {}, Err[e] => { return false; } };
        if[!rdn_equal[a, ra, b, rb]] { return false; };
        set pa = ra.next;
        set pb = rb.next;
    };
    return !exact || pb == nb.next;
}

// RFC 5280 §7.1 Name comparison of two DER Name TLVs
func names_equal[a: slice[u8], b: slice[u8]] return[bool] {
    if[bytes_eq[a, b]] { return true; };
    return name_prefix[a, b, true];
}

internal func name_is_empty[n: slice[u8]] return[bool] {
    return n.len == 2 && n[0] == SEQUENCE && n[1] == 0;
}

internal func subject_of[b: slice[u8], c: Certificate] return[slice[u8]] {
    return span[b, c.subject_at, c.subject_len];
}

internal func issuer_of[b: slice[u8], c: Certificate] return[slice[u8]] {
    return span[b, c.issuer_at, c.issuer_len];
}

internal func is_self_issued[b: slice[u8], cert: Certificate] return[bool] {
    return names_equal[issuer_of[b, cert], subject_of[b, cert]];
}

// ───────────────────────── host names ─────────────────────────

private func ascii_fold[c: u8] return[u8] {
    if[c >= 65 && c <= 90] { return c + 32; };
    return c;
}

internal func dns_equal[a: slice[u8], b: slice[u8]] return[bool] {
    if[a.len != b.len] { return false; };
    over[i = 0 until a.len] {
        if[ascii_fold[a[i]] != ascii_fold[b[i]]] { return false; };
    };
    return true;
}

// RFC 6125 §6.4: a reference A-label host against a presented dNSName. A
// wildcard is only a whole left-most label ("*.example.com"), matches one
// label, and needs at least two labels after it.
private func dns_name_match[pattern0: slice[u8], host: slice[u8]] return[bool] {
    mut pattern = pattern0;
    if[pattern.len > 1 && pattern[pattern.len - 1] == 46] {
        set pattern = pattern[0 until (pattern.len - 1)];
    };
    if[pattern.len >= 3 && pattern[0] == 42 && pattern[1] == 46] {
        expr rest     = pattern[1 until pattern.len];
        mut dots: i64 = 0;
        over[i = 1 until rest.len] { if[rest[i] == 46] { set dots += 1; }; };
        if[dots < 1] { return false; };
        mut dot: i64 = 0;
        limit[dot < (host.len as i64) && host[dot] != 46] { set dot += 1; };
        if[dot == 0 || dot >= (host.len as i64)] { return false; };
        return dns_equal[rest, host[dot until host.len]];
    };
    return dns_equal[pattern, host];
}

// Convert a reference host (U-labels or A-labels, optional trailing dot)
// to its lower-case A-label form with UTS #46 / IDNA2008. Returns -1 when
// the name is not a valid IDNA host name.
func host_to_ascii[hostname: str, out: mut slice[u8]] return[i64] {
    mut h = hostname as slice[u8];
    if[h.len > 1 && h[h.len - 1] == 46] { set h = h[0 until (h.len - 1)]; };
    match idna::to_ascii[h as str, out] {
        Ok[n] => { return n; },
        Err[e] => { return 0 - 1; },
    };
}

private func san_matches_dns[b: slice[u8], cert: Certificate, host: slice[u8]] return[bool] {
    mut seq = der::tlv[];
    match der::expect[b, cert.san_at, SEQUENCE, seq] { Ok[n] => {}, Err[e] => { return false; } };
    mut at = seq.start;
    limit[at < seq.next] {
        mut name = der::tlv[];
        match der::read[b, at, name] { Ok[n] => {}, Err[e] => { return false; } };
        if[name.tag == 0x82 && dns_name_match[content[b, name], host]] { return true; };
        set at = name.next;
    };
    return false;
}

private func san_has_tag[b: slice[u8], cert: Certificate, tag: u8] return[bool] {
    if[!cert.has_san] { return false; };
    mut seq = der::tlv[];
    match der::expect[b, cert.san_at, SEQUENCE, seq] { Ok[n] => {}, Err[e] => { return false; } };
    mut at = seq.start;
    limit[at < seq.next] {
        mut name = der::tlv[];
        match der::read[b, at, name] { Ok[n] => {}, Err[e] => { return false; } };
        if[name.tag == tag] { return true; };
        set at = name.next;
    };
    return false;
}

// Walk the subject's commonName attributes; call back through `want` so
// both the CN fallback and name constraints share the walk. Returns the
// offset/length of the k-th CN value (k from 0), or -1.
internal func subject_cn[b: slice[u8], cert: Certificate, k: i64, out: mut slice[i64]] return[bool] {
    mut name = der::tlv[];
    match der::expect[b, cert.subject_at, SEQUENCE, name] { Ok[n] => {}, Err[e] => { return false; } };
    mut seen: i64 = 0;
    mut at        = name.start;
    limit[at < name.next] {
        mut rdn = der::tlv[];
        match der::expect[b, at, SET, rdn] { Ok[n] => {}, Err[e] => { return false; } };
        mut ava_at = rdn.start;
        limit[ava_at < rdn.next] {
            mut ava = der::tlv[];
            mut typ = der::tlv[];
            mut val = der::tlv[];
            match der::expect[b, ava_at, SEQUENCE, ava] { Ok[n] => {}, Err[e] => { return false; } };
            match der::expect[b, ava.start, OID, typ] { Ok[n] => {}, Err[e] => { return false; } };
            match der::read[b, typ.next, val] { Ok[n] => {}, Err[e] => { return false; } };
            if[oid_is[b, typ, OID_COMMON_NAME[..]]] {
                if[seen == k] {
                    set out[0] = val.start;
                    set out[1] = val.len;
                    set out[2] = val.tag as i64;
                    return true;
                };
                set seen += 1;
            };
            set ava_at = ava.next;
        };
        set at = rdn.next;
    };
    return false;
}

// a CN value usable as a legacy host name: ASCII LDH labels, optional
// leading "*." wildcard, at least one dot
internal func cn_as_host[v: slice[u8]] return[bool] {
    if[v.len < 3 || v.len > 253] { return false; };
    mut dots: i64  = 0;
    mut label: i64 = 0;
    over[i = 0 until v.len] {
        expr c = v[i];
        if[c == 46] {
            if[label == 0] { return false; };
            set dots += 1;
            set label = 0;
        } elif[c == 42 && i == 0 && v.len > 1 && v[1] == 46] {
            set label = 1;
        } elif[(c >= 97 && c <= 122) || (c >= 65 && c <= 90) || (c >= 48 && c <= 57) || c == 45 || c == 95] {
            set label += 1;
            if[label > 63] { return false; };
        } else {
            return false;
        };
    };
    return dots > 0 && label > 0;
}

internal func cn_fallback_applies[b: slice[u8], cert: Certificate] return[bool] {
    return !san_has_tag[b, cert, 0x82] && !san_has_tag[b, cert, 0x87];
}

private func cn_matches_dns[b: slice[u8], cert: Certificate, host: slice[u8]] return[bool] {
    mut cn: array[i64, 3];
    mut k: i64 = 0;
    limit[subject_cn[b, cert, k, cn[..]]] {
        expr tag = cn[2] as u8;
        expr v   = span[b, cn[0], cn[1]];
        if[(tag == 0x0c || tag == 0x13 || tag == 0x16) && cn_as_host[v]] {
            // a U-label CN is converted like the reference host
            mut a: array[u8, 256];
            expr n = host_to_ascii[v as str, a[..]];
            if[n > 0 && dns_name_match[a[0 until (n as u64)], host]] { return true; };
        };
        set k += 1;
    };
    return false;
}

// DNS host check (RFC 6125): SAN dNSName entries; the subject CN only with
// `cn_fallback` and only when the certificate has no DNS or IP SAN.
func matches_host[b: slice[u8], cert: Certificate, hostname: str, cn_fallback: bool] return[bool] {
    mut a: array[u8, 256];
    expr n = host_to_ascii[hostname, a[..]];
    if[n <= 0] { return false; };
    expr host = a[0 until (n as u64)];
    if[cert.has_san && san_matches_dns[b, cert, host]] { return true; };
    if[cn_fallback && cn_fallback_applies[b, cert]] { return cn_matches_dns[b, cert, host]; };
    return false;
}

func matches_dns[b: slice[u8], cert: Certificate, hostname: str] return[bool] {
    return matches_host[b, cert, hostname, false];
}

func matches_ip[b: slice[u8], cert: Certificate, address: slice[u8]] return[bool] {
    if[!cert.has_san || (address.len != 4 && address.len != 16)] { return false; };
    mut seq = der::tlv[];
    match der::expect[b, cert.san_at, SEQUENCE, seq] { Ok[n] => {}, Err[e] => { return false; } };
    mut at = seq.start;
    limit[at < seq.next] {
        mut name = der::tlv[];
        match der::read[b, at, name] { Ok[n] => {}, Err[e] => { return false; } };
        if[name.tag == 0x87 && name.len == (address.len as i64) &&
            bytes_eq[content[b, name], address]] { return true; };
        set at = name.next;
    };
    return false;
}
