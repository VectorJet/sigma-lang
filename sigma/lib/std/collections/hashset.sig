/*
 * std/collections/hashset — a set of keys (libsig collections): a hashmap
 * whose values are unused bytes, with the same hash/equality function
 * pointers, allocator and growth. Iterate with next_slot / key_at.
 *
 *   use[hashset_i64 from std::collections::hashset];
 *   mut s = hashset_i64[a];
 *   eval s.insert[3];  s.contains[3];  s.remove[3];  s.deinit[];
 */

mode[functional];

use[std::core::errors];
use[std::alloc::allocator];
use[std::collections::hashmap];
use[hashmap_new from std::collections::hashmap];
use[hashmap_i64 from std::collections::hashmap];
use[hashmap_str from std::collections::hashmap];

store hashset[K] {
    mut m: hashmap::hashmap[K, u8];

    op count[self: hashset[K]] return[i64] {
        return self.m.count[];
    }

    op is_empty[self: hashset[K]] return[bool] {
        return self.m.is_empty[];
    }

    // add k; true when it was not already in the set
    op insert[self: hashset[K], k: K] return[bool!errors::CoreError] {
        @unsafe {
            expr was = self.m.put[k, 1]?;
            return Ok[!was];
        };
    }

    op contains[self: hashset[K], k: K] return[bool] {
        @unsafe {
            return self.m.contains[k];
        };
    }

    // remove k; true when it was present
    op remove[self: hashset[K], k: K] return[bool] {
        @unsafe {
            return self.m.remove[k];
        };
    }

    op clear[self: hashset[K]] {
        @unsafe {
            self.m.clear[];
        };
    }

    op next_slot[self: hashset[K], i: i64] return[i64] {
        @unsafe {
            return self.m.next_slot[i];
        };
    }

    op key_at[self: hashset[K], i: i64] return[K] {
        @unsafe {
            return self.m.key_at[i];
        };
    }

    op deinit[self: hashset[K]] {
        @unsafe {
            self.m.deinit[];
        };
    }
}

func hashset_new[K][
    a: allocator::allocator,
    hash_fn: func[K] return[u64],
    eq_fn: func[K, K] return[bool],
] return[hashset[K]] {
    return hashset[K][m = hashmap_new[K, u8][a, hash_fn, eq_fn]];
}

func hashset_i64[a: allocator::allocator] return[hashset[i64]] {
    return hashset[i64][m = hashmap_i64[u8][a]];
}

func hashset_str[a: allocator::allocator] return[hashset[str]] {
    return hashset[str][m = hashmap_str[u8][a]];
}
