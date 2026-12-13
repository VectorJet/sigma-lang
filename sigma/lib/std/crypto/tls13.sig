/*
 * std/crypto/tls13 — the TLS 1.3 cryptographic and handshake-codec core
 * (RFC 8446). This module deliberately keeps policy and socket ownership
 * outside the record/key-schedule primitives.
 *
 * First supported profile:
 *   - TLS 1.3 only (0x0304)
 *   - TLS_AES_128_GCM_SHA256 (0x1301)
 *   - X25519 key shares
 *   - RSA-PSS, ECDSA P-256/P-384 and Ed25519 CertificateVerify schemes
 *
 * It provides HKDF-Expand-Label, the handshake/application key schedule,
 * Finished generation, TLSCiphertext AES-128-GCM protection, ClientHello and
 * ServerHello codecs, Certificate/CertificateVerify codecs, and signature
 * verification using std::crypto::x509. The TCP state machine and HTTP
 * integration are a higher layer; callers must not treat this module alone
 * as a completed TLS client.
 */

mode[functional];

use[std::crypto::error];
use[std::crypto::ct];
use[std::crypto::hash];
use[std::crypto::hkdf];
use[std::crypto::hmac];
use[std::crypto::random];
use[std::crypto::gcm];
use[std::crypto::x25519];
use[std::crypto::der];
use[std::crypto::x509];
use[std::text::idna];

const TLS13_VERSION: u16             = 0x0304;
const LEGACY_VERSION: u16            = 0x0303;
const CIPHER_AES_128_GCM_SHA256: u16 = 0x1301;
const GROUP_X25519: u16              = 0x001d;
const CONTENT_CHANGE_CIPHER_SPEC: u8 = 20;
const CONTENT_ALERT: u8              = 21;
const CONTENT_HANDSHAKE: u8          = 22;
const CONTENT_APPLICATION_DATA: u8   = 23;
const MAX_PLAINTEXT: i64             = 16384;
const MAX_CIPHERTEXT: i64            = 16640;
const TAG_LEN: i64                   = 16;

store[enum] ContentType {
    ChangeCipherSpec;
    Alert;
    Handshake;
    ApplicationData;
}

store[enum] HandshakeType {
    ClientHello;
    ServerHello;
    NewSessionTicket;
    EncryptedExtensions;
    Certificate;
    CertificateRequest;
    CertificateVerify;
    Finished;
    KeyUpdate;
}

