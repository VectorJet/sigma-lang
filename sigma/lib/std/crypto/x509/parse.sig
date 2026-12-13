/*
 * std/crypto/x509/parse — certificate and extension parsing, PEM bundles.
 */

mode[functional];

use[std::crypto::der];
use[std::crypto::pem];
use[std::crypto::error];
use[std::core::strings];
use[std::crypto::x509];

private func parse_basic_constraints[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, value.start, SEQUENCE, seq]?;
    if[seq.next != value.next] { return Err[error::CryptoError.Malformed]; };
    mut at = seq.start;
    if[at < seq.next && b[at] == BOOLEAN] {
        mut flag = der::tlv[];
        der::expect[b, at, BOOLEAN, flag]?;
        if[bool_value[b, flag] != 1] {
            // cA FALSE is the DEFAULT and must be omitted in DER.
            return Err[error::CryptoError.Malformed];
        };
        set cert.is_ca = true;
        set at         = flag.next;
    };
    if[at < seq.next] {
        mut path = der::tlv[];
        der::expect[b, at, INTEGER, path]?;
        set cert.path_len = small_integer[b, path]?;
        set at            = path.next;
        if[!cert.is_ca] { return Err[error::CryptoError.Malformed]; };
    };
    if[at != seq.next] { return Err[error::CryptoError.Malformed]; };
    return Ok[0];
}

private func parse_key_usage[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut bits = der::tlv[];
    der::expect[b, value.start, BIT_STRING, bits]?;
    if[bits.next != value.next || bits.len < 2 || bits.tag != BIT_STRING || !valid_bits[b, bits]] {
        return Err[error::CryptoError.Malformed];
    };
    set cert.digital_signature  = bit_set[b, bits, 0];
    set cert.x.key_encipherment = bit_set[b, bits, 2];
    set cert.x.key_agreement    = bit_set[b, bits, 4];
    set cert.key_cert_sign      = bit_set[b, bits, 5];
    set cert.x.crl_sign         = bit_set[b, bits, 6];
    set cert.has_key_usage      = true;
    return Ok[0];
}

// GeneralNames: a non-empty SEQUENCE of well-formed GeneralName values
private func check_general_names[b: slice[u8], seq: der::Tlv] return[i64!error::CryptoError] {
    if[seq.start == seq.next] { return Err[error::CryptoError.Malformed]; };
    mut at = seq.start;
    limit[at < seq.next] {
        mut name = der::tlv[];
        der::read[b, at, name]?;
        if[name.next > seq.next] { return Err[error::CryptoError.Malformed]; };
        if[name.tag != 0xa0 && name.tag != 0x81 && name.tag != 0x82 &&
            name.tag != 0xa3 && name.tag != 0xa4 && name.tag != 0xa5 &&
            name.tag != 0x86 && name.tag != 0x87 && name.tag != 0x88] {
            return Err[error::CryptoError.Malformed];
        };
        if[name.tag == 0x82 || name.tag == 0x86 || name.tag == 0x81] {
            over[i = 0 until (name.len as u64)] {
                if[b[(name.start as u64) + i] > 127] {
                    return Err[error::CryptoError.Malformed];
                };
            };
        };
        if[name.tag == 0xa4] {
            mut dn = der::tlv[];
            der::expect[b, name.start, SEQUENCE, dn]?;
            if[dn.next != name.next] { return Err[error::CryptoError.Malformed]; };
        };
        set at = name.next;
    };
    return Ok[0];
}

private func parse_san[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, value.start, SEQUENCE, seq]?;
    if[seq.next != value.next] { return Err[error::CryptoError.Malformed]; };
    check_general_names[b, seq]?;
    mut at = seq.start;
    limit[at < seq.next] {
        mut name = der::tlv[];
        der::read[b, at, name]?;
        if[name.tag == 0x87 && name.len != 4 && name.len != 16] {
            return Err[error::CryptoError.Malformed];
        };
        if[(name.tag == 0x82 || name.tag == 0x86 || name.tag == 0x81) && name.len == 0] {
            return Err[error::CryptoError.Malformed];
        };
        set at = name.next;
    };
    set cert.has_san = true;
    set cert.san_at  = value.start;
    set cert.san_len = value.len;
    return Ok[0];
}

