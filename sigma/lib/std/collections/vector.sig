/*
 * std/collections/vector — a growable array (libsig collections), generic
 * over its element type and parameterised by an allocator, after Zig's
 * ArrayList. Nothing allocates behind your back: the vector holds the
 * allocator it was given, and deinit returns the memory to it.
 *
 *   use[vector_new from std::collections::vector];
 *   mut xs = vector_new[i64][a];       // a: allocator::allocator
 *   eval xs.push[7];  xs.get[0];  xs.pop[];  xs.deinit[];
 *
 * Indexing is bounds-checked (R001 through panic). Growth doubles (minimum 4).
 * Elements are copied bytewise, so T must not need a destructor.
 */

mode[functional];

use[std::core::errors];
use[std::core::bytes];
use[std::core::sort];
use[std::alloc::allocator];
use[addr_of from std::core::memory];
use[ptr_at from std::core::memory];

// i is no index of n elements: a negative one is huge as a u64
private isolated func outside[i: i64, n: i64] return[bool] {
    return i as[truncate, u64] >= n as[truncate, u64];
}

store vector[T] {
    mut alloc: allocator::allocator;
    mut data:  i64;
    mut len:   i64;
    mut cap:   i64;

    // grow to hold at least n elements
    op reserve[self: vector[T], n: i64] return[i64!errors::CoreError] {
        @unsafe {
            if[n <= self.cap] {
                return Ok[self.cap];
            };
            mut ncap = self.cap * 2;
            if[ncap < 4] {
                set ncap = 4;
            };
            if[ncap < n] {
                set ncap = n;
            };
            expr esz = sizeof(T) as i64;
            match self.alloc.realloc_addr[self.data, self.cap * esz, 16, ncap * esz] {
                Ok[p] => {
                    set self.data = p;
                    set self.cap  = ncap;
                    return Ok[ncap];
                },
                Err[e] => {
                    return Err[errors::CoreError.OutOfMemory];
                },
            };
        };
    }

    // append v; the index it landed at
    op push[self: vector[T], v: T] return[i64!errors::CoreError] {
        @unsafe {
            self.reserve[self.len + 1]?;
            bytes::copy[self.slot[self.len], addr_of[addr[v]], sizeof(T) as i64];
            set self.len = self.len +% 1;
            return Ok[self.len -% 1];
        };
    }

    // the address of element i. The block holds cap elements, so the address
    // of one in it cannot wrap.
    // unsafe: i must be in 0 ..= cap
    private @unsafe op slot[self: vector[T], i: i64] return[i64] {
        return self.data +% i *% (sizeof(T) as i64);
    }

    op count[self: vector[T]] return[i64] {
        return self.len;
    }

    op is_empty[self: vector[T]] return[bool] {
        return self.len == 0;
    }

    op get[self: vector[T], i: i64] return[T] {
        @unsafe {
            if[outside[i, self.len]] {
                panic["vector index out of bounds"];
            };
            return deref[ptr_at[T][self.slot[i]]];
        };
    }

    op put[self: vector[T], i: i64, v: T] {
        @unsafe {
            if[outside[i, self.len]] {
                panic["vector index out of bounds"];
            };
            bytes::copy[self.slot[i], addr_of[addr[v]], sizeof(T) as i64];
        };
    }

    // the address of element i (valid until the vector grows)
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op at[self: vector[T], i: i64] return[i64] {
        if[outside[i, self.len]] {
            panic["vector index out of bounds"];
        };
        return self.slot[i];
    }

    op last[self: vector[T]] return[T] {
        @unsafe {
            if[self.len == 0] {
                panic["vector.last of an empty vector"];
            };
            return deref[ptr_at[T][self.slot[self.len -% 1]]];
        };
    }

    // remove and return the last element
    op pop[self: vector[T]] return[T] {
        @unsafe {
            if[self.len == 0] {
                panic["vector.pop of an empty vector"];
            };
            set self.len -= 1;
            return deref[ptr_at[T][self.slot[self.len]]];
        };
    }

    // insert v before index i (0 ..= len), shifting the tail up
    op insert[self: vector[T], i: i64, v: T] return[i64!errors::CoreError] {
        @unsafe {
            if[i < 0 || i > self.len] {
                return Err[errors::CoreError.OutOfBounds];
            };
            self.reserve[self.len + 1]?;
            expr esz = sizeof(T) as i64;
            bytes::move[self.data + (i + 1) * esz, self.data + i * esz, (self.len - i) * esz];
            bytes::copy[self.data + i * esz, addr_of[addr[v]], esz];
            set self.len += 1;
            return Ok[i];
        };
    }

    // remove element i, keeping the order
    op remove_at[self: vector[T], i: i64] return[T] {
        @unsafe {
            if[outside[i, self.len]] {
                panic["vector index out of bounds"];
            };
            expr esz = sizeof(T) as i64;
            expr v   = deref[ptr_at[T][self.data + i * esz]];
            bytes::move[self.data + i * esz, self.data + (i + 1) * esz, (self.len - i - 1) * esz];
            set self.len -= 1;
            return v;
        };
    }

    // remove element i by moving the last one into its place (O(1), reorders)
    op swap_remove[self: vector[T], i: i64] return[T] {
        @unsafe {
            if[outside[i, self.len]] {
                panic["vector index out of bounds"];
            };
            expr esz = sizeof(T) as i64;
            expr v   = deref[ptr_at[T][self.data + i * esz]];
            set self.len -= 1;
            bytes::copy[self.data + i * esz, self.data + self.len * esz, esz];
            return v;
        };
    }

    // drop the elements, keep the memory
    op clear[self: vector[T]] {
        set self.len = 0;
    }

    // a read-only view of the elements (valid until the vector changes)
    // unsafe: returns or consumes a raw address/handle into the object's storage
    internal @unsafe op items[self: vector[T]] return[slice[T]] {
        return view[ptr_at[T][self.data], self.len];
    }

    // return the memory to the allocator; the vector is empty and reusable
    op deinit[self: vector[T]] {
        @unsafe {
            if[self.data != 0] {
                self.alloc.free_addr[self.data, self.cap * (sizeof(T) as i64), 16];
            };
            set self.data = 0;
            set self.len  = 0;
            set self.cap  = 0;
        };
    }
}

func vector_new[T][a: allocator::allocator] return[vector[T]] {
    return vector[T][alloc = a, data = 0, len = 0, cap = 0];
}

// the numbers of v in ascending order, NaNs last
func vector_sort[T: num][v: vector[T]] {
    @unsafe {
        if[v.len > 1] { sort::sort[T][view[ptr_at[T][v.data], v.len] as mut slice[T]]; };
    };
}

// The elements of v in the order less gives, see std::core::sort: less[a, b]
// says that a goes before b, and equal elements may change places. Not an op,
// which every kind of vector would be compiled with.
func vector_sort_by[T][v: vector[T], less: noescape closure[T, T] return[bool]] {
    @unsafe {
        if[v.len > 1] { sort::sort_by[T][view[ptr_at[T][v.data], v.len] as mut slice[T], less]; };
    };
}