store TrafficKey {
    mut secret:   array[u8, 32];
    mut key:      array[u8, 16];
    mut iv:       array[u8, 12];
    mut sequence: u64;

    // Build the 96-bit record nonce: static_iv XOR padded sequence_number.
    op nonce[self: TrafficKey] return[array[u8, 12]] {
        mut out = self.iv;
        over[i = 0 until 8] {
            expr shift     = ((7 - (i as i64)) * 8) as u64;
            set out[4 + i] = out[4 + i] ^^ (((self.sequence >> shift) & 255) as u8);
        };
        return out;
    }

    // Encrypt content || inner_content_type as one TLSCiphertext record.
    // out receives the five-byte outer header followed by ciphertext and tag.
    op seal[
        self: TrafficKey,
        content_type: u8,
        content: slice[u8],
        out: mut slice[u8],
    ] return[i64!error::CryptoError] {
        if[content_type < CONTENT_CHANGE_CIPHER_SPEC || content_type > CONTENT_APPLICATION_DATA ||
            content.len + 1 > (MAX_PLAINTEXT as u64) || self.sequence == 0xffffffffffffffff] {
            return Err[error::CryptoError.InvalidArgument];
        };
        expr encrypted_len = (content.len as i64) + 1 + TAG_LEN;
        expr total         = 5 + encrypted_len;
        if[(out.len as i64) < total] {
            return Err[error::CryptoError.BufferTooSmall];
        };
        set out[0] = CONTENT_APPLICATION_DATA;
        put_u16[out, 1, LEGACY_VERSION];
        put_u16[out, 3, encrypted_len as u16];
        // TLSInnerPlaintext is staged in the output and encrypted in place
        // (CTR reads each byte before overwriting it), so sealing a full
        // record needs no 16 KiB stack buffer on small task stacks.
        over[i = 0 until content.len] { set out[5 + i] = content[i]; };
        set out[5 + content.len] = content_type;
        mut header: array[u8, 5];
        over[i = 0 until 5] { set header[i] = out[i]; };
        expr nonce     = self.nonce[];
        mut a          = gcm::new[self.key[..]]?;
        expr inner_end = 5 + content.len + 1;
        match a.seal_in_place[nonce[..], header[..], out[5 until (total as u64)], (content.len + 1) as i64] {
            Ok[n] => {},
            Err[e] => {
                ct::zero[out[5 until inner_end]];
                return Err[e];
            },
        };
        set self.sequence += 1;
        return Ok[total];
    }

    // Authenticate before exposing plaintext. Zero padding is stripped and
    // the final non-zero byte is returned through `kind[0]`.
    op open[
        self: TrafficKey,
        record: slice[u8],
        out: mut slice[u8],
        kind: mut slice[u8],
    ] return[i64!error::CryptoError] {
        if[record.len < 5 || record[0] != CONTENT_APPLICATION_DATA ||
            read_u16[record, 1] != LEGACY_VERSION || self.sequence == 0xffffffffffffffff] {
            return Err[error::CryptoError.Malformed];
        };
        expr n = read_u16[record, 3] as i64;
        if[n < TAG_LEN + 1 || n > MAX_CIPHERTEXT || n + 5 != (record.len as i64)] {
            return Err[error::CryptoError.Malformed];
        };
        if[(out.len as i64) < (n - TAG_LEN) || (kind.len as i64) < 1] {
            return Err[error::CryptoError.BufferTooSmall];
        };
        expr nonce = self.nonce[];
        mut a      = gcm::new[self.key[..]]?;
        expr plain_len = a.open[
            nonce[..],
            record[0 until 5],
            record[5 until record.len],
            out[0 until ((n - TAG_LEN) as u64)],
        ]?;
        if[plain_len < 1] { return Err[error::CryptoError.Malformed]; };
        mut end = plain_len - 1;
        limit[end >= 0 && out[end] == 0][end -= 1] {};
        if[end < 0 || (out[end] < CONTENT_CHANGE_CIPHER_SPEC || out[end] > CONTENT_APPLICATION_DATA)] {
            ct::zero[out[0 until (plain_len as u64)]];
            return Err[error::CryptoError.Malformed];
        };
        set kind[0] = out[end];
        ct::zero[out[((end + 1) as u64) until (plain_len as u64)]];
        set self.sequence += 1;
        return Ok[end];
    }

    // RFC 8446 §7.2 KeyUpdate: derive a new traffic secret and reset seq=0.
    op update[self: TrafficKey] return[i64!error::CryptoError] {
        mut next: array[u8, 32];
        hkdf_expand_label[self.secret[..], "traffic upd", "" as slice[u8], next[..]]?;
        set self.secret   = next;
        set self.sequence = 0;
        derive_traffic_key[self.secret[..], self]?;
        ct::zero[next[..]];
        return Ok[32];
    }
}

func traffic_key[] return[TrafficKey] {
    mut secret: array[u8, 32];
    mut key: array[u8, 16];
    mut iv: array[u8, 12];
    return TrafficKey[secret = secret, key = key, iv = iv, sequence = 0];
}

func derive_traffic_key[secret: slice[u8], out: mut TrafficKey] return[i64!error::CryptoError] {
    hkdf_expand_label[secret, "key", "" as slice[u8], out.key[..]]?;
    hkdf_expand_label[secret, "iv", "" as slice[u8], out.iv[..]]?;
    over[i = 0 until 32] { set out.secret[i] = secret[i]; };
    set out.sequence = 0;
    return Ok[32];
}

store KeySchedule {
    mut early_secret:       array[u8, 32];
    mut handshake_secret:   array[u8, 32];
    mut master_secret:      array[u8, 32];
    mut client_handshake:   array[u8, 32];
    mut server_handshake:   array[u8, 32];
    mut client_application: array[u8, 32];
    mut server_application: array[u8, 32];
}