private func parse_eku[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, value.start, SEQUENCE, seq]?;
    if[seq.next != value.next || seq.start == seq.next] {
        return Err[error::CryptoError.Malformed];
    };
    mut at = seq.start;
    limit[at < seq.next] {
        mut oid = der::tlv[];
        der::expect[b, at, OID, oid]?;
        if[!valid_oid[b, oid]] { return Err[error::CryptoError.Malformed]; };
        if[oid_is[b, oid, OID_SERVER_AUTH[..]]] { set cert.server_auth = true; };
        if[oid_is[b, oid, OID_OCSP_SIGNING[..]]] { set cert.x.ocsp_signing = true; };
        if[oid_is[b, oid, OID_ANY_EKU[..]]] { set cert.any_eku = true; };
        set at = oid.next;
    };
    set cert.has_eku = true;
    return Ok[0];
}

// KeyIdentifier OCTET STRING (subjectKeyIdentifier)
private func parse_skid[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut id = der::tlv[];
    der::expect[b, value.start, OCTET_STRING, id]?;
    if[id.next != value.next] { return Err[error::CryptoError.Malformed]; };
    set cert.x.skid_at  = id.start;
    set cert.x.skid_len = id.len;
    return Ok[0];
}

// AuthorityKeyIdentifier ::= SEQUENCE { keyIdentifier [0], authorityCertIssuer [1], authorityCertSerialNumber [2] }
private func parse_akid[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, value.start, SEQUENCE, seq]?;
    if[seq.next != value.next] { return Err[error::CryptoError.Malformed]; };
    mut at        = seq.start;
    mut last: i64 = 0 - 1;
    limit[at < seq.next] {
        mut f = der::tlv[];
        der::read[b, at, f]?;
        mut tag: i64 = 0 - 1;
        if[f.tag == 0x80] { set tag = 0; };
        if[f.tag == 0xa1] { set tag = 1; };
        if[f.tag == 0x82] { set tag = 2; };
        if[tag <= last] { return Err[error::CryptoError.Malformed]; };
        set last = tag;
        if[tag == 0] {
            set cert.x.akid_at  = f.start;
            set cert.x.akid_len = f.len;
        };
        set at = f.next;
    };
    return Ok[0];
}

// NameConstraints ::= SEQUENCE { permittedSubtrees [0], excludedSubtrees [1] };
// each GeneralSubtree has minimum 0 (omitted) and no maximum (RFC 5280 §4.2.1.10).
private func parse_name_constraints[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, value.start, SEQUENCE, seq]?;
    if[seq.next != value.next || seq.start == seq.next] { return Err[error::CryptoError.Malformed]; };
    mut at        = seq.start;
    mut last: i64 = 0 - 1;
    limit[at < seq.next] {
        mut part = der::tlv[];
        der::read[b, at, part]?;
        mut tag: i64 = 0 - 1;
        if[part.tag == 0xa0] { set tag = 0; };
        if[part.tag == 0xa1] { set tag = 1; };
        if[tag <= last || part.start == part.next] { return Err[error::CryptoError.Malformed]; };
        set last   = tag;
        mut sub_at = part.start;
        limit[sub_at < part.next] {
            mut sub = der::tlv[];
            der::expect[b, sub_at, SEQUENCE, sub]?;
            mut base = der::tlv[];
            der::read[b, sub.start, base]?;
            if[base.next != sub.next] { return Err[error::CryptoError.Malformed]; };
            if[base.tag == 0x87 && base.len != 8 && base.len != 32] {
                return Err[error::CryptoError.Malformed];
            };
            set sub_at = sub.next;
        };
        if[sub_at != part.next] { return Err[error::CryptoError.Malformed]; };
        set at = part.next;
    };
    set cert.x.nc_at  = value.start;
    set cert.x.nc_len = value.len;
    return Ok[0];
}

