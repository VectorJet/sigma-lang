/*
 * std/crypto/blake3 — BLAKE3: hashing, keyed hashing (a MAC), key
 * derivation and extendable output, on the portable reference design
 * (1 KiB chunks, a binary tree of chaining values, 7-round compression).
 *
 *   mut d: array[u8, 32];
 *   blake3::hash[data, d[..]];                 // any out.len (XOF)
 *   blake3::keyed_hash[key32, data, d[..]]?;
 *   blake3::derive_key["myapp 2026 session key", ikm, d[..]];
 *
 *   mut h = blake3::new[];
 *   h.update[a];  h.update[b];  h.finalize[d[..]];
 */

mode[functional];

use[std::crypto::bits];
use[std::crypto::error];

expr IV: array[
    u32,
    8,
] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
expr PERM: array[u64, 16] = [2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8];

const CHUNK_START: u32         = 1;
const CHUNK_END: u32           = 2;
const PARENT: u32              = 4;
const ROOT: u32                = 8;
const KEYED_HASH: u32          = 16;
const DERIVE_KEY_CONTEXT: u32  = 32;
const DERIVE_KEY_MATERIAL: u32 = 64;

func g[s: mut slice[u32], a: u64, b: u64, c: u64, d: u64, x: u32, y: u32] {
    set s[a] = s[a] +% s[b] +% x;
    set s[d] = bits::rotr32[s[d] ^^ s[a], 16];
    set s[c] = s[c] +% s[d];
    set s[b] = bits::rotr32[s[b] ^^ s[c], 12];
    set s[a] = s[a] +% s[b] +% y;
    set s[d] = bits::rotr32[s[d] ^^ s[a], 8];
    set s[c] = s[c] +% s[d];
    set s[b] = bits::rotr32[s[b] ^^ s[c], 7];
}

// the full 16-word compression output
func compress[cv: slice[u32], m0: slice[u32], counter: u64, blen: u32, flags: u32, out: mut slice[u32]] {
    mut s: array[u32, 16];
    mut m: array[u32, 16];
    over[i = 0 until 16] {
        set m[i] = m0[i];
    };
    over[i = 0 until 8] {
        set s[i] = cv[i];
    };
    set s[8]  = IV[0];
    set s[9]  = IV[1];
    set s[10] = IV[2];
    set s[11] = IV[3];
    set s[12] = (counter & 4294967295) as u32;
    set s[13] = (counter >> 32) as u32;
    set s[14] = blen;
    set s[15] = flags;
    over[r = 0 until 7] {
        g[s[..], 0, 4, 8, 12, m[0], m[1]];
        g[s[..], 1, 5, 9, 13, m[2], m[3]];
        g[s[..], 2, 6, 10, 14, m[4], m[5]];
        g[s[..], 3, 7, 11, 15, m[6], m[7]];
        g[s[..], 0, 5, 10, 15, m[8], m[9]];
        g[s[..], 1, 6, 11, 12, m[10], m[11]];
        g[s[..], 2, 7, 8, 13, m[12], m[13]];
        g[s[..], 3, 4, 9, 14, m[14], m[15]];
        if[r < 6] {
            mut t: array[u32, 16];
            over[i = 0 until 16] {
                set t[i] = m[PERM[i]];
            };
            set m = t;
        };
    };
    over[i = 0 until 8] {
        set out[i]     = s[i] ^^ s[i + 8];
        set out[i + 8] = s[i + 8] ^^ cv[i];
    };
}

func words[b: slice[u8], m: mut slice[u32]] {
    over[i = 0 until 16] {
        set m[i] = bits::le32[b, (i as i64) * 4];
    };
}

// what the root node needs to produce output at any counter
store Output {
    mut cv:      array[u32, 8];
    mut block:   array[u32, 16];
    mut counter: u64;
    mut blen:    u32;
    mut flags:   u32;

    op chaining[self: Output, out: mut slice[u32]] {
        mut w: array[u32, 16];
        compress[self.cv[..], self.block[..], self.counter, self.blen, self.flags, w[..]];
        over[i = 0 until 8] {
            set out[i] = w[i];
        };
    }

    op root_bytes[self: Output, out: mut slice[u8]] {
        mut w: array[u32, 16];
        mut wb: array[u8, 64];
        mut oc: u64 = 0;
        mut i: i64  = 0;
        expr n      = out.len as i64;
        limit[i < n][oc += 1] {
            compress[self.cv[..], self.block[..], oc, self.blen, self.flags | ROOT, w[..]];
            over[k = 0 until 16] {
                bits::put_le32[wb[..], (k as i64) * 4, w[k]];
            };
            mut j: i64 = 0;
            limit[j < 64 && i < n][j += 1] {
                set out[i] = wb[j];
                set i += 1;
            };
        };
    }
}

