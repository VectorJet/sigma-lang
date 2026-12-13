/*
 * std/crypto/x509 — X.509 v3 certificates and RFC 5280 certification path
 * validation. All certificate, CRL and OCSP bytes and every parsed record
 * are caller-owned; records are offset views into the caller's buffers.
 *
 *   mut certs: array[x509::Certificate, 8];
 *   mut der: array[u8, 32768];
 *   expr count = x509::parse_pem_bundle[pem_bundle, der[..], certs[..]]?;
 *   set certs[root_index].trusted = true; // select by identity, not position
 *   if[x509::validate_chain[der[..], certs[..], count, "example.com", "20261125120000Z"]] { ... }
 *
 *   // the full validator: policies, revocation, CT and a status reason
 *   mut opts = x509::options["20261125120000Z"];
 *   set opts.host       = "bücher.example";      // U-labels go through IDNA
 *   set opts.revocation = x509::RevocationMode.HardFail;
 *   set opts.crls       = crl_der_blob as str;   // concatenated DER CRLs
 *   set opts.ocsp       = ocsp_der_blob as str;  // concatenated DER OCSPResponses
 *   set opts.ct_logs    = log_spki_blob as str;  // concatenated log SPKIs
 *   set opts.ct_min_scts = 2;
 *   expr st = x509::verify[der[..], certs[..], count, opts];  // Status.Valid?
 *
 * `verify` treats certs[0] as the target certificate and builds paths
 * through the other records (backtracking over alternatives) up to one the
 * caller marked trusted. Along each candidate path it checks signatures
 * (RSA PKCS #1 v1.5 SHA-256/384/512, RSA-PSS, ECDSA P-256/P-384, Ed25519),
 * validity, BasicConstraints, KeyUsage, pathLenConstraint, critical
 * extensions, name chaining with RFC 5280 §7.1 / RFC 4518 matching, name
 * constraints (DNS, e-mail, URI, IP, directory names), the RFC 5280 §6.1
 * certificate policy tree (mappings, requireExplicitPolicy,
 * inhibitPolicyMapping, inhibitAnyPolicy), revocation from caller-supplied
 * CRLs (with delta CRLs, indirect CRLs and distribution-point scoping) and
 * OCSP responses (issuer or delegated responder), and Certificate
 * Transparency SCTs (embedded, or delivered over TLS) against caller-chosen
 * logs. Host names are converted with UTS #46 / IDNA2008 (std::text::idna)
 * and matched against dNSName SANs; the legacy subject-CN fallback is
 * available behind Options.cn_fallback (off by default, as in browsers).
 *
 * Nothing here fetches: CRLs, OCSP responses and CT log keys are inputs.
 *
 * x509 is a directory package: each file is one stage (types, asn1, parse,
 * time, names, signature, constraints, policy, crl, ocsp, ct, path) and the
 * files share one namespace; helpers used across files are `internal`.
 */

mode[functional];

use[std::crypto::hash];

const SEQUENCE: u8     = 0x30;
const SET: u8          = 0x31;
const INTEGER: u8      = 0x02;
const BIT_STRING: u8   = 0x03;
const OCTET_STRING: u8 = 0x04;
const NULL_TAG: u8     = 0x05;
const OID: u8          = 0x06;
const ENUMERATED: u8   = 0x0a;
const BOOLEAN: u8      = 0x01;
const GENERALIZED: u8  = 0x18;

// path, policy-tree and per-path bounds; exceeding one fails closed
const MAX_DEPTH: i64    = 16;
const MAX_NODES: i64    = 96;
const MAX_EXPECTED: i64 = 8;
const MAX_OID: i64      = 32;
const MAX_STRING: i64   = 256;