// certificatePolicies: non-empty, each policy OID at most once
private func parse_policies[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, value.start, SEQUENCE, seq]?;
    if[seq.next != value.next || seq.start == seq.next] { return Err[error::CryptoError.Malformed]; };
    mut at = seq.start;
    limit[at < seq.next] {
        mut info = der::tlv[];
        der::expect[b, at, SEQUENCE, info]?;
        mut oid = der::tlv[];
        der::expect[b, info.start, OID, oid]?;
        if[!valid_oid[b, oid] || oid.len > MAX_OID] { return Err[error::CryptoError.Malformed]; };
        if[oid.next != info.next] {
            mut quals = der::tlv[];
            der::expect[b, oid.next, SEQUENCE, quals]?;
            if[quals.next != info.next || quals.start == quals.next] { return Err[error::CryptoError.Malformed]; };
        };
        mut prior = seq.start;
        limit[prior < at] {
            mut pi = der::tlv[];
            der::expect[b, prior, SEQUENCE, pi]?;
            mut po = der::tlv[];
            der::expect[b, pi.start, OID, po]?;
            if[bytes_eq[content[b, po], content[b, oid]]] { return Err[error::CryptoError.Malformed]; };
            set prior = pi.next;
        };
        set at = info.next;
    };
    set cert.x.has_policies = true;
    set cert.x.cp_at        = value.start;
    set cert.x.cp_len       = value.len;
    return Ok[0];
}

private func parse_policy_mappings[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, value.start, SEQUENCE, seq]?;
    if[seq.next != value.next || seq.start == seq.next] { return Err[error::CryptoError.Malformed]; };
    mut at = seq.start;
    limit[at < seq.next] {
        mut m = der::tlv[];
        der::expect[b, at, SEQUENCE, m]?;
        mut a = der::tlv[];
        der::expect[b, m.start, OID, a]?;
        mut s = der::tlv[];
        der::expect[b, a.next, OID, s]?;
        if[s.next != m.next || !valid_oid[b, a] || !valid_oid[b, s] ||
            a.len > MAX_OID || s.len > MAX_OID] {
            return Err[error::CryptoError.Malformed];
        };
        set at = m.next;
    };
    set cert.x.pm_at  = value.start;
    set cert.x.pm_len = value.len;
    return Ok[0];
}

private func parse_policy_constraints[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, value.start, SEQUENCE, seq]?;
    if[seq.next != value.next || seq.start == seq.next] { return Err[error::CryptoError.Malformed]; };
    mut at        = seq.start;
    mut last: i64 = 0 - 1;
    limit[at < seq.next] {
        mut f = der::tlv[];
        der::read[b, at, f]?;
        mut tag: i64 = 0 - 1;
        if[f.tag == 0x80] { set tag = 0; };
        if[f.tag == 0x81] { set tag = 1; };
        if[tag <= last] { return Err[error::CryptoError.Malformed]; };
        set last  = tag;
        mut v     = f;
        set v.tag = INTEGER;
        expr n    = small_integer[b, v]?;
        if[tag == 0] { set cert.x.require_explicit = n; } else { set cert.x.inhibit_mapping = n; };
        set at = f.next;
    };
    return Ok[0];
}

private func parse_inhibit_any[b: slice[u8], value: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut n = der::tlv[];
    der::expect[b, value.start, INTEGER, n]?;
    if[n.next != value.next] { return Err[error::CryptoError.Malformed]; };
    set cert.x.inhibit_any = small_integer[b, n]?;
    return Ok[0];
}

