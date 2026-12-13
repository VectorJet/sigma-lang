/*
 * std/crypto/x509/signature — signature verification and issuer matching.
 */

mode[functional];

use[std::crypto::der];
use[std::crypto::rsa];
use[std::crypto::ecdsa];
use[std::crypto::p384];
use[std::crypto::ed25519];
use[std::crypto::x509];

// RSA key from an SPKI with rsaEncryption or id-RSASSA-PSS. For a PSS key
// with parameters, `pss` receives them and `has_pss` is set.
private func rsa_key_from_spki[
    spki: slice[u8],
    key: rsa::PublicKey,
    pss: SigParams,
    has_pss: mut slice[bool],
] return[bool] {
    set has_pss[0] = false;
    mut root       = der::tlv[];
    mut alg        = der::tlv[];
    mut oid        = der::tlv[];
    match der::expect[spki, 0, SEQUENCE, root] { Ok[n] => {}, Err[e] => { return false; } };
    match der::expect[spki, root.start, SEQUENCE, alg] { Ok[n] => {}, Err[e] => { return false; } };
    match der::expect[spki, alg.start, OID, oid] { Ok[n] => {}, Err[e] => { return false; } };
    mut exponent: array[i64, 1];
    if[oid_is[spki, oid, OID_RSA_ENCRYPTION[..]]] {
        match rsa::spki_public_key_decode[spki, key.modulus[..], exponent[..]] {
            Ok[n] => { set key.modulus_len = n; set key.exponent = exponent[0]; return true; },
            Err[e] => { return false; },
        };
    };
    if[!oid_is[spki, oid, OID_RSA_PSS[..]]] { return false; };
    if[oid.next != alg.next] {
        mut p = der::tlv[];
        match der::expect[spki, oid.next, SEQUENCE, p] { Ok[n] => {}, Err[e] => { return false; } };
        if[p.next != alg.next] { return false; };
        match parse_pss_params[spki, p, pss] { Ok[n] => {}, Err[e] => { return false; } };
        set has_pss[0] = true;
    };
    mut bs = der::tlv[];
    match der::expect[spki, alg.next, BIT_STRING, bs] { Ok[n] => {}, Err[e] => { return false; } };
    if[bs.next != root.next || bs.len < 2 || spki[bs.start] != 0] { return false; };
    match rsa::pkcs1_public_key_decode[
        spki[((bs.start + 1) as u64) until (bs.next as u64)],
        key.modulus[..],
        exponent[..],
    ] {
        Ok[n] => { set key.modulus_len = n; set key.exponent = exponent[0]; return true; },
        Err[e] => { return false; },
    };
}

private func spki_is_rsa_encryption[spki: slice[u8]] return[bool] {
    mut root = der::tlv[];
    mut alg  = der::tlv[];
    mut oid  = der::tlv[];
    match der::expect[spki, 0, SEQUENCE, root] { Ok[n] => {}, Err[e] => { return false; } };
    match der::expect[spki, root.start, SEQUENCE, alg] { Ok[n] => {}, Err[e] => { return false; } };
    match der::expect[spki, alg.start, OID, oid] { Ok[n] => {}, Err[e] => { return false; } };
    return oid_is[spki, oid, OID_RSA_ENCRYPTION[..]];
}

