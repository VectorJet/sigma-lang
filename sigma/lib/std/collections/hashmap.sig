/*
 * std/collections/hashmap — a hash map (libsig collections), generic over
 * key and value, parameterised by an allocator. Open addressing with linear
 * probing over a power-of-two table, tombstones on removal, doubling at 3/4
 * load (a table that is mostly tombstones is rebuilt at the same size).
 *
 * Keys are compared and hashed by the two function pointers the map is
 * built with (there are no traits yet), as in Zig's HashMap contexts:
 *
 *   use[hashmap_i64 from std::collections::hashmap];
 *   mut m = hashmap_i64[i64][a];            // i64 -> i64
 *   eval m.put[5, 50];  m.get_or[5, 0];  m.remove[5];  m.deinit[];
 *
 * hashmap_str keys on str (the map stores the str views, not copies: the
 * bytes must outlive the map). Slots are three parallel arrays (state, key,
 * value); iterate with next_slot / key_at / value_at.
 */

mode[functional];

use[std::core::errors];
use[std::core::strings];
use[std::core::bytes];
use[std::alloc::allocator];
use[addr_of from std::core::memory];
use[ptr_at from std::core::memory];
use[raw_at from std::core::memory];

const EMPTY: i64 = 0;
const FULL: i64  = 1;
const GONE: i64  = 2;

// ---- hashing ----------------------------------------------------------------------------------

// splitmix64 finaliser: a good bit mixer for integer keys
func hash_i64[k: i64] return[u64] {
    mut x = k as u64;
    set x = (x ^^ (x >> 30)) *% 13787848793156543929;
    set x = (x ^^ (x >> 27)) *% 10723151780598845931;
    return x ^^ (x >> 31);
}

func eq_i64[a: i64, b: i64] return[bool] {
    return a == b;
}

func hash_str[k: str] return[u64] {
    return strings::hash[k];
}

func eq_str[a: str, b: str] return[bool] {
    return strings::equal[a, b];
}

