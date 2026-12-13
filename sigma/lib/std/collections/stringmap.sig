/*
 * std/collections/stringmap — a hash map from str to i64 (book 25.2's
 * containers): open addressing with linear probing over FNV-1a hashes,
 * doubling at 3/4 load. Keys are copied into process-heap memory the map
 * owns, so the caller may reuse its key buffer; and an all-zero value is an
 * empty map (a global needs no constructor). For keys that outlive the map,
 * or other value types, use hashmap_str.
 */

// declarations only: every module mode may import it (book 18.2.3)
mode[functional];

use[std::alloc::heap];
use[std::core::strings];

// a slot: [key data, key length (-1 empty), value]
const SLOT: i64 = 24;

func fnv[s: str] return[u64] {
    return strings::hash[s];
}

private @unsafe func slot_at[tbl: i64, i: i64] return[rawptr] {
    return bitcast[tbl + i * SLOT, rawptr];
}

private @unsafe func key_eq[sl: rawptr, k: str] return[bool] {
    expr kl = deref[bitcast[bitcast[sl, i64] + 8, rawptr], i64];
    if[kl != k.len as i64] {
        return false;
    };
    expr kd = deref[sl, i64];
    over[i = 0 until k.len] {
        if[deref[bitcast[kd + i as i64, rawptr], u8] != k[i]] {
            return false;
        };
    };
    return true;
}

store stringmap {
    mut slots: i64;
    mut cap:   i64;
    mut len:   i64;

    // a fresh table of n slots (all empty)
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op alloc_table[self: stringmap, n: i64] return[bool] {
        match heap::malloc[n * SLOT] {
            Ok[p] => {
                expr b     = bitcast[p, i64];
                mut i: i64 = 0;
                limit[i < n][i += 1] {
                    set deref[bitcast[b + i * SLOT + 8, rawptr], i64] = 0 - 1;
                };
                set self.slots = b;
                set self.cap   = n;
                return true;
            },
            Err[e] => {},
        };
        return false;
    }

    // the slot holding k, or the empty slot where it would go
    // unsafe: raw pointer in the signature: the compiler cannot establish its provenance or bounds
    internal @unsafe op find[self: stringmap, k: str] return[rawptr] {
        mut i = ((fnv[k] % (self.cap as u64)) as i64);
        limit {
            expr sl = slot_at[self.slots, i];
            if[deref[bitcast[bitcast[sl, i64] + 8, rawptr], i64] < 0 || key_eq[sl, k]] {
                return sl;
            };
            set i = (i + 1) % self.cap;
        };
        return bitcast[0, rawptr];
    }

    // k -> v; false when memory runs out
    op put[self: stringmap, k: str, v: i64] return[bool] {
        @unsafe {
            if[self.cap == 0 && !self.alloc_table[16]] {
                return false;
            };
            if[(self.len + 1) * 4 > self.cap * 3] {
                // grow: rehash every entry into a table twice the size
                expr old  = self.slots;
                expr ocap = self.cap;
                if[!self.alloc_table[ocap * 2]] {
                    return false;
                };
                mut j: i64 = 0;
                limit[j < ocap][j += 1] {
                    expr os  = slot_at[old, j];
                    expr okl = deref[bitcast[bitcast[os, i64] + 8, rawptr], i64];
                    if[okl >= 0] {
                        expr okey                                             = view[bitcast[deref[os, i64], ptr[u8]], okl] as str;
                        expr ns                                               = self.find[okey];
                        set deref[ns, i64]                                    = deref[os, i64];
                        set deref[bitcast[bitcast[ns, i64] + 8, rawptr], i64] = okl;
                        set deref[
                            bitcast[
                                bitcast[ns, i64] + 16,
                                rawptr,
                            ],
                            i64,
                        ] = deref[bitcast[bitcast[os, i64] + 16, rawptr], i64];
                    };
                };
                heap::free[bitcast[old, voidptr]];
            };
            expr sl = self.find[k];
            if[deref[bitcast[bitcast[sl, i64] + 8, rawptr], i64] < 0] {
                // a new key: copy its bytes
                mut kd: i64 = 0;
                if[k.len > 0] {
                    match heap::malloc[k.len as i64] {
                        Ok[kp] => {
                            set kd = bitcast[kp, i64];
                        },
                        Err[e] => {
                            return false;
                        },
                    };
                    over[i = 0 until k.len] {
                        set deref[bitcast[kd + i as i64, rawptr], u8] = k[i];
                    };
                };
                set deref[sl, i64]                                    = kd;
                set deref[bitcast[bitcast[sl, i64] + 8, rawptr], i64] = k.len as i64;
                set self.len += 1;
            };
            set deref[bitcast[bitcast[sl, i64] + 16, rawptr], i64] = v;
            return true;
        };
    }

    // the value of k, or default when it is absent
    op get_or[self: stringmap, k: str, default: i64] return[i64] {
        @unsafe {
            if[self.cap == 0] {
                return default;
            };
            expr sl = self.find[k];
            if[deref[bitcast[bitcast[sl, i64] + 8, rawptr], i64] < 0] {
                return default;
            };
            return deref[bitcast[bitcast[sl, i64] + 16, rawptr], i64];
        };
    }

    op has[self: stringmap, k: str] return[bool] {
        @unsafe {
            if[self.cap == 0] {
                return false;
            };
            expr sl = self.find[k];
            return deref[bitcast[bitcast[sl, i64] + 8, rawptr], i64] >= 0;
        };
    }

    op count[self: stringmap] return[i64] {
        return self.len;
    }
}
