/*
 * std/crypto/x509/path — path building: verify, validate_chain, the system CA bundle.
 */

mode[functional];

use[std::core::strings];
use[std::fs::file];
use[std::process::env];
use[std::fs::error as fs_error];
use[std::crypto::x509];

store Search {
    mut best: Status;
    mut path: array[i64, 16];
}

private func note[s: Search, st: Status] {
    if[s.best == Status.UnknownIssuer || s.best == Status.Valid] { set s.best = st; };
}

// the checks that need the whole path: name constraints, policies,
// revocation and CT. path[0] is the target, path[n] the trust anchor.
private func check_path[
    b: slice[u8],
    certs: slice[Certificate],
    count: i64,
    path: slice[i64],
    n: i64,
    opts: Options,
] return[Status] {
    // name constraints: each CA (anchor included) constrains everything below
    // it, except self-issued intermediates
    mut j: i64 = 1;
    limit[j <= n] {
        expr ca = certs[path[j]];
        if[ca.x.nc_len > 0] {
            mut i: i64 = 0;
            limit[i < j] {
                expr c = certs[path[i]];
                if[(i == 0 || !is_self_issued[b, c]) &&
                    !names_permitted[b, c, b, ca, i == 0 && opts.cn_fallback]] {
                    return Status.NameConstraints;
                };
                set i += 1;
            };
        };
        set j += 1;
    };
    if[!check_policies[b, certs, path, n, opts]] { return Status.Policy; };
    if[opts.revocation != RevocationMode.None] {
        mut ctx = RevCtx[n = n];
        over[i = 0 until ((n + 1) as u64)] { set ctx.path[i] = path[i]; };
        mut k: i64 = 0;
        limit[k < n] {
            expr st = revocation_status[b, certs, count, ctx, k, opts, 0];
            if[st == REV_REVOKED] { return Status.Revoked; };
            if[st == REV_UNKNOWN && opts.revocation == RevocationMode.HardFail] { return Status.RevocationUnknown; };
            set k += 1;
        };
    };
    if[opts.ct_min_scts > 0 &&
        (n < 1 || valid_sct_count[b, certs[path[0]], certs[path[1]], opts] < opts.ct_min_scts)] {
        return Status.CertificateTransparency;
    };
    return Status.Valid;
}

private func path_contains[path: slice[i64], depth: i64, index: i64] return[bool] {
    over[i = 0 until (depth as u64)] {
        if[path[i] == index] { return true; };
    };
    return false;
}

private func path_step[
    b: slice[u8],
    certs: slice[Certificate],
    count: i64,
    current_index: i64,
    depth: i64,
    ca_below: i64,
    opts: Options,
    s: Search,
] return[bool] {
    if[depth >= MAX_DEPTH - 1] { note[s, Status.PathTooLong]; return false; };
    expr current = certs[current_index];
    mut i: i64   = 0;
    limit[i < count] {
        if[i != current_index && !path_contains[s.path[..], depth, i] &&
            key_ids_compatible[b, current, certs[i]] && name_matches_issuer[b, current, certs[i]]] {
            expr candidate = certs[i];
            if[candidate.unknown_critical] {
                note[s, Status.UnknownCriticalExtension];
            } elif[!candidate.trusted && !(candidate.has_basic_constraints && candidate.is_ca)] {
                note[s, Status.NotCa];
            } elif[!candidate.trusted && candidate.has_key_usage && !candidate.key_cert_sign] {
                note[s, Status.KeyUsage];
            } elif[candidate.trusted && candidate.version == 2 && candidate.has_key_usage && !candidate.key_cert_sign] {
                note[s, Status.KeyUsage];
            } elif[candidate.path_len >= 0 && ca_below > candidate.path_len] {
                note[s, Status.PathLength];
            } elif[!candidate.trusted && !valid_at[b, candidate, opts.now]] {
                note[s, Status.Expired];
            } elif[opts.purpose == Purpose.ServerAuth && !candidate.trusted && candidate.has_eku &&
                !candidate.server_auth && !candidate.any_eku] {
                note[s, Status.ExtendedKeyUsage];
            } elif[!verify_signature[b, current, candidate]] {
                note[s, Status.BadSignature];
            } else {
                set s.path[depth] = i;
                if[candidate.trusted] {
                    expr st = check_path[b, certs, count, s.path[..], depth, opts];
                    if[st == Status.Valid] { set s.best = Status.Valid; return true; };
                    note[s, st];
                } else {
                    mut next_ca_below = ca_below;
                    if[!is_self_issued[b, candidate]] { set next_ca_below += 1; };
                    if[path_step[b, certs, count, i, depth + 1, next_ca_below, opts, s]] { return true; };
                };
            };
        };
        set i += 1;
    };
    return false;
}

