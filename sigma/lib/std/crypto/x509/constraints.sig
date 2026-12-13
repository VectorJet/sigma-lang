/*
 * std/crypto/x509/constraints — name constraints (RFC 5280 §4.2.1.10).
 */

mode[functional];

use[std::crypto::der];
use[std::crypto::x509];

private func ends_with_fold[s: slice[u8], suffix: slice[u8]] return[bool] {
    if[suffix.len > s.len] { return false; };
    return dns_equal[s[(s.len - suffix.len) until s.len], suffix];
}

// dNSName c constrains n: "" matches all; ".x" only proper subdomains;
// "x" itself and its subdomains
private func dns_in_subtree[n0: slice[u8], c0: slice[u8]] return[bool] {
    mut n = n0;
    mut c = c0;
    if[n.len > 1 && n[n.len - 1] == 46] { set n = n[0 until (n.len - 1)]; };
    if[c.len > 1 && c[c.len - 1] == 46] { set c = c[0 until (c.len - 1)]; };
    if[c.len == 0] { return true; };
    if[c[0] == 46] { return n.len > c.len && ends_with_fold[n, c]; };
    if[dns_equal[n, c]] { return true; };
    return n.len > c.len && ends_with_fold[n, c] && n[n.len - c.len - 1] == 46;
}

private func last_at[s: slice[u8]] return[i64] {
    mut k: i64 = (s.len as i64) - 1;
    limit[k >= 0 && s[k] != 64] { set k -= 1; };
    return k;
}

// rfc822Name: "user@host" exact mailbox, "host" all mailboxes there,
// ".domain" any host below the domain
private func email_in_subtree[n: slice[u8], c: slice[u8]] return[bool] {
    expr nat = last_at[n];
    if[nat < 0] { return false; };
    expr host = n[((nat + 1) as u64) until n.len];
    if[c.len == 0] { return true; };
    expr cat = last_at[c];
    if[cat >= 0] {
        return n.len == c.len && bytes_eq[n[0 until (nat as u64)], c[0 until (cat as u64)]] &&
            dns_equal[host, c[((cat + 1) as u64) until c.len]];
    };
    if[c[0] == 46] { return host.len > c.len && ends_with_fold[host, c]; };
    return dns_equal[host, c];
}

// the host of an absolute URI with an authority; empty when there is none
private func uri_host[u: slice[u8], out: mut slice[i64]] return[bool] {
    mut k: i64 = 0;
    limit[k < (u.len as i64) && u[k] != 58] { set k += 1; };
    if[k == 0 || k + 3 > (u.len as i64) || u[k + 1] != 47 || u[k + 2] != 47] { return false; };
    mut start = k + 3;
    mut end   = start;
    limit[end < (u.len as i64) && u[end] != 47 && u[end] != 63 && u[end] != 35] { set end += 1; };
    // drop userinfo
    mut i = start;
    limit[i < end] { if[u[i] == 64] { set start = i + 1; }; set i += 1; };
    if[start < end && u[start] == 91] { return false; }; // IP literal
    mut j = start;
    limit[j < end && u[j] != 58] { set j += 1; };
    if[j == start] { return false; };
    set out[0] = start;
    set out[1] = j - start;
    return true;
}

private func uri_in_subtree[n: slice[u8], c: slice[u8]] return[i64] {
    // 1 match, 0 no match, -1 cannot evaluate
    mut h: array[i64, 2];
    if[!uri_host[n, h[..]]] { return 0 - 1; };
    expr host = span[n, h[0], h[1]];
    if[c.len == 0] { return 1; };
    if[c[0] == 46] {
        if[host.len > c.len && ends_with_fold[host, c]] { return 1; };
        return 0;
    };
    if[dns_equal[host, c]] { return 1; };
    return 0;
}

private func ip_in_subtree[n: slice[u8], c: slice[u8]] return[bool] {
    if[c.len != 2 * n.len] { return false; };
    expr k = n.len;
    over[i = 0 until k] {
        if[(n[i] & c[k + i]) != (c[i] & c[k + i])] { return false; };
    };
    return true;
}

// one presented name (tag + bytes in nb) against one subtree base (in cb):
// 1 inside, 0 outside, -1 type cannot be evaluated
private func name_in_subtree[tag: u8, nb: slice[u8], n: der::Tlv, cb: slice[u8], c: der::Tlv] return[i64] {
    if[tag == 0x82] { if[dns_in_subtree[content[nb, n], content[cb, c]]] { return 1; }; return 0; };
    if[tag == 0x81] { if[email_in_subtree[content[nb, n], content[cb, c]]] { return 1; }; return 0; };
    if[tag == 0x87] { if[ip_in_subtree[content[nb, n], content[cb, c]]] { return 1; }; return 0; };
    if[tag == 0x86] { return uri_in_subtree[content[nb, n], content[cb, c]]; };
    if[tag == 0xa4] {
        // directoryName: n and c are [4] wrappers around a Name
        mut nn = der::tlv[];
        mut cn = der::tlv[];
        match der::expect[nb, n.start, SEQUENCE, nn] { Ok[x] => {}, Err[e] => { return 0 - 1; } };
        match der::expect[cb, c.start, SEQUENCE, cn] { Ok[x] => {}, Err[e] => { return 0 - 1; } };
        if[name_prefix[whole[cb, c.start, cn], whole[nb, n.start, nn], false]] { return 1; };
        return 0;
    };
    return 0 - 1;
}

