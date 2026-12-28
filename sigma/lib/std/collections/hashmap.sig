/*
 * std/collections/hashmap — a hash map (libsig collections), generic over
 * key and value, parameterised by an allocator. A SwissTable (Abseil's, and
 * Rust's hashbrown): one control byte a slot, probed eight at a time as a
 * u64. The byte is EMPTY, GONE, or seven bits of the hash, so a lookup
 * reads a key only when those match and a miss reads no key at all. Entries
 * hold key and value side by side; the control bytes follow them in the
 * same block. The table doubles at 7/8 load (one that is mostly tombstones
 * is rebuilt at the same size).
 *
 * Keys are compared and hashed by the two function pointers the map is
 * built with (there are no traits yet), as in Zig's HashMap contexts:
 *
 *   use[hashmap_i64 from std::collections::hashmap];
 *   mut m = hashmap_i64[i64][a];            // i64 -> i64
 *   m.put[5, 50];  m.get_or[5, 0];  m.remove[5];  m.deinit[];
 *
 * hashmap_str keys on str (the map stores the str views, not copies: the
 * bytes must outlive the map). Visit the entries with iter[], or by slot
 * with next_slot / key_at / value_at.
 */

mode[functional];

use[std::core::errors];
use[std::core::strings];
use[std::core::integers];
use[std::core::memory];
use[std::alloc::allocator];

// control bytes; a full slot holds the top seven bits of its hash, 0..127
const EMPTY: u8 = 255;
const GONE: u8  = 128;

const GROUP: i64 = 8;                   // slots probed at a time
const ONES: u64  = 72340172838076673;   // 0x01 in every byte
const HIGHS: u64 = 9259542123273814144; // 0x80 in every byte

// Where a word loads from any address, a walk starts at the very slot its
// hash names, and the first GROUP control bytes are repeated after the last
// so that a group may run off the end. Elsewhere walks go by aligned groups.
const UNALIGNED: bool = @ctx[].target == "amd64" || @ctx[].target == "arm64";

// ---- hashing ----------------------------------------------------------------------------------

/*
 * Fibonacci hashing: runs of keys, the common case, land evenly over the
 * table, where a random spread would fill some groups and leave others bare.
 * The product's top bits are the good ones; the key's own high half is folded
 * in first, since a multiply only carries upwards.
 */
private isolated func fib[k: i64] return[u64] {
    expr x = k as[truncate, u64];
    return (x ^^ (x >> 32)) *% 5871781006564002453;
}