// CRLDistributionPoints / FreshestCRL: SEQUENCE OF DistributionPoint
private func check_distribution_points[b: slice[u8], value: der::Tlv] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, value.start, SEQUENCE, seq]?;
    if[seq.next != value.next || seq.start == seq.next] { return Err[error::CryptoError.Malformed]; };
    mut at = seq.start;
    limit[at < seq.next] {
        mut dp = der::tlv[];
        der::expect[b, at, SEQUENCE, dp]?;
        mut f_at      = dp.start;
        mut last: i64 = 0 - 1;
        limit[f_at < dp.next] {
            mut f = der::tlv[];
            der::read[b, f_at, f]?;
            mut tag: i64 = 0 - 1;
            if[f.tag == 0xa0] { set tag = 0; };
            if[f.tag == 0x81] { set tag = 1; };
            if[f.tag == 0xa2] { set tag = 2; };
            if[tag <= last] { return Err[error::CryptoError.Malformed]; };
            set last = tag;
            if[tag == 2] {
                mut names = f;
                check_general_names[b, names]?;
            };
            set f_at = f.next;
        };
        if[last < 0] { return Err[error::CryptoError.Malformed]; };
        set at = dp.next;
    };
    return Ok[0];
}

// SignedCertificateTimestampList (RFC 6962 §3.3): an OCTET STRING holding
// the TLS-encoded list
private func parse_sct_list[
    b: slice[u8],
    ext_at: i64,
    ext: der::Tlv,
    value: der::Tlv,
    cert: Certificate,
] return[i64!error::CryptoError] {
    mut inner = der::tlv[];
    der::expect[b, value.start, OCTET_STRING, inner]?;
    if[inner.next != value.next] { return Err[error::CryptoError.Malformed]; };
    set cert.x.sct_ext_at  = ext_at;
    set cert.x.sct_ext_len = ext.next - ext_at;
    set cert.x.sct_at      = inner.start;
    set cert.x.sct_len     = inner.len;
    return Ok[0];
}

