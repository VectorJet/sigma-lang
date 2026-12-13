# std::crypto

Hashes, MACs, ciphers, AEADs, KDFs, password hashing and public-key
algorithms, written in Sigma with no foreign code. Every module takes and
fills caller-owned `slice[u8]` buffers. Only `scrypt` and `argon2` allocate,
using the allocator you pass them. Failures come back as
`error::CryptoError`.

## Modules

| Group | Module | What it gives you |
|---|---|---|
| support | `bits` | big- and little-endian word loads and stores, rotations |
| | `ct` | constant-time `eq`, masks, `zero` (a fenced wipe) |
| | `error` | `CryptoError` and `describe` |
| | `random` | the kernel CSPRNG (`getrandom`): `fill`, `next_u64`, unbiased `below` |
| | `secure` | `wipe`, constant-time `equal` / `compare`, `lock` / `unlock` (mlock) |
| encoding | `hex`, `base64` | lowercase hex; base64 standard, standard without padding, URL-safe without padding |
| | `encoding` | one import for hex and base64 |
| | `pem`, `der` | PEM armour; DER TLV reader, P-256/P-384 ECDSA signatures, SPKI and PKCS #8 for Ed25519, X25519, P-256 and P-384 |
| | `x509` | X.509 v3 parsing, PEM bundles and RFC 5280 path validation to explicit trust anchors: RSA (PKCS #1 v1.5 SHA-256/384/512, PSS), ECDSA and Ed25519 signatures, RFC 4518 name matching, name constraints, certificate policies, CRLs (delta, indirect, distribution points), OCSP, Certificate Transparency, IDNA host names, opt-in CN fallback |
| hashes | `md5`, `sha1` | for compatibility only (both are broken for collisions) |
| | `sha2` | SHA-224, SHA-256, SHA-384, SHA-512, SHA-512/256 |
| | `sha3`, `shake` | SHA3-224/256/384/512 and the Keccak sponge; SHAKE128/256 XOFs |
| | `blake2` | BLAKE2b (1–64-byte digests), BLAKE2s (1–32), both with optional keys |
| | `blake3` | hash, keyed hash, derive_key, any output length |
| | `hash` | `Hasher` over any `Algorithm`, chosen at run time: digest/block length, names |
| MACs | `hmac` | HMAC over any `hash::Algorithm`; `verify` checks tags in constant time |
| | `kmac` | KMAC128 / KMAC256 (SP 800-185) |
| | `poly1305` | one-time authenticator |
| ciphers | `aes` | AES-128/192/256 block cipher, CTR (inc32) |
| | `chacha20` | ChaCha20 (RFC 8439), HChaCha20, XChaCha20 |
| | `gcm` | AES-GCM with nonces of any length |
| | `aead` | ChaCha20-Poly1305, XChaCha20-Poly1305, plus `seal_with` / `open_with` for any `aead::Algorithm` (including AES-128/256-GCM) |
| KDFs | `hkdf` | HKDF extract and expand over any hash |
| | `pbkdf2` | PBKDF2-HMAC over any hash |
| | `scrypt` | RFC 7914 |
| | `argon2` | Argon2d, Argon2i, Argon2id (RFC 9106, version 0x13), with secret and associated data |
| secrets | `password` | PHC strings: `hash`, `verify`, `needs_rehash`; Argon2id by default, also Argon2i/d, scrypt, PBKDF2-SHA256/512 |
| | `salt` | random salts, 16 bytes by default (8–64 allowed) |
| | `nonce` | random nonces, a counter sequence that never repeats, TLS 1.3 `xor_seq` |
| | `key` | `Key`: generate, `from_bytes`, `from_password` (Argon2id), `derive` (HKDF), `equals`, `wipe` |
| public key | `x25519` | X25519 (RFC 7748), plus the GF(2^255 − 19) arithmetic `fe_*` |
| | `ed25519` | Ed25519 sign/verify (RFC 8032); verification is cofactorless and rejects non-canonical S |
| | `ecdsa` | P-256 ECDSA with RFC 6979 deterministic nonces, SEC1 points (compressed or uncompressed) |
| | `p384` | P-384 ECDSA with RFC 6979 deterministic nonces, SEC1 points (compressed or uncompressed) |
| | `rsa` | RSA public-key import (PKCS #1 / SPKI DER and PEM); SHA-256/384/512 PKCS#1 v1.5 and PSS (any SHA-2 MGF1) verification (2048–4096 bit keys) |
| | `ecdh` | key agreement over X25519, P-256 or P-384 |

## X.509 certificate validation

`x509::parse_pem_bundle` decodes a PEM bundle into caller-owned DER storage
and certificate records. Each record is an offset-based view into that DER
buffer, so keep the buffer alive. Choose trust anchors explicitly by setting
`Certificate.trusted`; bundle order is not treated as trust.

```sigma
mut der_bytes: array[u8, 262144];
mut certs: array[x509::Certificate, 512];
expr count = x509::parse_pem_bundle[ca_bundle, der_bytes[..], certs[..]]?;
set certs[root_index].trusted = true; // choose the anchor, do not assume order
if[x509::validate_chain[der_bytes[..], certs[..], count, "example.com", now]] {
    // the leaf at certs[0] chains to the chosen trust anchor
};
```

`validate_chain` / `validate_chain_ip` are the defaults for a TLS server
certificate. `x509::verify` takes an `Options` record and returns a `Status`
saying why a chain failed:

```sigma
mut opts = x509::options["20261125120000Z"];
set opts.host        = "bücher.example";       // UTS #46 → xn--bcher-kva.example
set opts.revocation  = x509::RevocationMode.HardFail;
set opts.crls        = crl_blob as str;        // concatenated DER CRLs
set opts.ocsp        = ocsp_blob as str;       // concatenated DER OCSPResponses
set opts.ct_logs     = log_spki_blob as str;   // concatenated log SPKIs
set opts.ct_min_scts = 2;                      // embedded and/or opts.tls_scts
expr st = x509::verify[der_bytes[..], certs[..], count, opts];
```

What `verify` checks, along every candidate path (it backtracks over
alternative issuers):

- signatures: RSA PKCS #1 v1.5 with SHA-256/384/512, RSA-PSS (RFC 4055
  parameters, PSS-restricted keys honoured), ECDSA P-256/P-384 with
  SHA-256/384/512, Ed25519;
- validity, BasicConstraints, KeyUsage, pathLenConstraint (self-issued
  certificates excluded), unknown critical extensions, serverAuth EKU;
- name chaining by RFC 5280 §7.1: RDN sets compared order-independently,
  string values prepared per RFC 4518 (UTS #46 case mapping, NFC,
  insignificant spaces) across PrintableString/UTF8String/BMPString/…;
- name constraints (RFC 5280 §4.2.1.10) on DNS, rfc822 (SANs and subject
  emailAddress), URI hosts, IP ranges and directory names, permitted and
  excluded; other name types fail closed when constrained;
- the §6.1 certificate policy tree with policy mappings,
  requireExplicitPolicy, inhibitPolicyMapping, inhibitAnyPolicy and the
  caller's initial policy set and flags;
- revocation (`RevocationMode.SoftFail` / `HardFail`): caller-supplied CRLs
  (scope by issuer and distribution point, onlyContains*/onlySomeReasons,
  indirect CRLs with certificateIssuer, delta CRLs, separate CRL-signing
  keys whose own status is checked) and OCSP responses signed by the issuer
  or a delegated id-kp-OCSPSigning responder;
- Certificate Transparency: embedded SCTs over the reconstructed
  precertificate TBS and TLS-delivered SCTs, counted per distinct trusted
  log (ECDSA P-256 or RSA log keys), timestamps not in the future;
- host names: U-labels and A-labels via `std::text::idna` (UTS #46
  non-transitional with CheckBidi/CheckJoiners/STD3/VerifyDnsLength),
  RFC 6125 left-most-label wildcards; `Options.cn_fallback` enables the
  legacy subject-CN match only for leaves without DNS/IP SANs (and then
  applies DNS name constraints to the CN).

Conformance: `tools/tasks/x509.sigs` runs NIST PKITS (246 of 249 vectors;
the three DSA vectors are skipped because DSA is not implemented) and the
Unicode 16.0 `IdnaTestV2.txt` suite (6389/6389). Fetch the data with
`tools/x509/fetch-refs.sigs`. Nothing is fetched at validation time:
CRLs, OCSP responses and CT log lists are inputs.

`load_system_ca_bundle` reads the Debian-family bundle at
`/etc/ssl/certs/ca-certificates.crt`; parsing and trust-anchor selection remain
caller-controlled.

## Wide integers

The field and scalar arithmetic uses Sigma's arbitrary-width integers
instead of hand-written limb code:

- **Poly1305**: the accumulator is a `u[264]`. Reduction modulo
  2^130 − 5 folds the bits above bit 130 back in as `5 * hi` and finishes
  with a masked subtraction.
- **X25519 and Ed25519**: field elements are `u[256]`, products are
  `u[512]`, and reduction runs in `u[320]`. Reduction folds by `19 * hi`
  (computed with shifts and adds) and finishes with a masked subtraction.
  Ed25519 scalars use `u[512] % L`.
- **P-256**: values are `u[256]`, products are `u[512]`, and every
  reduction is a `%`.
- **P-384**: values are `u[384]`, products are `u[768]`, and every
  reduction is a `%`.
- **GHASH** multiplies in a `u128`, using a shift-and-mask loop with no
  branches.

## Verification

Every algorithm was checked against its standard's vectors: FIPS 180-4 and
202, RFC 1321, 2104/4231, 5869, 6070, 7539/8439, 7693, 7748, 7914, 8032,
9106, 6979 A.2.5, the NIST GCM test cases (including a 60-byte IV), the
XChaCha20 draft, BLAKE3's official vectors, and SP 800-185.

Differential runs compared the output with other implementations:

- **Python** `hashlib`, `blake3` and `pycryptodome`, over 16 message
  lengths per hash, every HMAC/HKDF/PBKDF2 × algorithm pair, and BLAKE3
  inputs up to 31 KiB.
- **OpenSSL 3.5**: AES in all three key sizes, Argon2id, Ed25519 and P-256
  interop. P-384 SHA-384 signatures also verify against OpenSSL-generated
  keys. Each side verified the other's signatures, PKCS #8/SPKI PEM files
  parsed correctly, and the re-encoded PEM was byte-identical.

The vectors that stay in the repo are in `tests/integration/libsig-unit/`
(the `crypto_*_test.sig` files). They run on arm64, amd64 and rv64.

## Limits and open work

- **Timing.** `ct`, Poly1305, GHASH, the X25519 ladder and the Ed25519 and
  P-256 scalar multiplications avoid secret-dependent branches and memory
  indices at the Sigma level. Whether the wide-integer runtime keeps them
  constant-time has not been audited. Several things are not hardened
  against a local timing attacker:
  - AES S-box lookups are table reads.
  - The `%` on `u[512]` / `u[768]` (Ed25519, P-256 and P-384 arithmetic)
    is a division whose time can depend on the values.
  - ECDSA signing.
- **Speed.** Everything is portable code. On aarch64, X25519 takes about
  1.5 ms per scalar multiplication, an Ed25519 sign-and-verify about 10 ms,
  and scrypt with N = 16384, r = 8 about 0.7 s. Since 2026-11-25 sigil
  emits wide-integer add, sub, the bit operations, compares, casts, shifts
  by a constant and small multiplies as unrolled limb code, and a checked
  multiply skips limbs it knows to be zero.
- **SIMD.** ChaCha20 `apply` computes four blocks at a time on
  `simd[u32, 4]` lanes (NEON / SSE2) and XORs 16 bytes at a time: about
  40 MB/s, 2.2× the one-block path. BLAKE2b/2s compress on row vectors
  (`simd[u64, 4]` / `simd[u32, 4]`, diagonals by `shuffle`), about 1.2×,
  held back by the scalar per-round message gather. Salsa20/8 (scrypt)
  was tried on diagonal vectors and was 30% slower (its row round needs
  six lane rotations per double round), so it stays scalar.
- **Remaining levers:**
  - a 5×51-bit limb field for 25519;
  - Montgomery reduction instead of `%` for P-256 / P-384;
  - AES-NI / ARMv8-CE for AES and GHASH.
- **X.509 limits.** DSA and SHA-1 certificate signatures are not
  verified (they fail closed). Policy qualifiers are not interpreted. The
  policy tree, paths (16 certificates) and per-value name preparation are
  bounded and fail closed when exceeded. RFC 4518 preparation uses the
  UTS #46 per-code-point mapping plus NFC, which matches NFKC case folding
  for practical names but is not a full RFC 4518 implementation (no
  prohibited-character or bidi checks on directory strings).
- **Not here yet:** RSA signing/private-key operations and TLS. These are the
  next layer for an HTTPS client.
