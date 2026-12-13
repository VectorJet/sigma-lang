/*
 * std/crypto/nonce — nonces for the AEADs: random ones, a counter sequence
 * that can never repeat, and the TLS 1.3 per-record construction.
 *
 *   mut n: array[u8, 24];
 *   nonce::fill_random[n[..]]?;             // fine for 24-byte (XChaCha) nonces
 *
 *   mut seq = nonce::counter_new[prefix4]?; // 4 fixed bytes + 64-bit counter
 *   seq.next[n12[..]]?;                     // fails once the counter wraps
 *
 *   nonce::xor_seq[iv12, record_no, n12[..]];   // RFC 8446 5.3
 *
 * Random 12-byte nonces are safe for about 2^32 messages per key; past
 * that use a counter or the 24-byte XChaCha20-Poly1305.
 */

mode[functional];

use[std::crypto::random];
use[std::crypto::bits];
use[std::crypto::error];

func fill_random[n: mut slice[u8]] return[i64!error::CryptoError] {
    return random::fill[n];
}

store Counter {
    mut prefix: array[u8, 4];
    mut ctr:    u64;
    mut done:   bool;

    // the next 12-byte nonce: prefix || big-endian counter
    op next[self: Counter, out: mut slice[u8]] return[i64!error::CryptoError] {
        if[self.done || out.len < 12] {
            return Err[error::CryptoError.InvalidArgument];
        };
        over[i = 0 until 4] {
            set out[i] = self.prefix[i];
        };
        bits::put_be64[out, 4, self.ctr];
        set self.ctr = self.ctr +% 1;
        if[self.ctr == 0] {
            set self.done = true;
        };
        return Ok[12];
    }
}

func counter_new[prefix: slice[u8]] return[Counter!error::CryptoError] {
    if[prefix.len != 4] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut c = Counter[ctr = 0, done = false];
    over[i = 0 until 4] {
        set c.prefix[i] = prefix[i];
    };
    return Ok[c];
}

// a counter with a random prefix (one per key and sender)
func counter_random[] return[Counter!error::CryptoError] {
    mut c = Counter[ctr = 0, done = false];
    random::fill[c.prefix[..]]?;
    return Ok[c];
}

// out = iv xor (seq as a big-endian number right-aligned to iv.len)
func xor_seq[iv: slice[u8], seq: u64, out: mut slice[u8]] {
    expr n = iv.len as i64;
    over[i = 0 until iv.len] {
        set out[i] = iv[i];
    };
    over[k = 0 until 8] {
        expr at     = n - 1 - k;
        set out[at] = out[at] ^^ (((seq >> ((k * 8) as u64)) & 255) as u8);
    };
}