expr OID_RSA_ENCRYPTION: array[u8, 9]     = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01];
expr OID_RSA_SHA256: array[u8, 9]         = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0b];
expr OID_RSA_SHA384: array[u8, 9]         = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0c];
expr OID_RSA_SHA512: array[u8, 9]         = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0d];
expr OID_RSA_PSS: array[u8, 9]            = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x0a];
expr OID_MGF1: array[u8, 9]               = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x08];
expr OID_SHA1: array[u8, 5]               = [0x2b, 0x0e, 0x03, 0x02, 0x1a];
expr OID_SHA256: array[u8, 9]             = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01];
expr OID_SHA384: array[u8, 9]             = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x02];
expr OID_SHA512: array[u8, 9]             = [0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x03];
expr OID_ECDSA_SHA256: array[u8, 8]       = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x02];
expr OID_ECDSA_SHA384: array[u8, 8]       = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x03];
expr OID_ECDSA_SHA512: array[u8, 8]       = [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x04, 0x03, 0x04];
expr OID_ED25519: array[u8, 3]            = [0x2b, 0x65, 0x70];
expr OID_SUBJECT_KEY_ID: array[u8, 3]     = [0x55, 0x1d, 0x0e];
expr OID_KEY_USAGE: array[u8, 3]          = [0x55, 0x1d, 0x0f];
expr OID_SUBJECT_ALT_NAME: array[u8, 3]   = [0x55, 0x1d, 0x11];
expr OID_ISSUER_ALT_NAME: array[u8, 3]    = [0x55, 0x1d, 0x12];
expr OID_BASIC_CONSTRAINTS: array[u8, 3]  = [0x55, 0x1d, 0x13];
expr OID_CRL_NUMBER: array[u8, 3]         = [0x55, 0x1d, 0x14];
expr OID_REASON_CODE: array[u8, 3]        = [0x55, 0x1d, 0x15];
expr OID_INVALIDITY_DATE: array[u8, 3]    = [0x55, 0x1d, 0x18];
expr OID_DELTA_CRL: array[u8, 3]          = [0x55, 0x1d, 0x1b];
expr OID_ISSUING_DP: array[u8, 3]         = [0x55, 0x1d, 0x1c];
expr OID_CERT_ISSUER: array[u8, 3]        = [0x55, 0x1d, 0x1d];
expr OID_NAME_CONSTRAINTS: array[u8, 3]   = [0x55, 0x1d, 0x1e];
expr OID_CRL_DP: array[u8, 3]             = [0x55, 0x1d, 0x1f];
expr OID_CERT_POLICIES: array[u8, 3]      = [0x55, 0x1d, 0x20];
expr OID_POLICY_MAPPINGS: array[u8, 3]    = [0x55, 0x1d, 0x21];
expr OID_AUTHORITY_KEY_ID: array[u8, 3]   = [0x55, 0x1d, 0x23];
expr OID_POLICY_CONSTRAINTS: array[u8, 3] = [0x55, 0x1d, 0x24];
expr OID_EXTENDED_KEY_USAGE: array[u8, 3] = [0x55, 0x1d, 0x25];
expr OID_FRESHEST_CRL: array[u8, 3]       = [0x55, 0x1d, 0x2e];
expr OID_INHIBIT_ANY: array[u8, 3]        = [0x55, 0x1d, 0x36];
expr OID_ANY_POLICY: array[u8, 4]         = [0x55, 0x1d, 0x20, 0x00];
expr OID_ANY_EKU: array[u8, 4]            = [0x55, 0x1d, 0x25, 0x00];
expr OID_SERVER_AUTH: array[u8, 8]        = [0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x01];
expr OID_OCSP_SIGNING: array[u8, 8]       = [0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x03, 0x09];
expr OID_AIA: array[u8, 8]                = [0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x01, 0x01];
expr OID_SIA: array[u8, 8]                = [0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x01, 0x0b];
expr OID_OCSP_BASIC: array[u8, 9]         = [0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x30, 0x01, 0x01];
expr OID_OCSP_NONCE: array[u8, 9]         = [0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x30, 0x01, 0x02];
expr OID_OCSP_NOCHECK: array[u8, 9]       = [0x2b, 0x06, 0x01, 0x05, 0x05, 0x07, 0x30, 0x01, 0x05];
expr OID_SCT_LIST: array[u8, 10]          = [0x2b, 0x06, 0x01, 0x04, 0x01, 0xd6, 0x79, 0x02, 0x04, 0x02];
expr OID_CT_POISON: array[u8, 10]         = [0x2b, 0x06, 0x01, 0x04, 0x01, 0xd6, 0x79, 0x02, 0x04, 0x03];
expr OID_COMMON_NAME: array[u8, 3]        = [0x55, 0x04, 0x03];
expr OID_EMAIL_ADDRESS: array[u8, 9]      = [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x09, 0x01];

store[enum] SignatureAlgorithm {
    Unsupported;
    RsaSha256;
    EcdsaSha256;
    EcdsaSha384;
    Ed25519;
    RsaSha384;
    RsaSha512;
    RsaPss;
    EcdsaSha512;
}