private func parse_extensions[b: slice[u8], wrapper: der::Tlv, cert: Certificate] return[i64!error::CryptoError] {
    mut seq = der::tlv[];
    der::expect[b, wrapper.start, SEQUENCE, seq]?;
    if[seq.next != wrapper.next || seq.start == seq.next] { return Err[error::CryptoError.Malformed]; };
    mut at = seq.start;
    limit[at < seq.next] {
        mut ext = der::tlv[];
        der::expect[b, at, SEQUENCE, ext]?;
        mut oid = der::tlv[];
        der::expect[b, ext.start, OID, oid]?;
        if[!valid_oid[b, oid]] { return Err[error::CryptoError.Malformed]; };
        // Extension identifiers are unique within the Extensions sequence.
        mut prior_at = seq.start;
        limit[prior_at < at] {
            mut prior_ext = der::tlv[];
            der::expect[b, prior_at, SEQUENCE, prior_ext]?;
            mut prior_oid = der::tlv[];
            der::expect[b, prior_ext.start, OID, prior_oid]?;
            if[oid_is[b, oid, content[b, prior_oid]]] {
                return Err[error::CryptoError.Malformed];
            };
            set prior_at = prior_ext.next;
        };
        mut field    = oid.next;
        mut critical = false;
        mut next     = der::tlv[];
        der::read[b, field, next]?;
        if[next.tag == BOOLEAN] {
            // critical FALSE is the DEFAULT and must be omitted in DER
            if[bool_value[b, next] != 1] { return Err[error::CryptoError.Malformed]; };
            set critical = true;
            set field    = next.next;
        };
        mut value = der::tlv[];
        der::expect[b, field, OCTET_STRING, value]?;
        if[value.next != ext.next] { return Err[error::CryptoError.Malformed]; };
        if[oid_is[b, oid, OID_BASIC_CONSTRAINTS[..]]] {
            parse_basic_constraints[b, value, cert]?;
            set cert.has_basic_constraints = true;
        } elif[oid_is[b, oid, OID_KEY_USAGE[..]]] {
            parse_key_usage[b, value, cert]?;
        } elif[oid_is[b, oid, OID_SUBJECT_ALT_NAME[..]]] {
            parse_san[b, value, cert]?;
        } elif[oid_is[b, oid, OID_EXTENDED_KEY_USAGE[..]]] {
            parse_eku[b, value, cert]?;
        } elif[oid_is[b, oid, OID_SUBJECT_KEY_ID[..]]] {
            if[critical] { return Err[error::CryptoError.Malformed]; };
            parse_skid[b, value, cert]?;
        } elif[oid_is[b, oid, OID_AUTHORITY_KEY_ID[..]]] {
            if[critical] { return Err[error::CryptoError.Malformed]; };
            parse_akid[b, value, cert]?;
        } elif[oid_is[b, oid, OID_NAME_CONSTRAINTS[..]]] {
            parse_name_constraints[b, value, cert]?;
        } elif[oid_is[b, oid, OID_CERT_POLICIES[..]]] {
            parse_policies[b, value, cert]?;
        } elif[oid_is[b, oid, OID_POLICY_MAPPINGS[..]]] {
            parse_policy_mappings[b, value, cert]?;
        } elif[oid_is[b, oid, OID_POLICY_CONSTRAINTS[..]]] {
            parse_policy_constraints[b, value, cert]?;
        } elif[oid_is[b, oid, OID_INHIBIT_ANY[..]]] {
            parse_inhibit_any[b, value, cert]?;
        } elif[oid_is[b, oid, OID_CRL_DP[..]]] {
            check_distribution_points[b, value]?;
            set cert.x.crldp_at  = value.start;
            set cert.x.crldp_len = value.len;
        } elif[oid_is[b, oid, OID_FRESHEST_CRL[..]]] {
            if[critical] { set cert.unknown_critical = true; };
            check_distribution_points[b, value]?;
            set cert.x.freshest_at  = value.start;
            set cert.x.freshest_len = value.len;
        } elif[oid_is[b, oid, OID_SCT_LIST[..]]] {
            if[critical] { return Err[error::CryptoError.Malformed]; };
            parse_sct_list[b, at, ext, value, cert]?;
        } elif[oid_is[b, oid, OID_CT_POISON[..]]] {
            set cert.x.ct_poison = true;
        } elif[oid_is[b, oid, OID_OCSP_NOCHECK[..]]] {
            set cert.x.ocsp_nocheck = true;
        } elif[oid_is[b, oid, OID_AIA[..]] || oid_is[b, oid, OID_SIA[..]] ||
            oid_is[b, oid, OID_ISSUER_ALT_NAME[..]]] {
            if[critical] { set cert.unknown_critical = true; };
        } else {
            if[critical] { set cert.unknown_critical = true; };
        };
        set at = ext.next;
    };
    return Ok[0];
}