// Build and verify a path from certs[0] to a caller-marked trust anchor.
func verify[b: slice[u8], certs: slice[Certificate], count: i64, opts: Options] return[Status] {
    if[count < 1 || count > (certs.len as i64)] { return Status.Malformed; };
    mut nn: array[u8, 15];
    if[!now_norm[opts.now, nn[..]]] { return Status.Malformed; };
    expr leaf = certs[0];
    if[leaf.unknown_critical] { return Status.UnknownCriticalExtension; };
    if[!valid_at[b, leaf, opts.now]] { return Status.Expired; };
    if[opts.purpose == Purpose.ServerAuth] {
        if[leaf.x.ct_poison] { return Status.UnknownCriticalExtension; };
        expr ip = opts.ip as slice[u8];
        if[ip.len > 0] {
            if[!matches_ip[b, leaf, ip]] { return Status.HostnameMismatch; };
        } elif[strings::len[opts.host] > 0] {
            if[!matches_host[b, leaf, opts.host, opts.cn_fallback]] { return Status.HostnameMismatch; };
        };
        if[leaf.has_eku && !leaf.server_auth && !leaf.any_eku] { return Status.ExtendedKeyUsage; };
        if[leaf.has_key_usage && !leaf.digital_signature && !leaf.x.key_encipherment && !leaf.x.key_agreement] {
            return Status.KeyUsage;
        };
        if[(leaf.has_basic_constraints && leaf.is_ca) || (leaf.has_key_usage && leaf.key_cert_sign)] {
            return Status.KeyUsage;
        };
    };
    mut s         = Search[best = Status.UnknownIssuer];
    set s.path[0] = 0;
    if[leaf.trusted] { return Status.Valid; };
    path_step[b, certs, count, 0, 1, 0, opts, s];
    return s.best;
}

// Server-certificate validation for a DNS host with default options.
func validate_chain[
    b: slice[u8],
    certs: slice[Certificate],
    count: i64,
    hostname: str,
    now: str,
] return[bool] {
    mut opts      = options[now];
    set opts.host = hostname;
    if[strings::len[hostname] == 0] { return false; };
    return verify[b, certs, count, opts] == Status.Valid;
}

// IP-literal variant of validate_chain. The address is the raw 4-byte IPv4
// or 16-byte IPv6 value; it is matched only against an iPAddress SAN.
func validate_chain_ip[
    b: slice[u8],
    certs: slice[Certificate],
    count: i64,
    address: slice[u8],
    now: str,
] return[bool] {
    if[address.len != 4 && address.len != 16] { return false; };
    mut opts    = options[now];
    set opts.ip = address as str;
    return verify[b, certs, count, opts] == Status.Valid;
}

/*
 * The system bundle: $SSL_CERT_FILE when set (the OpenSSL/Go convention),
 * else the Linux/Debian-family path. This returns the PEM text; parse it with
 * parse_pem_bundle into caller-provided DER and Certificate arrays. Free the
 * returned own string with std::alloc::heap::free when finished.
 */
func load_system_ca_bundle[] return[own str!fs_error::IOError] {
    expr override = env::get["SSL_CERT_FILE"];
    if[override.len > 0] {
        return file::load[override];
    };
    return file::load["/etc/ssl/certs/ca-certificates.crt"];
}
