/*
 * std/collections/ring — a fixed-capacity ring buffer (libsig collections)
 * over memory the caller supplies: no allocator, no growth, so it works in
 * freestanding code and interrupt-style producers. push fails when full;
 * push_overwrite drops the oldest element instead (a sliding window / log).
 *
 *   mut r = ring_new[i64][buf, 64];     // buf: address of 64 * sizeof(i64) bytes
 *   eval r.push[1];  r.pop[];
 *
 * Capacity is any positive element count; indices wrap by comparison, not
 * by mask. Not thread-safe.
 */

mode[functional];

use[std::core::bytes];
use[addr_of from std::core::memory];
use[ptr_at from std::core::memory];

store ring[T] {
    mut buf:  i64;
    mut cap:  i64;
    mut head: i64;
    mut len:  i64;

    op count[self: ring[T]] return[i64] {
        return self.len;
    }

    op capacity[self: ring[T]] return[i64] {
        return self.cap;
    }

    op is_empty[self: ring[T]] return[bool] {
        return self.len == 0;
    }

    op is_full[self: ring[T]] return[bool] {
        return self.len == self.cap;
    }

    // the buffer index of logical element i
    op slot[self: ring[T], i: i64] return[i64] {
        mut s = self.head + i;
        if[s >= self.cap] {
            set s -= self.cap;
        };
        return s;
    }

    // append at the back; false (and unchanged) when full
    op push[self: ring[T], v: T] return[bool] {
        @unsafe {
            if[self.len == self.cap] {
                return false;
            };
            bytes::copy[self.buf + self.slot[self.len] * (sizeof(T) as i64), addr_of[addr[v]], sizeof(T) as i64];
            set self.len += 1;
            return true;
        };
    }

    // append at the back, dropping the oldest element when full; true if one was dropped
    op push_overwrite[self: ring[T], v: T] return[bool] {
        @unsafe {
            if[self.len < self.cap] {
                self.push[v];
                return false;
            };
            bytes::copy[self.buf + self.head * (sizeof(T) as i64), addr_of[addr[v]], sizeof(T) as i64];
            set self.head += 1;
            if[self.head == self.cap] {
                set self.head = 0;
            };
            return true;
        };
    }

    // remove and return the oldest element; the ring must not be empty
    op pop[self: ring[T]] return[T] {
        @unsafe {
            if[self.len == 0] {
                panic["ring.pop of an empty ring"];
            };
            expr v = deref[ptr_at[T][self.buf + self.head * (sizeof(T) as i64)]];
            set self.head += 1;
            if[self.head == self.cap] {
                set self.head = 0;
            };
            set self.len -= 1;
            return v;
        };
    }

    op peek[self: ring[T]] return[T] {
        @unsafe {
            if[self.len == 0] {
                panic["ring.peek of an empty ring"];
            };
            return deref[ptr_at[T][self.buf + self.head * (sizeof(T) as i64)]];
        };
    }

    // element i from the oldest (0 = oldest)
    op get[self: ring[T], i: i64] return[T] {
        @unsafe {
            if[i < 0 || i >= self.len] {
                panic["ring index out of bounds"];
            };
            return deref[ptr_at[T][self.buf + self.slot[i] * (sizeof(T) as i64)]];
        };
    }

    op clear[self: ring[T]] {
        set self.head = 0;
        set self.len  = 0;
    }
}

// a ring over the cap * sizeof(T) bytes at buf
func ring_new[T][buf: i64, cap: i64] return[ring[T]] {
    return ring[T][buf = buf, cap = cap, head = 0, len = 0];
}