func hash_i64[k: i64] return[u64] {
    return integers::rotl[fib[k], 20];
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

// ---- control groups ---------------------------------------------------------------------------

// Each returns the high bit of every byte that matches; the lowest set bit
// is the first slot (every target is little endian).

private isolated func match_empty[group: u64] return[u64] {
    return group & (group << 1) & HIGHS;
}

private isolated func match_free[group: u64] return[u64] {
    return group & HIGHS;
}

private isolated func match_full[group: u64] return[u64] {
    return ~group & HIGHS;
}

// A byte after a true match may match too; the key comparison decides.
private isolated func match_tag[group: u64, tags: u64] return[u64] {
    expr x = group ^^ tags;
    return (x -% ONES) & ~x & HIGHS;
}

private isolated func first_slot[matches: u64] return[i64] {
    return integers::ctz[matches] >> 3;
}

// A table with no block yet: its control bytes are these, never written, and
// its one or two slots (a shift of 63) start walks that end at once.
const NO_SLOTS: str = "\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff";

private isolated func no_ctrl[] return[i64] {
    @unsafe {
        return bitcast[NO_SLOTS.data, i64];
    };
}

// where the walk for slot i starts
private isolated func group_of[i: i64] return[i64] {
    if[UNALIGNED] {
        return i;
    };
    return i & ~(GROUP - 1);
}

// Copy the value at address from to address to, bit for bit: a map keeps
// what a str or a pointer views only as long as its owner does (the header
// comment), so the borrow the checker sees ends here.
// unsafe: both addresses must hold a T
private isolated @unsafe func place[T][to: i64, from: i64] {
    set deref[memory::ptr_at[T][to]] = deref[memory::ptr_at[T][from]];
}

store entry[K, V] {
    mut key: K;
    mut val: V;
}

store hashmap[K, V] {
    mut alloc:   allocator::allocator;
    mut hash_fn: func[K] return[u64];
    mut eq_fn:   func[K, K] return[bool];
    mut builtin: bool; // hash_i64 / eq_i64 on i64 keys: no calls
    mut slots:   i64;  // cap entries, then cap + GROUP control bytes
    mut ctrl:    i64;
    mut cap:     i64;  // 0, or a power of two, at least GROUP
    mut shift:   i64;  // 64 - log2 of cap; 63 when cap is 0
    mut len:     i64;  // live entries
    mut room:    i64;  // EMPTY slots that may still be taken before a rehash

    op count[self: hashmap[K, V]] return[i64] {
        return self.len;
    }

    op is_empty[self: hashmap[K, V]] return[bool] {
        return self.len == 0;
    }

    // k's hash in the table as it is now (it changes when the table grows):
    // the low bits are its slot, the top seven its control byte. find
    // computes the same two for integer keys.
    private op hash_of[self: hashmap[K, V], k: K] return[u64] {
        if[K == i64 && self.builtin] {
            @unsafe {
                expr p = fib[memory::load_i64[memory::addr_of[addr[k]]]];
                return (p >> self.shift) | ((p >> 32) << 57);
            };
        };
        return self.hash_fn[k];
    }

    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op entry_at[self: hashmap[K, V], i: i64] return[i64] {
        return self.slots +% i *% (sizeof(entry[K, V]) as i64);
    }

    // the address of the value of the entry at address e
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op val_of[self: hashmap[K, V], e: i64] return[i64] {
        return memory::addr_of[addr[memory::ptr_at[entry[K, V]][e].val]];
    }

    // unsafe: 'at' must be a slot a walk may start at
    private @unsafe op group_at[self: hashmap[K, V], at: i64] return[u64] {
        return memory::load_i64[self.ctrl +% at] as[truncate, u64];
    }

    // unsafe: i must be a slot of the table
    private @unsafe op set_ctrl[self: hashmap[K, V], i: i64, c: u8] {
        // the copy after the end, or slot i itself once more
        expr ctrl = self.ctrl;
        memory::store_u8[ctrl +% ((i -% GROUP) & (self.cap -% 1)) +% GROUP, c];
        memory::store_u8[ctrl +% i, c];
    }

    /*
     * the slot holding k, or -1; h is its hash when known, else it is made
     * here (find is then no more than one call for such keys). Some slot is
     * always EMPTY and the triangular steps reach every group, so the walk
     * ends.
     */
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op find_called[self: hashmap[K, V], k: K, known: bool, hash: u64] return[i64] {
        if[self.cap == 0] {
            return 0 - 1;
        };
        mut h = hash;
        if[!known] {
            set h = self.hash_fn[k];
        };
        expr mask     = self.cap -% 1;
        expr tags     = (h >> 57) *% ONES;
        mut at: i64   = group_of[(h as[truncate, i64]) & mask];
        mut step: i64 = 0;
        limit {
            expr group  = self.group_at[at];
            mut matches = match_tag[group, tags];
            limit[matches != 0] {
                expr i = (at +% first_slot[matches]) & mask;
                if[self.eq_fn[deref[memory::ptr_at[K][self.entry_at[i]]], k]] {
                    return i;
                };
                set matches = matches & (matches -% 1);
            };
            if[match_empty[group] != 0] {
                return 0 - 1;
            };
            set step = step +% GROUP;
            set at   = (at +% step) & mask;
        };
        return 0 - 1;
    }

    // the first EMPTY or GONE slot on the way of hash h
    // unsafe: the table must have an allocated block
    private @unsafe op free_slot[self: hashmap[K, V], h: u64] return[i64] {
        expr mask     = self.cap -% 1;
        mut at: i64   = group_of[(h as[truncate, i64]) & mask];
        mut step: i64 = 0;
        limit[match_free[self.group_at[at]] == 0] {
            set step = step +% GROUP;
            set at   = (at +% step) & mask;
        };
        return (at +% first_slot[match_free[self.group_at[at]]]) & mask;
    }

    // find for an integer key, from the first group on
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op find_int[self: hashmap[K, V], key: i64] return[i64] {
        expr p        = fib[key];
        expr tags     = ((p >> 32) & 127) *% ONES;
        expr mask     = self.cap -% 1;
        mut at: i64   = group_of[(p >> self.shift) as[truncate, i64]];
        mut step: i64 = 0;
        limit {
            expr group  = self.group_at[at];
            mut matches = match_tag[group, tags];
            limit[matches != 0] {
                expr i = (at +% first_slot[matches]) & mask;
                if[memory::load_i64[self.entry_at[i]] == key] {
                    return i;
                };
                set matches = matches & (matches -% 1);
            };
            if[match_empty[group] != 0] {
                return 0 - 1;
            };
            set step = step +% GROUP;
            set at   = (at +% step) & mask;
        };
        return 0 - 1;
    }

    /*
     * the slot holding k, or -1. An integer key of hashmap_i64 is nearly
     * always the first match of its first group, or that group has an EMPTY
     * slot and no match: this much is done right here, with no call and as
     * briefly as it goes, and in a table larger than the cache the lookups of
     * a loop then overlap
     */
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op find[self: hashmap[K, V], k: K] return[i64] {
        if[K == i64 && self.builtin] {
            expr key     = memory::load_i64[memory::addr_of[addr[k]]];
            expr p       = fib[key];
            expr at      = group_of[(p >> self.shift) as[truncate, i64]];
            expr group   = self.group_at[at];
            expr matches = match_tag[group, ((p >> 32) & 127) *% ONES];
            if[matches != 0] {
                expr i = (at +% first_slot[matches]) & (self.cap -% 1);
                if[memory::load_i64[self.entry_at[i]] == key] {
                    return i;
                };
            } elif[match_empty[group] != 0] {
                return 0 - 1;
            };
            return self.find_int[key];
        };
        return self.find_called[k, false, 0];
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
        return self.val_of[self.entry_at[i]];
    }

    op get_or[self: hashmap[K, V], k: K, default: V] return[V] {
        @unsafe {
            expr i = self.find[k];
            if[i < 0] {
                return default;
            };
            return memory::ptr_at[entry[K, V]][self.entry_at[i]].val;
        };
    }

    // all control bytes to EMPTY
    // unsafe: the table must have an allocated block
    private @unsafe op wipe[self: hashmap[K, V]] {
        mut at: i64 = 0;
        limit[at <= self.cap][at = at +% GROUP] {
            memory::store_i64[self.ctrl +% at, 0 - 1];
        };
    }

    // rebuild at n slots (a power of two, enough for every live entry)
    // unsafe: returns or consumes a raw address/handle into the object's storage
    private @unsafe op rehash[self: hashmap[K, V], n: i64] return[i64!errors::CoreError] {
        expr esz       = sizeof(entry[K, V]) as i64;
        mut block: i64 = 0;
        match self.alloc.alloc_addr[n * (esz + 1) + GROUP, 16] {
            Ok[p] => { set block = p; },
            Err[e] => { return Err[errors::CoreError.OutOfMemory]; },
        };
        expr old_slots = self.slots;
        expr old_ctrl  = self.ctrl;
        expr old_cap   = self.cap;
        set self.slots = block;
        set self.ctrl  = block + n * esz;
        set self.cap   = n;
        set self.shift = 64 - integers::ctz[n as u64];
        set self.room  = n -% (n >> 3) -% self.len;
        self.wipe[];
        mut at: i64 = 0;
        limit[at < old_cap][at = at +% GROUP] {
            mut full = match_full[memory::load_i64[old_ctrl +% at] as[truncate, u64]];
            limit[full != 0] {
                expr from = old_slots +% (at +% first_slot[full]) *% esz;
                expr h    = self.hash_of[deref[memory::ptr_at[K][from]]];
                expr i    = self.free_slot[h];
                self.set_ctrl[i, (h >> 57) as u8];
                set deref[memory::ptr_at[entry[K, V]][self.entry_at[i]]] = deref[memory::ptr_at[entry[K, V]][from]];
                set full                                                 = full & (full -% 1);
            };
        };
        if[old_cap != 0] {
            self.alloc.free_addr[old_slots, old_cap * (esz + 1) + GROUP, 16];
        };
        return Ok[n];
    }

    // grow to hold at least n entries, so that puts up to there never rehash;
    // returns the number of slots
    op reserve[self: hashmap[K, V], n: i64] return[i64!errors::CoreError] {
        if[n <= self.len +% self.room] {
            return Ok[self.cap];
        };
        if[n > (1 << 61) / (sizeof(entry[K, V]) as i64 + 1)] {
            return Err[errors::CoreError.OutOfMemory];
        };
        mut slots = GROUP;
        limit[slots -% (slots >> 3) < n] {
            set slots = slots *% 2;
        };
        @unsafe {
            return self.rehash[slots];
        };
    }

    // Write a new entry into slot i, EMPTY or GONE.
    // unsafe: i must be a free slot of the table
    private @unsafe op fill[self: hashmap[K, V], i: i64, tag: u8, k: K, v: V] {
        // GONE is even, EMPTY odd: only an EMPTY slot uses up room
        set self.room = self.room -% (memory::load_u8[self.ctrl +% i] & 1) as i64;
        set self.len  = self.len +% 1;
        self.set_ctrl[i, tag];
        expr e = self.entry_at[i];
        place[K][e, memory::addr_of[addr[k]]];
        place[V][self.val_of[e], memory::addr_of[addr[v]]];
    }

    // put for the integer keys of hashmap_i64, find's walk: replace, or
    // take the first free slot on the way; true when k was present
    // unsafe: room must be above zero
    private @unsafe op put_int[self: hashmap[K, V], key: i64, k: K, v: V] return[bool!errors::CoreError] {
        expr p         = fib[key];
        expr tags      = ((p >> 32) & 127) *% ONES;
        expr mask      = self.cap -% 1;
        mut at: i64    = group_of[(p >> self.shift) as[truncate, i64]];
        mut step: i64  = 0;
        mut grave: i64 = 0 - 1;
        limit {
            expr group  = self.group_at[at];
            mut matches = match_tag[group, tags];
            limit[matches != 0] {
                expr e = self.entry_at[(at +% first_slot[matches]) & mask];
                if[memory::load_i64[e] == key] {
                    place[V][self.val_of[e], memory::addr_of[addr[v]]];
                    return Ok[true];
                };
                set matches = matches & (matches -% 1);
            };
            expr free = match_free[group];
            if[free != 0 && grave < 0] {
                set grave = (at +% first_slot[free]) & mask;
            };
            if[match_empty[group] != 0] {
                self.fill[grave, ((p >> 32) & 127) as u8, k, v];
                return Ok[false];
            };
            set step = step +% GROUP;
            set at   = (at +% step) & mask;
        };
        return Ok[false];
    }

    // insert or replace; true when k was already present
    op put[self: hashmap[K, V], k: K, v: V] return[bool!errors::CoreError] {
        if[K == i64 && self.builtin && self.room > 0] {
            @unsafe {
                return self.put_int[memory::load_i64[memory::addr_of[addr[k]]], k, v];
            };
        };
        return self.put_called[k, v];
    }

    // the general put: any key, and the one place the table grows
    private op put_called[self: hashmap[K, V], k: K, v: V] return[bool!errors::CoreError] {
        @unsafe {
            mut h    = self.hash_of[k];
            expr hit = self.find_called[k, true, h];
            if[hit >= 0] {
                place[V][self.val_of[self.entry_at[hit]], memory::addr_of[addr[v]]];
                return Ok[true];
            };
            if[self.room <= 0] {
                // twice the size, or the same one when tombstones filled it
                mut n = self.cap;
                if[n == 0] {
                    set n = GROUP;
                } elif[(self.len + 1) * 2 > self.cap] {
                    set n = self.cap * 2;
                };
                self.rehash[n]?;
                set h = self.hash_of[k];
            };
            self.fill[self.free_slot[h], (h >> 57) as u8, k, v];
            return Ok[false];
        };
    }

    // Empty slot i. An EMPTY slot ends every walk whose group holds it: when
    // every group around i has one, no walk goes past i, and i needs no
    // tombstone.
    // unsafe: i must be a full slot, ctrl the control bytes, mask cap - 1
    private @unsafe op erase[self: hashmap[K, V], ctrl: i64, mask: i64, i: i64] {
        expr back = ctrl +% ((i -% GROUP) & mask);
        mut spare = 0; // -1 when i may be EMPTY again, else 0
        if[UNALIGNED] {
            // the slots taken in a row before i and from i on, in bits
            expr before = match_empty[memory::load_i64[back] as[truncate, u64]];
            expr after  = match_empty[memory::load_i64[ctrl +% i] as[truncate, u64]];
            // (and 7 more: 63 at most for a run of seven, 64 or more for eight)
            set spare = (integers::clz[before] +% integers::ctz[after] -% 64) >> 63;
        } else {
            if[match_empty[self.group_at[i & ~(GROUP - 1)]] != 0] {
                set spare = 0 - 1;
            };
        };
        expr c = ((spare | 128) & 255) as u8; // EMPTY or GONE
        memory::store_u8[back +% GROUP, c];   // the copy after the end, or slot i
        memory::store_u8[ctrl +% i, c];
        set self.room = self.room -% spare;
        set self.len  = self.len -% 1;
    }

    // remove k; true when it was present
    op remove[self: hashmap[K, V], k: K] return[bool] {
        @unsafe {
            if[K == i64 && self.builtin] {
                // find and erase in one, each field read once
                expr key     = memory::load_i64[memory::addr_of[addr[k]]];
                expr p       = fib[key];
                expr at      = group_of[(p >> self.shift) as[truncate, i64]];
                expr ctrl    = self.ctrl;
                expr mask    = self.cap -% 1;
                expr group   = memory::load_i64[ctrl +% at] as[truncate, u64];
                expr matches = match_tag[group, ((p >> 32) & 127) *% ONES];
                if[matches != 0] {
                    expr first = (at +% first_slot[matches]) & mask;
                    if[memory::load_i64[self.entry_at[first]] == key] {
                        self.erase[ctrl, mask, first];
                        return true;
                    };
                } elif[match_empty[group] != 0] {
                    return false;
                };
                expr i = self.find_int[key];
                if[i < 0] {
                    return false;
                };
                self.erase[ctrl, mask, i];
                return true;
            };
            expr i = self.find_called[k, false, 0];
            if[i < 0] {
                return false;
            };
            self.erase[self.ctrl, self.cap -% 1, i];
            return true;
        };
    }

    // forget every entry, keep the table
    op clear[self: hashmap[K, V]] {
        @unsafe {
            self.wipe[];
            set self.len  = 0;
            set self.room = self.cap -% (self.cap >> 3);
        };
    }

    // iteration: the first full slot at or after i, or -1
    op next_slot[self: hashmap[K, V], i: i64] return[i64] {
        if[i < 0 || i >= self.cap] {
            return 0 - 1;
        };
        @unsafe {
            // the slots of i's group before i do not count
            mut at   = i & ~(GROUP - 1);
            mut full = match_full[self.group_at[at]] & (HIGHS << ((i & (GROUP - 1)) *% 8));
            limit[full == 0] {
                set at = at +% GROUP;
                if[at >= self.cap] {
                    return 0 - 1;
                };
                set full = match_full[self.group_at[at]];
            };
            return at +% first_slot[full];
        };
    }

    // Validate a slot once for both key_at and value_at.
    private @unsafe op checked_slot[self: hashmap[K, V], i: i64] return[i64] {
        if[i < 0 || i >= self.cap] {
            panic["hashmap slot out of bounds"];
        };
        if[memory::load_u8[self.ctrl +% i] >= GONE] {
            panic["hashmap slot is not occupied"];
        };
        return self.entry_at[i];
    }

    op key_at[self: hashmap[K, V], i: i64] return[K] {
        @unsafe {
            return memory::ptr_at[entry[K, V]][self.checked_slot[i]].key;
        };
    }

    op value_at[self: hashmap[K, V], i: i64] return[V] {
        @unsafe {
            return memory::ptr_at[entry[K, V]][self.checked_slot[i]].val;
        };
    }

    /*
     * Visit every entry once, in no particular order. The iterator is valid
     * until the map changes:
     *   mut it = m.iter[];
     *   limit[it.next[]] { ... it.key[] ... it.value[] ... };
     */
    op iter[self: hashmap[K, V]] return[map_iter[K, V]] {
        return map_iter[K, V][
            full = 0,
            group = self.ctrl -% GROUP,
            end = self.ctrl +% self.cap,
            base = self.slots -% GROUP *% (sizeof(entry[K, V]) as i64),
            at = 0,
        ];
    }

    op deinit[self: hashmap[K, V]] {
        @unsafe {
            if[self.cap != 0] {
                self.alloc.free_addr[self.slots, self.cap * (sizeof(entry[K, V]) as i64 + 1) + GROUP, 16];
            };
            set self.slots = 0;
            set self.ctrl  = no_ctrl[];
            set self.cap   = 0;
            set self.shift = 63;
            set self.len   = 0;
            set self.room  = 0;
        };
    }
}

store map_iter[K, V] {
    mut full:  u64; // the full slots of the current group not visited yet
    mut group: i64; // the address of its control bytes
    mut end:   i64; // where the control bytes end
    mut base:  i64; // the address of its first entry
    mut at:    i64; // the current entry, 0 before the first and after the last

    // step to the next entry; false when there is none
    op next[self: map_iter[K, V]] return[bool] {
        expr esz = sizeof(entry[K, V]) as i64;
        mut full = self.full;
        limit[full == 0] {
            if[self.group +% GROUP >= self.end] {
                set self.at = 0;
                return false;
            };
            set self.group = self.group +% GROUP;
            set self.base  = self.base +% GROUP *% esz;
            @unsafe {
                set full = match_full[memory::load_i64[self.group] as[truncate, u64]];
            };
        };
        set self.full = full & (full -% 1);
        set self.at   = self.base +% first_slot[full] *% esz;
        return true;
    }

    op key[self: map_iter[K, V]] return[K] {
        if[self.at == 0] {
            panic["hashmap iterator is not on an entry"];
        };
        @unsafe {
            return memory::ptr_at[entry[K, V]][self.at].key;
        };
    }

    op value[self: map_iter[K, V]] return[V] {
        if[self.at == 0] {
            panic["hashmap iterator is not on an entry"];
        };
        @unsafe {
            return memory::ptr_at[entry[K, V]][self.at].val;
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
        builtin = false,
        slots = 0,
        ctrl = no_ctrl[],
        cap = 0,
        shift = 63,
        len = 0,
        room = 0,
    ];
}

// i64 keys
func hashmap_i64[V][a: allocator::allocator] return[hashmap[i64, V]] {
    mut m         = hashmap_new[i64, V][a, hash_i64, eq_i64];
    set m.builtin = true;
    return m;
}

// str keys (views: the bytes must outlive the map)
func hashmap_str[V][a: allocator::allocator] return[hashmap[str, V]] {
    return hashmap_new[str, V][a, hash_str, eq_str];
}