store hashmap[K, V] {
    mut alloc:   allocator::allocator;
    mut hash_fn: func[K] return[u64];
    mut eq_fn:   func[K, K] return[bool];
    mut states:  i64; // cap bytes
    mut keys:    i64; // cap keys
    mut vals:    i64; // cap values
    mut cap:     i64; // 0, or a power of two
    mut len:     i64; // live entries
    mut used:    i64; // live + tombstones

    op count[self: hashmap[K, V]] return[i64] {
        return self.len;
    }

    op is_empty[self: hashmap[K, V]] return[bool] {
        return self.len == 0;
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op state_at[self: hashmap[K, V], i: i64] return[i64] {
        return deref[raw_at[self.states + i], u8] as i64;
    }

    // the slot holding k, or -1
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op find[self: hashmap[K, V], k: K] return[i64] {
        if[self.cap == 0] {
            return 0 - 1;
        };
        expr mask       = self.cap - 1;
        mut i           = (self.hash_fn[k] & (mask as u64)) as i64;
        mut probes: i64 = 0;
        limit[probes < self.cap][probes += 1] {
            expr st = self.state_at[i];
            if[st == EMPTY] {
                return 0 - 1;
            };
            if[st == FULL && self.eq_fn[deref[ptr_at[K][self.keys + i * (sizeof(K) as i64)]], k]] {
                return i;
            };
            set i = (i + 1) & mask;
        };
        return 0 - 1;
    }

    op contains[self: hashmap[K, V], k: K] return[bool] {
        @unsafe {
            return self.find[k] >= 0;
        };
    }

    // the address of k's value (valid until the map changes), or 0
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op get_ptr[self: hashmap[K, V], k: K] return[i64] {
        expr i = self.find[k];
        if[i < 0] {
            return 0;
        };
        return self.vals + i * (sizeof(V) as i64);
    }

    // Free whichever table arrays were successfully allocated. A zero
    // address marks an allocation that did not happen.
    private @unsafe op free_arrays[
        self: hashmap[K, V],
        states: i64,
        keys: i64,
        vals: i64,
        cap: i64,
        ksz: i64,
        vsz: i64,
    ] {
        if[states != 0] {
            self.alloc.free_addr[states, cap, 1];
        };
        if[keys != 0] {
            self.alloc.free_addr[keys, cap * ksz, 16];
        };
        if[vals != 0] {
            self.alloc.free_addr[vals, cap * vsz, 16];
        };
    }

    // Reinsert one live entry into the new table during rehash.
    private @unsafe op rehash_entry[
        self: hashmap[K, V],
        old_states: i64,
        old_keys: i64,
        old_vals: i64,
        new_states: i64,
        new_keys: i64,
        new_vals: i64,
        n: i64,
        ksz: i64,
        vsz: i64,
        i: i64,
    ] {
        if[deref[raw_at[old_states + i], u8] as i64 != FULL] {
            return;
        };
        expr key_at_old = old_keys + i * ksz;
        mut j           = (self.hash_fn[deref[ptr_at[K][key_at_old]]] & ((n - 1) as u64)) as i64;
        limit[deref[raw_at[new_states + j], u8] != 0] {
            set j = (j + 1) & (n - 1);
        };
        set deref[raw_at[new_states + j], u8] = FULL as u8;
        bytes::copy[new_keys + j * ksz, key_at_old, ksz];
        bytes::copy[new_vals + j * vsz, old_vals + i * vsz, vsz];
    }

    // Validate a slot once for both key_at and value_at.
    private @unsafe op checked_slot[self: hashmap[K, V], i: i64] return[i64] {
        if[i < 0 || i >= self.cap] {
            panic["hashmap slot out of bounds"];
        };
        if[self.state_at[i] != FULL] {
            panic["hashmap slot is not occupied"];
        };
        return i;
    }

    op get_or[self: hashmap[K, V], k: K, default: V] return[V] {
        @unsafe {
            expr i = self.find[k];
            if[i < 0] {
                return default;
            };
            return deref[ptr_at[V][self.vals + i * (sizeof(V) as i64)]];
        };
    }

    // rebuild at n slots (a power of two, enough for every live entry)
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op rehash[self: hashmap[K, V], n: i64] return[i64!errors::CoreError] {
        expr ksz    = sizeof(K) as i64;
        expr vsz    = sizeof(V) as i64;
        mut ns: i64 = 0;
        mut nk: i64 = 0;
        mut nv: i64 = 0;
        match self.alloc.alloc_addr[n, 1] {
            Ok[p] => { set ns = p; },
            Err[e] => { return Err[errors::CoreError.OutOfMemory]; },
        };
        match self.alloc.alloc_addr[n * ksz, 16] {
            Ok[p] => { set nk = p; },
            Err[e] => {
                self.free_arrays[ns, 0, 0, n, ksz, vsz];
                return Err[errors::CoreError.OutOfMemory];
            },
        };
        match self.alloc.alloc_addr[n * vsz, 16] {
            Ok[p] => { set nv = p; },
            Err[e] => {
                self.free_arrays[ns, nk, 0, n, ksz, vsz];
                return Err[errors::CoreError.OutOfMemory];
            },
        };

        mut z: i64 = 0;
        limit[z < n][z += 1] {
            set deref[raw_at[ns + z], u8] = EMPTY as u8;
        };
        expr old_cap = self.cap;
        expr os      = self.states;
        expr ok      = self.keys;
        expr ov      = self.vals;
        mut i: i64   = 0;
        limit[i < old_cap][i += 1] {
            self.rehash_entry[os, ok, ov, ns, nk, nv, n, ksz, vsz, i];
        };
        self.free_arrays[os, ok, ov, old_cap, ksz, vsz];
        set self.states = ns;
        set self.keys   = nk;
        set self.vals   = nv;
        set self.cap    = n;
        set self.used   = self.len;
        return Ok[n];
    }

    // insert or replace; true when k was already present
    op put[self: hashmap[K, V], k: K, v: V] return[bool!errors::CoreError] {
        @unsafe {
            expr hit = self.find[k];
            if[hit >= 0] {
                bytes::copy[self.vals + hit * (sizeof(V) as i64), addr_of[addr[v]], sizeof(V) as i64];
                return Ok[true];
            };
            if[(self.used + 1) * 4 > self.cap * 3] {
                mut n = self.cap;
                if[n == 0] {
                    set n = 8;
                } elif[(self.len + 1) * 2 > self.cap] {
                    set n = self.cap * 2;
                };
                self.rehash[n]?;
            };
            expr mask = self.cap - 1;
            mut i     = (self.hash_fn[k] & (mask as u64)) as i64;
            limit[self.state_at[i] == FULL] {
                set i = (i + 1) & mask;
            };
            if[self.state_at[i] == EMPTY] {
                set self.used += 1;
            };
            set deref[raw_at[self.states + i], u8] = 1;
            bytes::copy[self.keys + i * (sizeof(K) as i64), addr_of[addr[k]], sizeof(K) as i64];
            bytes::copy[self.vals + i * (sizeof(V) as i64), addr_of[addr[v]], sizeof(V) as i64];
            set self.len += 1;
            return Ok[false];
        };
    }

    // remove k; true when it was present
    op remove[self: hashmap[K, V], k: K] return[bool] {
        @unsafe {
            expr i = self.find[k];
            if[i < 0] {
                return false;
            };
            set deref[raw_at[self.states + i], u8] = 2;
            set self.len -= 1;
            return true;
        };
    }

    // forget every entry, keep the table
    op clear[self: hashmap[K, V]] {
        @unsafe {
            mut i: i64 = 0;
            limit[i < self.cap][i += 1] {
                set deref[raw_at[self.states + i], u8] = 0;
            };
            set self.len  = 0;
            set self.used = 0;
        };
    }

    // iteration: the first full slot at or after i, or -1
    op next_slot[self: hashmap[K, V], i: i64] return[i64] {
        @unsafe {
            mut j = i;
            limit[j < self.cap][j += 1] {
                if[self.state_at[j] == FULL] {
                    return j;
                };
            };
            return 0 - 1;
        };
    }

    op key_at[self: hashmap[K, V], i: i64] return[K] {
        @unsafe {
            expr slot = self.checked_slot[i];
            return deref[ptr_at[K][self.keys + slot * (sizeof(K) as i64)]];
        };
    }

    op value_at[self: hashmap[K, V], i: i64] return[V] {
        @unsafe {
            expr slot = self.checked_slot[i];
            return deref[ptr_at[V][self.vals + slot * (sizeof(V) as i64)]];
        };
    }

    op deinit[self: hashmap[K, V]] {
        @unsafe {
            self.free_arrays[self.states, self.keys, self.vals, self.cap, sizeof(K) as i64, sizeof(V) as i64];
            set self.states = 0;
            set self.keys   = 0;
            set self.vals   = 0;
            set self.cap    = 0;
            set self.len    = 0;
            set self.used   = 0;
        };
    }
}

func hashmap_new[
    K,
    V,
][a: allocator::allocator, hash_fn: func[K] return[u64], eq_fn: func[K, K] return[bool]] return[hashmap[K, V]] {
    return hashmap[K, V][
        alloc = a,
        hash_fn = hash_fn,
        eq_fn = eq_fn,
        states = 0,
        keys = 0,
        vals = 0,
        cap = 0,
        len = 0,
        used = 0,
    ];
}

// i64 keys
func hashmap_i64[V][a: allocator::allocator] return[hashmap[i64, V]] {
    return hashmap_new[i64, V][a, hash_i64, eq_i64];
}

// str keys (views: the bytes must outlive the map)
func hashmap_str[V][a: allocator::allocator] return[hashmap[str, V]] {
    return hashmap_new[str, V][a, hash_str, eq_str];
}
