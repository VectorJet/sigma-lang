/*
 * std/collections/queue — a growable double-ended queue (libsig collections):
 * a circular buffer that doubles when full. push_back/pop_front make a FIFO
 * queue; push_front/pop_back make it a deque. All O(1) amortised.
 * Allocator-parameterised. For a fixed capacity with no allocation see ring.
 *
 *   use[queue_new from std::collections::queue];
 *   mut q = queue_new[i64][a];
 *   eval q.push_back[1];  q.pop_front[];  q.deinit[];
 */

mode[functional];

use[std::core::errors];
use[std::core::bytes];
use[std::alloc::allocator];
use[addr_of from std::core::memory];
use[ptr_at from std::core::memory];

store queue[T] {
    mut alloc: allocator::allocator;
    mut data:  i64;
    mut cap:   i64; // 0, or a power of two
    mut head:  i64; // index of the front element
    mut len:   i64;

    op count[self: queue[T]] return[i64] {
        return self.len;
    }

    op is_empty[self: queue[T]] return[bool] {
        return self.len == 0;
    }

    // the buffer index of logical element i
    op slot[self: queue[T], i: i64] return[i64] {
        return (self.head + i) & (self.cap - 1);
    }

    // room for at least n elements (the buffer is re-laid out from index 0)
    op reserve[self: queue[T], n: i64] return[i64!errors::CoreError] {
        @unsafe {
            if[n <= self.cap] {
                return Ok[self.cap];
            };
            mut ncap = self.cap * 2;
            if[ncap < 8] {
                set ncap = 8;
            };
            limit[ncap < n] {
                set ncap = ncap * 2;
            };
            expr esz = sizeof(T) as i64;
            match self.alloc.alloc_addr[ncap * esz, 16] {
                Ok[nd] => {
                    mut i: i64 = 0;
                    limit[i < self.len][i += 1] {
                        bytes::copy[nd + i * esz, self.data + self.slot[i] * esz, esz];
                    };
                    if[self.cap > 0] {
                        self.alloc.free_addr[self.data, self.cap * esz, 16];
                    };
                    set self.data = nd;
                    set self.cap  = ncap;
                    set self.head = 0;
                    return Ok[ncap];
                },
                Err[e] => {
                    return Err[errors::CoreError.OutOfMemory];
                },
            };
        };
    }

    op push_back[self: queue[T], v: T] return[i64!errors::CoreError] {
        @unsafe {
            self.reserve[self.len + 1]?;
            bytes::copy[self.data + self.slot[self.len] * (sizeof(T) as i64), addr_of[addr[v]], sizeof(T) as i64];
            set self.len += 1;
            return Ok[self.len];
        };
    }

    op push_front[self: queue[T], v: T] return[i64!errors::CoreError] {
        @unsafe {
            self.reserve[self.len + 1]?;
            set self.head = (self.head - 1) & (self.cap - 1);
            bytes::copy[self.data + self.head * (sizeof(T) as i64), addr_of[addr[v]], sizeof(T) as i64];
            set self.len += 1;
            return Ok[self.len];
        };
    }

    op pop_front[self: queue[T]] return[T] {
        @unsafe {
            if[self.len == 0] {
                panic["queue.pop_front of an empty queue"];
            };
            expr v        = deref[ptr_at[T][self.data + self.head * (sizeof(T) as i64)]];
            set self.head = (self.head + 1) & (self.cap - 1);
            set self.len -= 1;
            return v;
        };
    }

    op pop_back[self: queue[T]] return[T] {
        @unsafe {
            if[self.len == 0] {
                panic["queue.pop_back of an empty queue"];
            };
            set self.len -= 1;
            return deref[ptr_at[T][self.data + self.slot[self.len] * (sizeof(T) as i64)]];
        };
    }

    op front[self: queue[T]] return[T] {
        @unsafe {
            if[self.len == 0] {
                panic["queue.front of an empty queue"];
            };
            return deref[ptr_at[T][self.data + self.head * (sizeof(T) as i64)]];
        };
    }

    op back[self: queue[T]] return[T] {
        @unsafe {
            if[self.len == 0] {
                panic["queue.back of an empty queue"];
            };
            return deref[ptr_at[T][self.data + self.slot[self.len - 1] * (sizeof(T) as i64)]];
        };
    }

    // element i from the front (0 = front)
    op get[self: queue[T], i: i64] return[T] {
        @unsafe {
            if[i < 0 || i >= self.len] {
                panic["queue index out of bounds"];
            };
            return deref[ptr_at[T][self.data + self.slot[i] * (sizeof(T) as i64)]];
        };
    }

    op clear[self: queue[T]] {
        set self.head = 0;
        set self.len  = 0;
    }

    op deinit[self: queue[T]] {
        @unsafe {
            if[self.cap > 0] {
                self.alloc.free_addr[self.data, self.cap * (sizeof(T) as i64), 16];
            };
            set self.data = 0;
            set self.cap  = 0;
            set self.head = 0;
            set self.len  = 0;
        };
    }
}

func queue_new[T][a: allocator::allocator] return[queue[T]] {
    return queue[T][alloc = a, data = 0, cap = 0, head = 0, len = 0];
}