// Parse one certificate at absolute offset `at` in b. Every saved offset is
// relative to b, so several certificates can share one concatenated buffer.
func parse_at[b: slice[u8], at: i64, cert: Certificate] return[i64!error::CryptoError] {
    set cert.der_at = at;
    mut root        = der::tlv[];
    der::expect[b, at, SEQUENCE, root]?;
    set cert.der_len = root.next - at;
    mut tbs          = der::tlv[];
    der::expect[b, root.start, SEQUENCE, tbs]?;
    set cert.tbs_at  = root.start;
    set cert.tbs_len = tbs.next - root.start;
    mut outer_alg    = der::tlv[];
    der::expect[b, tbs.next, SEQUENCE, outer_alg]?;
    mut sig = der::tlv[];
    der::expect[b, outer_alg.next, BIT_STRING, sig]?;
    if[sig.next != root.next || sig.len < 2 || b[sig.start] != 0] {
        return Err[error::CryptoError.Malformed];
    };
    parse_signature_params[b, outer_alg, cert.sig]?;

    mut pos                 = tbs.start;
    mut optional_stage: i64 = 0;
    mut item                = der::tlv[];
    der::read[b, pos, item]?;
    if[item.tag == 0xa0] {
        mut ver = der::tlv[];
        der::expect[b, item.start, INTEGER, ver]?;
        if[ver.len != 1 || ver.next != item.next || b[ver.start] == 0 || b[ver.start] > 2] {
            return Err[error::CryptoError.Malformed];
        };
        set cert.version = b[ver.start] as i64;
        set pos          = item.next;
    };
    mut serial = der::tlv[];
    der::expect[b, pos, INTEGER, serial]?;
    // RFC 5280 caps serials at 20 octets; a non-positive serial is tolerated
    // (old CAs issued them) but must still be a canonical INTEGER.
    if[serial.len < 1 || serial.len > 21 ||
        (serial.len > 1 && ((b[serial.start] == 0 && (b[serial.start + 1] & 0x80) == 0) ||
            (b[serial.start] == 0xff && (b[serial.start + 1] & 0x80) != 0)))] {
        return Err[error::CryptoError.Malformed];
    };
    set cert.x.serial_at  = serial.start;
    set cert.x.serial_len = serial.len;
    set pos               = serial.next;
    mut inner_alg         = der::tlv[];
    der::expect[b, pos, SEQUENCE, inner_alg]?;
    if[!bytes_eq[b[pos until inner_alg.next], b[tbs.next until outer_alg.next]]] {
        return Err[error::CryptoError.Malformed];
    };
    set cert.signature_algorithm = cert.sig.alg;
    set pos                      = inner_alg.next;

    mut issuer = der::tlv[];
    der::expect[b, pos, SEQUENCE, issuer]?;
    set cert.issuer_at  = pos;
    set cert.issuer_len = issuer.next - pos;
    set pos             = issuer.next;

    mut validity = der::tlv[];
    der::expect[b, pos, SEQUENCE, validity]?;
    mut before = der::tlv[];
    der::read[b, validity.start, before]?;
    if[before.tag != 0x17 && before.tag != 0x18] {
        return Err[error::CryptoError.Malformed];
    };
    mut after = der::tlv[];
    der::read[b, before.next, after]?;
    if[(after.tag != 0x17 && after.tag != 0x18) || after.next != validity.next] {
        return Err[error::CryptoError.Malformed];
    };
    set cert.not_before_at  = before.start;
    set cert.not_before_len = before.len;
    set cert.not_after_at   = after.start;
    set cert.not_after_len  = after.len;
    set pos                 = validity.next;

    mut subject = der::tlv[];
    der::expect[b, pos, SEQUENCE, subject]?;
    set cert.subject_at  = pos;
    set cert.subject_len = subject.next - pos;
    set pos              = subject.next;

    mut spki = der::tlv[];
    der::expect[b, pos, SEQUENCE, spki]?;
    set cert.spki_at  = pos;
    set cert.spki_len = spki.next - pos;
    mut spki_alg      = der::tlv[];
    der::expect[b, spki.start, SEQUENCE, spki_alg]?;
    mut key_bits = der::tlv[];
    der::expect[b, spki_alg.next, BIT_STRING, key_bits]?;
    if[key_bits.next != spki.next || key_bits.len < 1 || b[key_bits.start] != 0] {
        return Err[error::CryptoError.Malformed];
    };
    set cert.x.key_at  = key_bits.start + 1;
    set cert.x.key_len = key_bits.len - 1;
    set pos            = spki.next;

    limit[pos < tbs.next] {
        mut opt = der::tlv[];
        der::read[b, pos, opt]?;
        if[opt.tag == 0x81] {
            if[cert.version == 0 || optional_stage > 0 || !valid_bits[b, opt]] {
                return Err[error::CryptoError.Malformed];
            };
            set optional_stage = 1;
        } elif[opt.tag == 0x82] {
            if[cert.version == 0 || optional_stage > 1 || !valid_bits[b, opt]] {
                return Err[error::CryptoError.Malformed];
            };
            set optional_stage = 2;
        } elif[opt.tag == 0xa3] {
            if[cert.version != 2 || optional_stage > 2] {
                return Err[error::CryptoError.Malformed];
            };
            parse_extensions[b, opt, cert]?;
            set cert.x.ext_at  = pos;
            set cert.x.ext_len = opt.next - pos;
            set optional_stage = 3;
        } else {
            return Err[error::CryptoError.Malformed];
        };
        set pos = opt.next;
    };
    if[pos != tbs.next] { return Err[error::CryptoError.Malformed]; };
    set cert.signature_at  = sig.start + 1;
    set cert.signature_len = sig.len - 1;
    return Ok[cert.der_len];
}