func key_schedule[] return[KeySchedule] {
    mut early: array[u8, 32];
    mut handshake: array[u8, 32];
    mut master: array[u8, 32];
    mut client_hs: array[u8, 32];
    mut server_hs: array[u8, 32];
    mut client_app: array[u8, 32];
    mut server_app: array[u8, 32];
    return KeySchedule[
        early_secret = early,
        handshake_secret = handshake,
        master_secret = master,
        client_handshake = client_hs,
        server_handshake = server_hs,
        client_application = client_app,
        server_application = server_app,
    ];
}

// RFC 8446 §7.1 HKDF-Expand-Label. label is the short TLS label, not the
// "tls13 " prefix. `context` is normally a transcript hash or empty.
func hkdf_expand_label[
    secret: slice[u8],
    label: str,
    context: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    expr lb = label as slice[u8];
    if[lb.len + 6 > 255 || context.len > 255 || out.len > 65535 || secret.len != 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut info: array[u8, 520];
    mut at: i64 = 0;
    put_u16[info[..], at, out.len as u16];
    set at += 2;
    set info[at] = (lb.len + 6) as u8;
    set at += 1;
    expr prefix = "tls13 " as slice[u8];
    over[i = 0 until prefix.len] { set info[(at as u64) + i] = prefix[i]; };
    set at += prefix.len as i64;
    over[i = 0 until lb.len] { set info[(at as u64) + i] = lb[i]; };
    set at += lb.len as i64;
    set info[at] = context.len as u8;
    set at += 1;
    over[i = 0 until context.len] { set info[(at as u64) + i] = context[i]; };
    set at += context.len as i64;
    return hkdf::hkdf_expand[hash::Algorithm.Sha256, secret, info[0 until (at as u64)], out];
}

// Derive-Secret(secret, label, transcript) with SHA-256.
func derive_secret[
    secret: slice[u8],
    label: str,
    transcript: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    if[out.len < 32] { return Err[error::CryptoError.BufferTooSmall]; };
    mut th: array[u8, 32];
    hash::digest[hash::Algorithm.Sha256, transcript, th[..]];
    return hkdf_expand_label[secret, label, th[..], out[0 until 32]];
}

// Initialize the no-PSK TLS 1.3 handshake schedule after ServerHello.
// transcript is ClientHello || ServerHello (both complete handshake messages).
func handshake_key_schedule[
    shared_secret: slice[u8],
    transcript: slice[u8],
    out: KeySchedule,
] return[i64!error::CryptoError] {
    if[shared_secret.len != 32] { return Err[error::CryptoError.InvalidArgument]; };
    mut zeros: array[u8, 32];
    hkdf::hkdf_extract[hash::Algorithm.Sha256, zeros[..], zeros[..], out.early_secret[..]];
    mut empty_hash: array[u8, 32];
    hash::digest[hash::Algorithm.Sha256, "" as slice[u8], empty_hash[..]];
    mut derived: array[u8, 32];
    hkdf_expand_label[out.early_secret[..], "derived", empty_hash[..], derived[..]]?;
    hkdf::hkdf_extract[hash::Algorithm.Sha256, derived[..], shared_secret, out.handshake_secret[..]];
    derive_secret[out.handshake_secret[..], "c hs traffic", transcript, out.client_handshake[..]]?;
    derive_secret[out.handshake_secret[..], "s hs traffic", transcript, out.server_handshake[..]]?;
    hkdf_expand_label[out.handshake_secret[..], "derived", empty_hash[..], derived[..]]?;
    hkdf::hkdf_extract[hash::Algorithm.Sha256, derived[..], zeros[..], out.master_secret[..]];
    ct::zero[derived[..]];
    ct::zero[empty_hash[..]];
    return Ok[32];
}

// Called after the authenticated server Finished is appended to transcript.
func application_key_schedule[
    schedule: KeySchedule,
    transcript: slice[u8],
] return[i64!error::CryptoError] {
    derive_secret[schedule.master_secret[..], "c ap traffic", transcript, schedule.client_application[..]]?;
    derive_secret[schedule.master_secret[..], "s ap traffic", transcript, schedule.server_application[..]]?;
    return Ok[32];
}

func finished_verify_data[
    traffic_secret: slice[u8],
    transcript_hash: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    if[traffic_secret.len != 32 || transcript_hash.len != 32 || out.len < 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut finished_key: array[u8, 32];
    hkdf_expand_label[traffic_secret, "finished", "" as slice[u8], finished_key[..]]?;
    hmac::hmac[hash::Algorithm.Sha256, finished_key[..], transcript_hash, out[0 until 32]];
    ct::zero[finished_key[..]];
    return Ok[32];
}

func verify_finished[
    traffic_secret: slice[u8],
    transcript_hash: slice[u8],
    verify_data: slice[u8],
] return[bool] {
    if[verify_data.len != 32] { return false; };
    mut expected: array[u8, 32];
    match finished_verify_data[traffic_secret, transcript_hash, expected[..]] {
        Ok[n] => { return ct::eq[expected[..], verify_data]; },
        Err[e] => { return false; },
    };
}

// Build KeyUpdate's replacement traffic secret. The caller re-derives key/iv
// and resets the record sequence by calling TrafficKey.update[].
func next_traffic_secret[secret: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    if[secret.len != 32 || out.len < 32] { return Err[error::CryptoError.InvalidArgument]; };
    return hkdf_expand_label[secret, "traffic upd", "" as slice[u8], out[0 until 32]];
}

// ---- handshake message framing ------------------------------------------------------------------------------------

func handshake_message[type_: u8, body: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    if[body.len > 0xffffff || out.len < body.len + 4] {
        return Err[error::CryptoError.BufferTooSmall];
    };
    set out[0] = type_;
    put_u24[out, 1, body.len as u32];
    over[i = 0 until body.len] { set out[4 + i] = body[i]; };
    return Ok[(body.len + 4) as i64];
}

private func check_handshake[msg: slice[u8], type_: u8] return[i64!error::CryptoError] {
    if[msg.len < 4 || msg[0] != type_ || read_u24[msg, 1] != (msg.len as u32) - 4] {
        return Err[error::CryptoError.Malformed];
    };
    return Ok[4];
}

private func append_u8[out: mut slice[u8], at: i64, value: u8] return[i64!error::CryptoError] {
    if[at < 0 || at >= (out.len as i64)] { return Err[error::CryptoError.BufferTooSmall]; };
    set out[at] = value;
    return Ok[at + 1];
}

private func append_u16[out: mut slice[u8], at: i64, value: u16] return[i64!error::CryptoError] {
    if[at < 0 || at + 2 > (out.len as i64)] { return Err[error::CryptoError.BufferTooSmall]; };
    put_u16[out, at, value];
    return Ok[at + 2];
}

private func append_bytes[out: mut slice[u8], at: i64, value: slice[u8]] return[i64!error::CryptoError] {
    if[at < 0 || at + (value.len as i64) > (out.len as i64)] { return Err[error::CryptoError.BufferTooSmall]; };
    over[i = 0 until value.len] { set out[(at as u64) + i] = value[i]; };
    return Ok[at + (value.len as i64)];
}

private func read_u16[b: slice[u8], at: i64] return[u16] {
    return ((b[at] as u16) << 8) | (b[at + 1] as u16);
}

private func read_u24[b: slice[u8], at: i64] return[u32] {
    return ((b[at] as u32) << 16) | ((b[at + 1] as u32) << 8) | (b[at + 2] as u32);
}

private func put_u16[b: mut slice[u8], at: i64, v: u16] {
    set b[at]     = (v >> 8) as u8;
    set b[at + 1] = (v & 255) as u8;
}

private func put_u24[b: mut slice[u8], at: i64, v: u32] {
    set b[at]     = (v >> 16) as u8;
    set b[at + 1] = ((v >> 8) & 255) as u8;
    set b[at + 2] = (v & 255) as u8;
}

store ClientHello {
    mut random:      array[u8, 32];
    mut session_id:  array[u8, 32];
    mut private_key: array[u8, 32];
    mut public_key:  array[u8, 32];
    mut message_len: i64;
}

func client_hello[] return[ClientHello] {
    mut random: array[u8, 32];
    mut session: array[u8, 32];
    mut privbuf: array[u8, 32];
    mut pubbuf: array[u8, 32];
    return ClientHello[
        random = random,
        session_id = session,
        private_key = privbuf,
        public_key = pubbuf,
        message_len = 0,
    ];
}

// Build a TLSPlaintext ClientHello record. The returned ClientHello retains
// the ephemeral X25519 key pair and compatibility session ID for ServerHello.
func build_client_hello[
    hostname: str,
    out: mut slice[u8],
] return[ClientHello!error::CryptoError] {
    if[hostname.len == 0 || hostname.len > 253 || out.len < 256] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut name: array[u8, 255];
    mut name_len: i64 = 0;
    match idna::to_ascii[hostname, name[..]] {
        Ok[n] => { set name_len = n; },
        Err[e] => { return Err[error::CryptoError.Malformed]; },
    };
    if[name_len < 1 || name_len > 253] { return Err[error::CryptoError.InvalidArgument]; };
    mut hello = client_hello[];
    random::fill[hello.random[..]]?;
    random::fill[hello.session_id[..]]?;
    random::fill[hello.private_key[..]]?;
    x25519::public_key[hello.private_key[..], hello.public_key[..]]?;

    mut at: i64        = 0;
    set at             = append_u8[out, at, CONTENT_HANDSHAKE]?;
    set at             = append_u16[out, at, 0x0301]?; // ClientHello legacy_record_version
    expr record_len_at = at;
    set at             = append_u16[out, at, 0]?;
    expr hs_start      = at;
    set at             = append_u8[out, at, 1]?;
    expr hs_len_at     = at;
    set at             = append_u8[out, at, 0]?;
    set at             = append_u8[out, at, 0]?;
    set at             = append_u8[out, at, 0]?;
    expr body_start    = at;
    set at             = append_u16[out, at, LEGACY_VERSION]?;
    set at             = append_bytes[out, at, hello.random[..]]?;
    set at             = append_u8[out, at, 32]?;
    set at             = append_bytes[out, at, hello.session_id[..]]?;
    set at             = append_u16[out, at, 2]?;
    set at             = append_u16[out, at, CIPHER_AES_128_GCM_SHA256]?;
    set at             = append_u8[out, at, 1]?;
    set at             = append_u8[out, at, 0]?;
    expr ext_len_at    = at;
    set at             = append_u16[out, at, 0]?;
    expr ext_start     = at;

    // server_name (0): one host_name entry, A-label bytes from IDNA.
    set at = append_u16[out, at, 0]?;
    set at = append_u16[out, at, (name_len + 5) as u16]?;
    set at = append_u16[out, at, (name_len + 3) as u16]?;
    set at = append_u8[out, at, 0]?;
    set at = append_u16[out, at, name_len as u16]?;
    set at = append_bytes[out, at, name[0 until (name_len as u64)]]?;

    // supported_groups: X25519, secp256r1, secp384r1.
    set at = append_u16[out, at, 10]?;
    set at = append_u16[out, at, 8]?;
    set at = append_u16[out, at, 6]?;
    set at = append_u16[out, at, GROUP_X25519]?;
    set at = append_u16[out, at, 0x0017]?;
    set at = append_u16[out, at, 0x0018]?;

    // signature_algorithms: rsa_pss_rsae_sha256/384/512, ECDSA P-256/P-384,
    // Ed25519. CertificateVerify is checked against the leaf SPKI.
    set at = append_u16[out, at, 13]?;
    set at = append_u16[out, at, 14]?;
    set at = append_u16[out, at, 12]?;
    set at = append_u16[out, at, 0x0804]?;
    set at = append_u16[out, at, 0x0805]?;
    set at = append_u16[out, at, 0x0806]?;
    set at = append_u16[out, at, 0x0403]?;
    set at = append_u16[out, at, 0x0503]?;
    set at = append_u16[out, at, 0x0807]?;

    // supported_versions: TLS 1.3 only.
    set at = append_u16[out, at, 43]?;
    set at = append_u16[out, at, 3]?;
    set at = append_u8[out, at, 2]?;
    set at = append_u16[out, at, TLS13_VERSION]?;

    // key_share: one X25519 share.
    set at = append_u16[out, at, 51]?;
    set at = append_u16[out, at, 38]?;
    set at = append_u16[out, at, 36]?;
    set at = append_u16[out, at, GROUP_X25519]?;
    set at = append_u16[out, at, 32]?;
    set at = append_bytes[out, at, hello.public_key[..]]?;

    put_u16[out, ext_len_at, (at - ext_start) as u16];
    put_u24[out, hs_len_at, (at - body_start) as u32];
    put_u16[out, record_len_at, (at - hs_start) as u16];
    set hello.message_len = at;
    return Ok[hello];
}

store ServerHello {
    mut random:         array[u8, 32];
    mut session_id:     array[u8, 32];
    mut session_id_len: i64;
    mut public_key:     array[u8, 32];
    mut cipher_suite:   u16;
}

func server_hello[] return[ServerHello] {
    mut random: array[u8, 32];
    mut session: array[u8, 32];
    mut pubbuf: array[u8, 32];
    return ServerHello[
        random = random,
        session_id = session,
        session_id_len = 0,
        public_key = pubbuf,
        cipher_suite = 0,
    ];
}

func shared_secret[
    hello: ClientHello,
    server: ServerHello,
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    return x25519::shared[hello.private_key[..], server.public_key[..], out];
}

// Parse a complete ServerHello handshake message and enforce the ClientHello
// session ID, cipher suite, selected TLS version and X25519 key share.
func parse_server_hello[
    msg: slice[u8],
    expected_session_id: slice[u8],
] return[ServerHello!error::CryptoError] {
    check_handshake[msg, 2]?;
    mut out     = server_hello[];
    mut at: i64 = 4;
    if[read_u16[msg, at] != LEGACY_VERSION] { return Err[error::CryptoError.Malformed]; };
    set at += 2;
    over[i = 0 until 32] { set out.random[i] = msg[(at as u64) + (i as u64)]; };
    set at += 32;
    expr sid_len = msg[at] as i64;
    set at += 1;
    if[sid_len > 32 || sid_len != (expected_session_id.len as i64) || at + sid_len + 5 > (msg.len as i64)] {
        return Err[error::CryptoError.Malformed];
    };
    if[!ct::eq[msg[at until (at + sid_len)], expected_session_id]] { return Err[error::CryptoError.AuthenticationFailed]; };
    over[i = 0 until (sid_len as u64)] { set out.session_id[i] = msg[(at as u64) + (i as u64)]; };
    set out.session_id_len = sid_len;
    set at += sid_len;
    set out.cipher_suite = read_u16[msg, at];
    set at += 2;
    if[out.cipher_suite != CIPHER_AES_128_GCM_SHA256 || msg[at] != 0] {
        return Err[error::CryptoError.Malformed];
    };
    set at += 1;
    if[at + 2 > (msg.len as i64)] { return Err[error::CryptoError.Malformed]; };
    expr ext_len = read_u16[msg, at] as i64;
    set at += 2;
    if[at + ext_len != (msg.len as i64)] { return Err[error::CryptoError.Malformed]; };
    mut got_version = false;
    mut got_share   = false;
    limit[at < (msg.len as i64)] {
        if[at + 4 > (msg.len as i64)] { return Err[error::CryptoError.Malformed]; };
        expr ext_type = read_u16[msg, at];
        expr len      = read_u16[msg, at + 2] as i64;
        set at += 4;
        if[at + len > (msg.len as i64)] { return Err[error::CryptoError.Malformed]; };
        if[ext_type == 43] {
            if[got_version || len != 2 || read_u16[msg, at] != TLS13_VERSION] {
                return Err[error::CryptoError.Malformed];
            };
            set got_version = true;
        } elif[ext_type == 51] {
            if[got_share || len != 36 || read_u16[msg, at] != GROUP_X25519 || read_u16[msg, at + 2] != 32] {
                return Err[error::CryptoError.Malformed];
            };
            over[i = 0 until 32] { set out.public_key[i] = msg[((at + 4) as u64) + (i as u64)]; };
            set got_share = true;
        } else {
            // This profile has no PSK, cookie or additional ServerHello extensions.
            return Err[error::CryptoError.Malformed];
        };
        set at += len;
    };
    if[!got_version || !got_share] { return Err[error::CryptoError.Malformed]; };
    return Ok[out];
}

// Parse the server's EncryptedExtensions (type 8). Extension payloads are
// opaque here; malformed or duplicate extension envelopes fail closed.
func parse_encrypted_extensions[msg: slice[u8]] return[i64!error::CryptoError] {
    check_handshake[msg, 8]?;
    if[msg.len < 6] { return Err[error::CryptoError.Malformed]; };
    expr ext_len = read_u16[msg, 4] as i64;
    if[ext_len + 6 != (msg.len as i64)] { return Err[error::CryptoError.Malformed]; };
    mut at: i64 = 6;
    mut got_sni = false;
    mut seen: array[u16, 16];
    mut seen_count: i64 = 0;
    limit[at < (msg.len as i64)] {
        if[at + 4 > (msg.len as i64) || seen_count >= 16] { return Err[error::CryptoError.Malformed]; };
        expr ext_type = read_u16[msg, at];
        expr len      = read_u16[msg, at + 2] as i64;
        over[i = 0 until (seen_count as u64)] {
            if[seen[i] == ext_type] { return Err[error::CryptoError.Malformed]; };
        };
        set seen[seen_count] = ext_type;
        set seen_count += 1;
        set at += 4;
        if[at + len > (msg.len as i64)] { return Err[error::CryptoError.Malformed]; };
        if[ext_type == 0] {
            if[got_sni || len != 0] { return Err[error::CryptoError.Malformed]; };
            set got_sni = true;
        } elif[ext_type == 10] {
            // supported_groups is permitted in EncryptedExtensions by RFC 8446.
            if[len < 4 || (read_u16[msg, at] as i64) != (len - 2) || ((len - 2) % 2) != 0] {
                return Err[error::CryptoError.Malformed];
            };
        } else {
            // This ClientHello did not offer ALPN, early data or other EE extensions.
            return Err[error::CryptoError.Malformed];
        };
        set at += len;
    };
    return Ok[ext_len + 6];
}

store CertificateList {
    mut count: i64;
    mut used:  i64;
}

// Parse a TLS 1.3 Certificate handshake message. Certificate DER blobs are
// copied into `der_buffer` at `start`; returned X.509 records refer to that
// shared buffer so callers can append root certificates before validation.
func parse_certificate_message[
    msg: slice[u8],
    der_buffer: mut slice[u8],
    start: i64,
    certs: mut slice[x509::Certificate],
] return[CertificateList!error::CryptoError] {
    check_handshake[msg, 11]?;
    if[msg.len < 8] { return Err[error::CryptoError.Malformed]; };
    mut at: i64      = 4;
    expr context_len = msg[at] as i64;
    set at += 1;
    if[context_len != 0 || at + context_len + 3 > (msg.len as i64)] {
        return Err[error::CryptoError.Malformed];
    };
    set at += context_len;
    expr list_len = read_u24[msg, at] as i64;
    set at += 3;
    if[list_len != (msg.len as i64) - at] { return Err[error::CryptoError.Malformed]; };
    mut used: i64  = start;
    mut count: i64 = 0;
    limit[at < (msg.len as i64)] {
        if[at + 3 > (msg.len as i64) || count >= (certs.len as i64)] {
            return Err[error::CryptoError.BufferTooSmall];
        };
        expr cert_len = read_u24[msg, at] as i64;
        set at += 3;
        if[cert_len < 1 || at + cert_len + 2 > (msg.len as i64) || used + cert_len > (der_buffer.len as i64)] {
            return Err[error::CryptoError.Malformed];
        };
        over[i = 0 until (cert_len as u64)] { set der_buffer[(used as u64) + i] = msg[(at as u64) + (i as u64)]; };
        mut cert    = x509::certificate[];
        expr parsed = x509::parse_at[der_buffer, used, cert]?;
        if[parsed != cert_len] { return Err[error::CryptoError.Malformed]; };
        set certs[count] = cert;
        set count += 1;
        set used += cert_len;
        set at += cert_len;
        expr entry_ext_len = read_u16[msg, at] as i64;
        set at += 2;
        if[entry_ext_len != 0] { return Err[error::CryptoError.Malformed]; };
    };
    if[count == 0] { return Err[error::CryptoError.Malformed]; };
    return Ok[CertificateList[count = count, used = used - start]];
}

// TLS 1.3 CertificateVerify signed content: 64 spaces, context string,
// zero separator and transcript hash. Output length is always 130 bytes.
func certificate_verify_input[
    transcript_hash: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    expr context = "TLS 1.3, server CertificateVerify" as slice[u8];
    expr need    = 64 + context.len + 1 + 32;
    if[transcript_hash.len != 32 || out.len < need] {
        return Err[error::CryptoError.InvalidArgument];
    };
    over[i = 0 until 64] { set out[i] = 32; };
    over[i = 0 until context.len] { set out[64 + i] = context[i]; };
    set out[64 + context.len] = 0;
    over[i = 0 until 32] { set out[(65 + context.len as i64 + i as i64) as u64] = transcript_hash[i as u64]; };
    return Ok[need as i64];
}

// Verify the peer's CertificateVerify using the leaf's parsed SPKI. The
// signature is the TLS opaque16 signature bytes; scheme is the IANA value.
func verify_certificate_verify[
    scheme: u16,
    signed_content: slice[u8],
    signature: slice[u8],
    der_buffer: slice[u8],
    leaf: x509::Certificate,
] return[bool] {
    mut params = x509::sig_params[];
    match scheme {
        0x0804 => {
            set params.alg  = x509::SignatureAlgorithm.RsaPss;
            set params.hash = hash::Algorithm.Sha256;
            set params.mgf  = hash::Algorithm.Sha256;
            set params.salt = 32;
        },
        0x0805 => {
            set params.alg  = x509::SignatureAlgorithm.RsaPss;
            set params.hash = hash::Algorithm.Sha384;
            set params.mgf  = hash::Algorithm.Sha384;
            set params.salt = 48;
        },
        0x0806 => {
            set params.alg  = x509::SignatureAlgorithm.RsaPss;
            set params.hash = hash::Algorithm.Sha512;
            set params.mgf  = hash::Algorithm.Sha512;
            set params.salt = 64;
        },
        0x0403 => {
            set params.alg  = x509::SignatureAlgorithm.EcdsaSha256;
            set params.hash = hash::Algorithm.Sha256;
        },
        0x0503 => {
            set params.alg  = x509::SignatureAlgorithm.EcdsaSha384;
            set params.hash = hash::Algorithm.Sha384;
        },
        0x0807 => { set params.alg = x509::SignatureAlgorithm.Ed25519; },
        _ => { return false; },
    };
    expr spki = der_buffer[(leaf.spki_at as u64) until ((leaf.spki_at + leaf.spki_len) as u64)];
    // TLS ECDSA scheme identifiers bind both the curve and the hash. The
    // generic X.509 verifier accepts either NIST curve, so enforce the TLS
    // scheme-to-key binding here before verifying the signature.
    if[scheme == 0x0403 || scheme == 0x0503] {
        mut public_key: array[u8, 97];
        match der::spki_decode[spki, public_key[..]] {
            Ok[k] => {
                if[scheme == 0x0403 && k != der::KeyKind.P256] { return false; };
                if[scheme == 0x0503 && k != der::KeyKind.P384] { return false; };
            },
            Err[e] => { return false; },
        };
    };
    return x509::verify_raw[params, signed_content, signature, spki];
}

// Verify a complete Finished handshake message against the pre-message
// transcript. Append the message to the transcript only after this succeeds.
func verify_finished_message[
    msg: slice[u8],
    server_traffic_secret: slice[u8],
    transcript_before: slice[u8],
] return[bool] {
    if[msg.len != 36 || msg[0] != 20 || read_u24[msg, 1] != 32] { return false; };
    mut transcript_hash: array[u8, 32];
    hash::digest[hash::Algorithm.Sha256, transcript_before, transcript_hash[..]];
    return verify_finished[server_traffic_secret, transcript_hash[..], msg[4 until 36]];
}

// ---- TLSCiphertext record helpers ---------------------------------------------------------------------------------

// The five-byte header is the AEAD associated data. TLSInnerPlaintext is
// content || content_type (no padding); TrafficKey handles nonce sequencing.
func record_seal[
    traffic: mut TrafficKey,
    content_type: u8,
    content: slice[u8],
    out: mut slice[u8],
] return[i64!error::CryptoError] {
    return traffic.seal[content_type, content, out];
}

func record_open[
    traffic: mut TrafficKey,
    record: slice[u8],
    out: mut slice[u8],
    kind: mut slice[u8],
] return[i64!error::CryptoError] {
    return traffic.open[record, out, kind];
}