// a parsed AlgorithmIdentifier; hash/mgf/salt describe RSA-PSS parameters
store SigParams {
    mut alg:  SignatureAlgorithm;
    mut hash: hash::Algorithm;
    mut mgf:  hash::Algorithm;
    mut salt: i64;
}

func sig_params[] return[SigParams] {
    return SigParams[
        alg = SignatureAlgorithm.Unsupported,
        hash = hash::Algorithm.Sha256,
        mgf = hash::Algorithm.Sha256,
        salt = 0,
    ];
}

// why verify[] rejected the target; Valid when some path passed every check
store[enum] Status {
    Valid;
    Malformed;
    Expired;
    HostnameMismatch;
    UnknownIssuer;
    BadSignature;
    NotCa;
    PathLength;
    KeyUsage;
    ExtendedKeyUsage;
    UnknownCriticalExtension;
    NameConstraints;
    Policy;
    Revoked;
    RevocationUnknown;
    CertificateTransparency;
    PathTooLong;
}

func status_name[s: Status] return[str] {
    return match s {
        Valid => "valid",
        Malformed => "malformed",
        Expired => "expired or not yet valid",
        HostnameMismatch => "host name mismatch",
        UnknownIssuer => "no path to a trust anchor",
        BadSignature => "bad signature",
        NotCa => "issuer is not a CA",
        PathLength => "pathLenConstraint exceeded",
        KeyUsage => "key usage",
        ExtendedKeyUsage => "extended key usage",
        UnknownCriticalExtension => "unknown critical extension",
        NameConstraints => "name constraints",
        Policy => "certificate policy",
        Revoked => "revoked",
        RevocationUnknown => "revocation status unknown",
        CertificateTransparency => "certificate transparency",
        PathTooLong => "path too long",
    };
}

store[enum] Purpose {
    ServerAuth; // TLS server: leaf name, EKU and KeyUsage checks
    Any;        // RFC 5280 path validation only (no end-entity usage checks)
}

store[enum] RevocationMode {
    None;     // no revocation checking
    SoftFail; // a proven revocation fails; missing status is accepted
    HardFail; // every certificate below the anchor needs a good status
}

store Options {
    mut now:                    str;  // UTC instant, YYYYMMDDHHMMSSZ
    mut purpose:                Purpose;
    mut host:                   str;  // DNS name (A- or U-labels); "" skips the name check
    mut ip:                     str;  // raw 4- or 16-byte address instead of host
    mut cn_fallback:            bool; // legacy: match subject CN when the leaf has no DNS/IP SAN
    mut initial_policies:       str;  // concatenated DER OIDs; "" means {anyPolicy}
    mut explicit_policy:        bool; // initial-explicit-policy
    mut policy_mapping_inhibit: bool; // initial-policy-mapping-inhibit
    mut any_policy_inhibit:     bool; // initial-any-policy-inhibit
    mut revocation:             RevocationMode;
    mut crls:                   str;  // concatenated DER CertificateLists
    mut use_deltas:             bool; // apply delta CRLs found in crls
    mut ocsp:                   str;  // concatenated DER OCSPResponses
    mut ct_logs:                str;  // concatenated DER SubjectPublicKeyInfo, one per log
    mut ct_min_scts:            i64;  // valid SCTs from distinct logs the leaf needs; 0 skips CT
    mut tls_scts:               str;  // SignedCertificateTimestampList from the TLS extension
}

func options[now: str] return[Options] {
    return Options[
        now = now,
        purpose = Purpose.ServerAuth,
        host = "",
        ip = "",
        cn_fallback = false,
        initial_policies = "",
        explicit_policy = false,
        policy_mapping_inhibit = false,
        any_policy_inhibit = false,
        revocation = RevocationMode.None,
        crls = "",
        use_deltas = true,
        ocsp = "",
        ct_logs = "",
        ct_min_scts = 0,
        tls_scts = "",
    ];
}