store Hasher {
    mut key:   array[u32, 8];
    mut flags: u32;
    // the current chunk
    mut cv:     array[u32, 8];
    mut chunk:  u64;
    mut buf:    array[u8, 64];
    mut nbuf:   i64;
    mut blocks: i64;
    // the chaining-value stack
    mut stack: array[u32, 432]; // 54 * 8
    mut depth: i64;

    op chunk_start_flag[self: Hasher] return[u32] {
        if[self.blocks == 0] {
            return CHUNK_START;
        };
        return 0;
    }

    op chunk_len[self: Hasher] return[i64] {
        return 64 * self.blocks + self.nbuf;
    }

    op chunk_output[self: Hasher] return[Output] {
        mut o = Output[
            counter = self.chunk,
            blen = self.nbuf as u32,
            flags = self.flags | self.chunk_start_flag[] | CHUNK_END,
        ];
        mut blk: array[u8, 64];
        over[i = 0 until (self.nbuf as u64)] {
            set blk[i] = self.buf[i];
        };
        words[blk[..], o.block[..]];
        over[i = 0 until 8] {
            set o.cv[i] = self.cv[i];
        };
        return o;
    }

    op reset_chunk[self: Hasher, counter: u64] {
        over[i = 0 until 8] {
            set self.cv[i] = self.key[i];
        };
        set self.chunk  = counter;
        set self.nbuf   = 0;
        set self.blocks = 0;
    }

    op push_cv[self: Hasher, cv: slice[u32], total_chunks: u64] {
        mut c: array[u32, 8];
        over[i = 0 until 8] {
            set c[i] = cv[i];
        };
        mut t = total_chunks;
        limit[(t & 1) == 0] {
            set self.depth -= 1;
            expr base = (self.depth * 8) as u64;
            mut blk: array[u32, 16];
            over[i = 0 until 8] {
                set blk[i]     = self.stack[base + (i as u64)];
                set blk[i + 8] = c[i];
            };
            mut w: array[u32, 16];
            compress[self.key[..], blk[..], 0, 64, self.flags | PARENT, w[..]];
            over[i = 0 until 8] {
                set c[i] = w[i];
            };
            set t = t >> 1;
        };
        expr base = (self.depth * 8) as u64;
        over[i = 0 until 8] {
            set self.stack[base + (i as u64)] = c[i];
        };
        set self.depth += 1;
    }

    op update[self: Hasher, data: slice[u8]] {
        expr n     = data.len as i64;
        mut i: i64 = 0;
        limit[i < n] {
            if[self.chunk_len[] == 1024] {
                mut cv: array[u32, 8];
                expr o = self.chunk_output[];
                o.chaining[cv[..]];
                expr total = self.chunk + 1;
                self.push_cv[cv[..], total];
                self.reset_chunk[total];
            };
            if[self.nbuf == 64] {
                mut m: array[u32, 16];
                words[self.buf[..], m[..]];
                mut w: array[u32, 16];
                compress[self.cv[..], m[..], self.chunk, 64, self.flags | self.chunk_start_flag[], w[..]];
                over[k = 0 until 8] {
                    set self.cv[k] = w[k];
                };
                set self.blocks += 1;
                set self.nbuf = 0;
            };
            set self.buf[self.nbuf] = data[i];
            set self.nbuf += 1;
            set i += 1;
        };
    }

    // any number of output bytes; the hasher can keep absorbing afterwards
    op finalize[self: Hasher, out: mut slice[u8]] {
        mut o = self.chunk_output[];
        mut d = self.depth;
        limit[d > 0] {
            set d -= 1;
            mut cv: array[u32, 8];
            o.chaining[cv[..]];
            expr base = (d * 8) as u64;
            mut p     = Output[counter = 0, blen = 64, flags = self.flags | PARENT];
            over[i = 0 until 8] {
                set p.block[i]     = self.stack[base + (i as u64)];
                set p.block[i + 8] = cv[i];
                set p.cv[i]        = self.key[i];
            };
            set o = p;
        };
        o.root_bytes[out];
    }
}

func with_key[key: slice[u32], flags: u32] return[Hasher] {
    mut h = Hasher[flags = flags, chunk = 0, nbuf = 0, blocks = 0, depth = 0];
    over[i = 0 until 8] {
        set h.key[i] = key[i];
        set h.cv[i]  = key[i];
    };
    return h;
}

func new[] return[Hasher] {
    return with_key[IV[..], 0];
}

func new_keyed[key: slice[u8]] return[Hasher!error::CryptoError] {
    if[key.len != 32] {
        return Err[error::CryptoError.InvalidArgument];
    };
    mut k: array[u32, 8];
    over[i = 0 until 8] {
        set k[i] = bits::le32[key, (i as i64) * 4];
    };
    return Ok[with_key[k[..], KEYED_HASH]];
}

func new_derive_key[context: str] return[Hasher] {
    mut c = with_key[IV[..], DERIVE_KEY_CONTEXT];
    c.update[context as slice[u8]];
    mut kb: array[u8, 32];
    c.finalize[kb[..]];
    mut k: array[u32, 8];
    over[i = 0 until 8] {
        set k[i] = bits::le32[kb[..], (i as i64) * 4];
    };
    return with_key[k[..], DERIVE_KEY_MATERIAL];
}

func hash[data: slice[u8], out: mut slice[u8]] {
    mut h = new[];
    h.update[data];
    h.finalize[out];
}

func keyed_hash[key: slice[u8], data: slice[u8], out: mut slice[u8]] return[i64!error::CryptoError] {
    mut h = new_keyed[key]?;
    h.update[data];
    h.finalize[out];
    return Ok[out.len as i64];
}

func derive_key[context: str, material: slice[u8], out: mut slice[u8]] {
    mut h = new_derive_key[context];
    h.update[material];
    h.finalize[out];
}