// Verify `sig` over `message` with the key in a DER SubjectPublicKeyInfo.
func verify_raw[p: SigParams, message: slice[u8], sig: slice[u8], spki: slice[u8]] return[bool] {
    if[p.alg == SignatureAlgorithm.RsaSha256 || p.alg == SignatureAlgorithm.RsaSha384 ||
        p.alg == SignatureAlgorithm.RsaSha512] {
        // PKCS #1 v1.5 signatures need an rsaEncryption key (RFC 4055 §1.2)
        if[!spki_is_rsa_encryption[spki]] { return false; };
        mut key = rsa::public_key[];
        mut kp  = sig_params[];
        mut has: array[bool, 1];
        if[!rsa_key_from_spki[spki, key, kp, has[..]]] { return false; };
        return rsa::verify_pkcs1_v15[p.hash, key, message, sig];
    };
    if[p.alg == SignatureAlgorithm.RsaPss] {
        mut key = rsa::public_key[];
        mut kp  = sig_params[];
        mut has: array[bool, 1];
        if[!rsa_key_from_spki[spki, key, kp, has[..]]] { return false; };
        // a PSS-restricted key fixes the hashes and a minimum salt length
        if[has[0] && (kp.alg != SignatureAlgorithm.RsaPss || kp.hash != p.hash ||
            kp.mgf != p.mgf || p.salt < kp.salt)] { return false; };
        return rsa::verify_pss[p.hash, p.mgf, key, message, sig, p.salt];
    };
    if[p.alg == SignatureAlgorithm.EcdsaSha256 || p.alg == SignatureAlgorithm.EcdsaSha384 ||
        p.alg == SignatureAlgorithm.EcdsaSha512] {
        mut pk: array[u8, 97];
        match der::spki_decode[spki, pk[..]] {
            Ok[k] => {
                if[k == der::KeyKind.P256] {
                    mut raw: array[u8, 64];
                    match der::ecdsa_sig_decode[sig, raw[..]] {
                        Ok[n] => { return ecdsa::verify[p.hash, pk[0 until 65], message, raw[..]]; },
                        Err[e] => { return false; },
                    };
                };
                if[k == der::KeyKind.P384] {
                    mut raw: array[u8, 96];
                    match der::ecdsa_p384_sig_decode[sig, raw[..]] {
                        Ok[n] => { return p384::verify[p.hash, pk[..], message, raw[..]]; },
                        Err[e] => { return false; },
                    };
                };
                return false;
            },
            Err[e] => { return false; },
        };
    };
    if[p.alg == SignatureAlgorithm.Ed25519] {
        mut pk: array[u8, 32];
        match der::spki_decode[spki, pk[..]] {
            Ok[k] => { return k == der::KeyKind.Ed25519 && ed25519::verify[pk[..], message, sig]; },
            Err[e] => { return false; },
        };
    };
    return false;
}

// child (in cb) signed by the key of issuer (in ib)
internal func verify_cross[cb: slice[u8], child: Certificate, ib: slice[u8], issuer: Certificate] return[bool] {
    return verify_raw[
        child.sig,
        span[cb, child.tbs_at, child.tbs_len],
        span[cb, child.signature_at, child.signature_len],
        span[ib, issuer.spki_at, issuer.spki_len],
    ];
}

// Verify child.signatureValue over its exact DER tbsCertificate TLV using
// the public key in issuer.subjectPublicKeyInfo.
func verify_signature[b: slice[u8], child: Certificate, issuer: Certificate] return[bool] {
    return verify_cross[b, child, b, issuer];
}

internal func name_matches_issuer[b: slice[u8], child: Certificate, issuer: Certificate] return[bool] {
    return child.issuer_len > 0 && names_equal[issuer_of[b, child], subject_of[b, issuer]];
}

// key identifiers, when both are present, must agree (a cheap pre-filter)
internal func key_ids_compatible[b: slice[u8], child: Certificate, issuer: Certificate] return[bool] {
    if[child.x.akid_len == 0 || issuer.x.skid_len == 0] { return true; };
    return bytes_eq[span[b, child.x.akid_at, child.x.akid_len], span[b, issuer.x.skid_at, issuer.x.skid_len]];
}

private func can_sign_certs[c: Certificate] return[bool] {
    return c.has_basic_constraints && c.is_ca && (!c.has_key_usage || c.key_cert_sign);
}

func verify_issued_by[b: slice[u8], child: Certificate, issuer: Certificate] return[bool] {
    if[!name_matches_issuer[b, child, issuer] || issuer.unknown_critical] { return false; };
    if[!issuer.trusted && !can_sign_certs[issuer]] { return false; };
    return verify_signature[b, child, issuer];
}