func parse[der_bytes: slice[u8], cert: Certificate] return[i64!error::CryptoError] {
    expr n = parse_at[der_bytes, 0, cert]?;
    if[n != (der_bytes.len as i64)] { return Err[error::CryptoError.Malformed]; };
    return Ok[n];
}

// Decode PEM CERTIFICATE blocks and append their DER bytes and records at
// caller-selected offsets. This lets a TLS peer chain and the local trust
// bundle share one DER buffer without rebasing the parsed offset views.
func parse_pem_bundle_append[
    text: str,
    der_bytes: mut slice[u8],
    der_start: i64,
    certs: mut slice[Certificate],
    certs_start: i64,
] return[i64!error::CryptoError] {
    expr t = text as slice[u8];
    if[der_start < 0 || der_start > (der_bytes.len as i64) ||
        certs_start < 0 || certs_start > (certs.len as i64)] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut from: i64  = 0;
    mut used: i64  = der_start;
    mut count: i64 = certs_start;
    limit[from < (t.len as i64)] {
        limit[from < (t.len as i64) && (t[from] == 32 || t[from] == 9 || t[from] == 10 || t[from] == 13)] {
            set from += 1;
        };
        if[from == (t.len as i64)] { break; };
        if[count >= (certs.len as i64) || used >= (der_bytes.len as i64)] {
            return Err[error::CryptoError.BufferTooSmall];
        };
        expr begin_marker = "-----BEGIN CERTIFICATE-----" as slice[u8];
        if[(t.len as i64) - from < (begin_marker.len as i64) ||
            !bytes_eq[t[from until (from + (begin_marker.len as i64))], begin_marker]] {
            return Err[error::CryptoError.Malformed];
        };
        mut block  = pem::block[];
        expr n     = pem::decode_from[text, from, der_bytes[used until der_bytes.len], block]?;
        expr label = t[(block.label_at as u64) until ((block.label_at + block.label_len) as u64)] as str;
        if[!strings::equal[label, "CERTIFICATE"] || n == 0] {
            return Err[error::CryptoError.Malformed];
        };
        mut cert    = certificate[];
        expr parsed = parse_at[der_bytes, used, cert]?;
        if[parsed != n] { return Err[error::CryptoError.Malformed]; };
        set certs[count] = cert;
        set count += 1;
        set used += n;
        set from = block.next;
    };
    if[count == certs_start] { return Err[error::CryptoError.Malformed]; };
    return Ok[count - certs_start];
}

// Decode one or more PEM CERTIFICATE blocks into a new concatenated DER
// buffer. Records point into the supplied buffer; keep it alive.
func parse_pem_bundle[
    text: str,
    der_bytes: mut slice[u8],
    certs: mut slice[Certificate],
] return[i64!error::CryptoError] {
    return parse_pem_bundle_append[text, der_bytes, 0, certs, 0];
}
