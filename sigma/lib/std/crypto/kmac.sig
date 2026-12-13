/*
 * std/crypto/kmac — KMAC128 / KMAC256 (NIST SP 800-185): keyed MACs and
 * XOFs on cSHAKE, i.e. on the Keccak sponge from std::crypto::sha3.
 *
 *   mut tag: array[u8, 32];
 *   kmac::kmac256[key, msg, "my app" as slice[u8], tag[..]];   // L = 8 * tag.len
 *
 *   mut m = kmac::kmac128_new[key, custom];
 *   m.update[msg];  m.final[tag[..]];
 */

mode[functional];

use[std::crypto::sha3];

// left_encode / right_encode of x into the sponge
func encode_int[k: sha3::Keccak, x: u64, left: bool] {
    mut b: array[u8, 9];
    mut n: i64 = 0;
    mut v      = x;
    mut tmp: array[u8, 8];
    limit {
        set tmp[n] = (v & 255) as u8;
        set n += 1;
        set v = v >> 8;
        if[v == 0] {
            break;
        };
    };
    mut at: i64 = 0;
    if[left] {
        set b[0] = n as u8;
        set at   = 1;
    };
    over[i = 0 until (n as u64)] {
        set b[(at as u64) + i] = tmp[(n as u64) - 1 - i];
    };
    if[!left] {
        set b[n] = n as u8;
    };
    k.update[b[0 until ((n + 1) as u64)]];
}

func encode_string[k: sha3::Keccak, s: slice[u8]] {
    encode_int[k, (s.len as u64) * 8, true];
    k.update[s];
}

// pad the absorbed length (from `start`) to a multiple of rate with zeros
func pad_to_rate[k: sha3::Keccak, absorbed: i64, rate: i64] {
    mut z: array[u8, 168];
    expr r = absorbed % rate;
    if[r != 0] {
        k.update[z[0 until ((rate - r) as u64)]];
    };
}

func enc_len[x: u64] return[i64] {
    mut n: i64 = 1;
    mut v      = x >> 8;
    limit[v != 0] {
        set n += 1;
        set v = v >> 8;
    };
    return n + 1;
}

store Kmac {
    mut k: sha3::Keccak;

    op update[self: Kmac, data: slice[u8]] {
        self.k.update[data];
    }

    // tag of out.len bytes (L = 8 * out.len)
    op final[self: Kmac, out: mut slice[u8]] {
        encode_int[self.k, (out.len as u64) * 8, false];
        self.k.squeeze[out];
    }
}

func make[rate: i64, key: slice[u8], custom: slice[u8]] return[Kmac] {
    // cSHAKE: domain 0x04 after bytepad(encode_string("KMAC") || encode_string(S))
    mut k     = sha3::make[rate, 4, 0];
    expr name = "KMAC" as slice[u8];
    encode_int[k, rate as u64, true];
    encode_string[k, name];
    encode_string[k, custom];
    expr hdr = enc_len[rate as u64] + enc_len[32] + 4 + enc_len[(custom.len as u64) * 8] + (custom.len as i64);
    pad_to_rate[k, hdr, rate];
    // bytepad(encode_string(K), rate)
    encode_int[k, rate as u64, true];
    encode_string[k, key];
    expr kl = enc_len[rate as u64] + enc_len[(key.len as u64) * 8] + (key.len as i64);
    pad_to_rate[k, kl, rate];
    mut m = Kmac[k = k];
    return m;
}

func kmac128_new[key: slice[u8], custom: slice[u8]] return[Kmac] {
    return make[168, key, custom];
}

func kmac256_new[key: slice[u8], custom: slice[u8]] return[Kmac] {
    return make[136, key, custom];
}

func kmac128[key: slice[u8], msg: slice[u8], custom: slice[u8], out: mut slice[u8]] {
    mut m = kmac128_new[key, custom];
    m.update[msg];
    m.final[out];
}

func kmac256[key: slice[u8], msg: slice[u8], custom: slice[u8], out: mut slice[u8]] {
    mut m = kmac256_new[key, custom];
    m.update[msg];
    m.final[out];
}