// check one name against a CA's NameConstraints value (in cb at nc_at)
private func name_permitted[tag: u8, nb: slice[u8], n: der::Tlv, cb: slice[u8], nc_at: i64] return[bool] {
    mut seq = der::tlv[];
    match der::expect[cb, nc_at, SEQUENCE, seq] { Ok[x] => {}, Err[e] => { return false; } };
    mut at = seq.start;
    limit[at < seq.next] {
        mut part = der::tlv[];
        match der::read[cb, at, part] { Ok[x] => {}, Err[e] => { return false; } };
        expr excluded = part.tag == 0xa1;
        mut have_type = false;
        mut inside    = false;
        mut sub_at    = part.start;
        limit[sub_at < part.next] {
            mut sub  = der::tlv[];
            mut base = der::tlv[];
            match der::expect[cb, sub_at, SEQUENCE, sub] { Ok[x] => {}, Err[e] => { return false; } };
            match der::read[cb, sub.start, base] { Ok[x] => {}, Err[e] => { return false; } };
            if[base.tag == tag] {
                set have_type = true;
                expr r        = name_in_subtree[tag, nb, n, cb, base];
                if[r < 0] { return false; };
                if[r == 1] { set inside = true; };
            };
            set sub_at = sub.next;
        };
        if[excluded && inside] { return false; };
        if[!excluded && have_type && !inside] { return false; };
        set at = part.next;
    };
    return true;
}

// Every name of `subject` (in sb) satisfies the constraints of `ca` (in cb).
// Names: the subject DN, its emailAddress attributes, every SAN, and with
// `cn_hosts` the CN values a legacy CN-fallback would accept.
internal func names_permitted[
    sb: slice[u8],
    subject: Certificate,
    cb: slice[u8],
    ca: Certificate,
    cn_hosts: bool,
] return[bool] {
    if[ca.x.nc_len == 0] { return true; };
    expr dn = subject_of[sb, subject];
    if[!name_is_empty[dn]] {
        // the subject as a directoryName: wrap it in a [4] view
        mut wrap: array[u8, 4096];
        if[dn.len + 4 > 4096] { return false; };
        mut hl: i64 = 2;
        set wrap[0] = 0xa4;
        if[dn.len < 128] {
            set wrap[1] = dn.len as u8;
        } elif[dn.len < 256] {
            set wrap[1] = 0x81; set wrap[2] = dn.len as u8; set hl = 3;
        } else {
            set wrap[1] = 0x82; set wrap[2] = (dn.len >> 8) as u8; set wrap[3] = (dn.len & 255) as u8; set hl = 4;
        };
        over[i = 0 until dn.len] { set wrap[(hl as u64) + i] = dn[i]; };
        mut t = der::tlv[];
        match der::read[wrap[0 until ((hl as u64) + dn.len)], 0, t] { Ok[x] => {}, Err[e] => { return false; } };
        if[!name_permitted[0xa4, wrap[0 until ((hl as u64) + dn.len)], t, cb, ca.x.nc_at]] { return false; };
        // emailAddress attributes are rfc822Names
        mut name = der::tlv[];
        match der::expect[sb, subject.subject_at, SEQUENCE, name] { Ok[x] => {}, Err[e] => { return false; } };
        mut at = name.start;
        limit[at < name.next] {
            mut rdn = der::tlv[];
            match der::expect[sb, at, SET, rdn] { Ok[x] => {}, Err[e] => { return false; } };
            mut ava_at = rdn.start;
            limit[ava_at < rdn.next] {
                mut ava = der::tlv[];
                mut typ = der::tlv[];
                mut val = der::tlv[];
                match der::expect[sb, ava_at, SEQUENCE, ava] { Ok[x] => {}, Err[e] => { return false; } };
                match der::expect[sb, ava.start, OID, typ] { Ok[x] => {}, Err[e] => { return false; } };
                match der::read[sb, typ.next, val] { Ok[x] => {}, Err[e] => { return false; } };
                if[oid_is[sb, typ, OID_EMAIL_ADDRESS[..]] &&
                    !name_permitted[0x81, sb, val, cb, ca.x.nc_at]] { return false; };
                set ava_at = ava.next;
            };
            set at = rdn.next;
        };
    };
    if[subject.has_san] {
        mut seq = der::tlv[];
        match der::expect[sb, subject.san_at, SEQUENCE, seq] { Ok[x] => {}, Err[e] => { return false; } };
        mut at = seq.start;
        limit[at < seq.next] {
            mut gn = der::tlv[];
            match der::read[sb, at, gn] { Ok[x] => {}, Err[e] => { return false; } };
            if[!name_permitted[gn.tag, sb, gn, cb, ca.x.nc_at]] { return false; };
            set at = gn.next;
        };
    };
    if[cn_hosts && cn_fallback_applies[sb, subject]] {
        mut cn: array[i64, 3];
        mut k: i64 = 0;
        limit[subject_cn[sb, subject, k, cn[..]]] {
            expr v = span[sb, cn[0], cn[1]];
            if[cn_as_host[v]] {
                mut t       = der::tlv[];
                set t.tag   = 0x82;
                set t.start = cn[0];
                set t.len   = cn[1];
                set t.next  = cn[0] + cn[1];
                if[!name_permitted[0x82, sb, t, cb, ca.x.nc_at]] { return false; };
            };
            set k += 1;
        };
    };
    return true;
}