store CertExt {
    mut serial_at:        i64; // INTEGER content
    mut serial_len:       i64;
    mut key_at:           i64; // subjectPublicKey BIT STRING bytes after the unused-bits octet
    mut key_len:          i64;
    mut key_encipherment: bool;
    mut key_agreement:    bool;
    mut crl_sign:         bool;
    mut ocsp_signing:     bool;
    mut skid_at:          i64; // keyIdentifier content, len 0 when absent
    mut skid_len:         i64;
    mut akid_at:          i64;
    mut akid_len:         i64;
    mut nc_at:            i64; // NameConstraints TLV, len 0 when absent
    mut nc_len:           i64;
    mut has_policies:     bool;
    mut cp_at:            i64; // certificatePolicies TLV
    mut cp_len:           i64;
    mut pm_at:            i64; // policyMappings TLV, len 0 when absent
    mut pm_len:           i64;
    mut require_explicit: i64; // -1 when absent
    mut inhibit_mapping:  i64;
    mut inhibit_any:      i64;
    mut crldp_at:         i64; // CRLDistributionPoints TLV, len 0 when absent
    mut crldp_len:        i64;
    mut freshest_at:      i64; // FreshestCRL TLV, len 0 when absent
    mut freshest_len:     i64;
    mut ext_at:           i64; // the [3] wrapper, len 0 when absent
    mut ext_len:          i64;
    mut sct_ext_at:       i64; // the whole SCT-list Extension TLV
    mut sct_ext_len:      i64;
    mut sct_at:           i64; // the TLS-encoded SignedCertificateTimestampList
    mut sct_len:          i64;
    mut ct_poison:        bool;
    mut ocsp_nocheck:     bool;
}

store Certificate {
    mut der_at:                i64;
    mut der_len:               i64;
    mut version:               i64;
    mut tbs_at:                i64;
    mut tbs_len:               i64;
    mut issuer_at:             i64; // Name TLV
    mut issuer_len:            i64;
    mut subject_at:            i64; // Name TLV
    mut subject_len:           i64;
    mut spki_at:               i64; // SubjectPublicKeyInfo TLV
    mut spki_len:              i64;
    mut not_before_at:         i64;
    mut not_before_len:        i64;
    mut not_after_at:          i64;
    mut not_after_len:         i64;
    mut signature_at:          i64;
    mut signature_len:         i64;
    mut signature_algorithm:   SignatureAlgorithm;
    mut sig:                   SigParams;
    mut has_basic_constraints: bool;
    mut is_ca:                 bool;
    mut path_len:              i64;
    mut has_key_usage:         bool;
    mut key_cert_sign:         bool;
    mut digital_signature:     bool;
    mut has_san:               bool;
    mut san_at:                i64; // GeneralNames TLV
    mut san_len:               i64;
    mut has_eku:               bool;
    mut server_auth:           bool;
    mut any_eku:               bool;
    mut unknown_critical:      bool;
    mut trusted:               bool;
    mut x:                     CertExt; // extension details
}

func cert_ext[] return[CertExt] {
    return CertExt[
        serial_at = 0,
        serial_len = 0,
        key_at = 0,
        key_len = 0,
        key_encipherment = false,
        key_agreement = false,
        crl_sign = false,
        ocsp_signing = false,
        skid_at = 0,
        skid_len = 0,
        akid_at = 0,
        akid_len = 0,
        nc_at = 0,
        nc_len = 0,
        has_policies = false,
        cp_at = 0,
        cp_len = 0,
        pm_at = 0,
        pm_len = 0,
        require_explicit = 0 - 1,
        inhibit_mapping = 0 - 1,
        inhibit_any = 0 - 1,
        crldp_at = 0,
        crldp_len = 0,
        freshest_at = 0,
        freshest_len = 0,
        ext_at = 0,
        ext_len = 0,
        sct_ext_at = 0,
        sct_ext_len = 0,
        sct_at = 0,
        sct_len = 0,
        ct_poison = false,
        ocsp_nocheck = false,
    ];
}

func certificate[] return[Certificate] {
    return Certificate[
        der_at = 0,
        der_len = 0,
        version = 0,
        tbs_at = 0,
        tbs_len = 0,
        issuer_at = 0,
        issuer_len = 0,
        subject_at = 0,
        subject_len = 0,
        spki_at = 0,
        spki_len = 0,
        not_before_at = 0,
        not_before_len = 0,
        not_after_at = 0,
        not_after_len = 0,
        signature_at = 0,
        signature_len = 0,
        signature_algorithm = SignatureAlgorithm.Unsupported,
        sig = sig_params[],
        has_basic_constraints = false,
        is_ca = false,
        path_len = 0 - 1,
        has_key_usage = false,
        key_cert_sign = false,
        digital_signature = false,
        has_san = false,
        san_at = 0,
        san_len = 0,
        has_eku = false,
        server_auth = false,
        any_eku = false,
        unknown_critical = false,
        x = cert_ext[],
    ];
}
