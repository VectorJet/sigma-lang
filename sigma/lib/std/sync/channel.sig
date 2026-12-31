/*
 * std/sync/channel — a bounded multi-producer multi-consumer channel
 * (libsig sync), generic over the element type: a ring buffer guarded by a
 * mutex, with one condition variable for "not empty" and one for "not full".
 * send blocks while the channel is full, recv while it is empty; close wakes
 * everyone, after which send fails and recv drains what is left, then fails.
 *
 * channel_new is internal: code outside std uses std::sync::shared's Chan[T].
 *
 *   match channel_new[i64][a, 16] { Ok[ch] => ..., Err[e] => ... };
 *   share bitcast[addr[ch], i64]; in a thread:
 *       expr c = bitcast[ca, ptr[channel[i64]]];  c.send[7];  c.recv_into[dst];
 *
 * Elements are copied bytewise. The channel value must stay put while
 * threads use it; call deinit after they have finished. Everything but
 * creation and deinit is `isolated`, so spawned closures may call it.
 *
 * Layout note: the four futex words come first, at offsets 0, 4, 8 and 12.
 */

mode[functional];

use[std::core::errors];
use[std::core::bytes];
use[std::alloc::allocator];
use[std::sync::atomic];
use[std::sync::mutex];

store channel[T] {
    mut mu:        atomic::atomic_u32; // the mutex word
    mut not_empty: atomic::atomic_u32; // condvar sequence
    mut not_full:  atomic::atomic_u32; // condvar sequence
    mut closed:    i32;                // offset 12
    mut buf:       i64;
    mut cap:       i64;
    mut head:      i64;
    mut len:       i64;
    mut alloc:     allocator::allocator;

    // block until there is room, then enqueue v; false when the channel is closed
    isolated op send[self: noescape ptr[channel[T]], v: T] return[bool] {
        @unsafe {
            mutex::lock_word[addr[self.mu]];
            limit[self.len == self.cap && self.closed == 0] {
                mutex::cond_wait[addr[self.not_full], addr[self.mu]];
            };
            if[self.closed != 0] {
                mutex::unlock_word[addr[self.mu]];
                return false;
            };
            expr esz = sizeof(T) as i64;
            mut at   = self.head + self.len;
            if[at >= self.cap] {
                set at -= self.cap;
            };
            bytes::copy[self.buf + at * esz, bitcast[addr[v], i64], esz];
            set self.len += 1;
            mutex::signal_word[addr[self.not_empty]];
            mutex::unlock_word[addr[self.mu]];
            return true;
        };
    }

    // enqueue v if there is room right now
    isolated op try_send[self: noescape ptr[channel[T]], v: T] return[bool] {
        @unsafe {
            mutex::lock_word[addr[self.mu]];
            if[self.len == self.cap || self.closed != 0] {
                mutex::unlock_word[addr[self.mu]];
                return false;
            };
            expr esz = sizeof(T) as i64;
            mut at   = self.head + self.len;
            if[at >= self.cap] {
                set at -= self.cap;
            };
            bytes::copy[self.buf + at * esz, bitcast[addr[v], i64], esz];
            set self.len += 1;
            mutex::signal_word[addr[self.not_empty]];
            mutex::unlock_word[addr[self.mu]];
            return true;
        };
    }

    // block until an element arrives, copy it to the address dst; false once
    // the channel is closed and empty
    // unsafe: integer address parameter 'dst' has no typed provenance
    internal isolated @unsafe op recv_into[self: noescape ptr[channel[T]], dst: i64] return[bool] {
        mutex::lock_word[addr[self.mu]];
        limit[self.len == 0 && self.closed == 0] {
            mutex::cond_wait[addr[self.not_empty], addr[self.mu]];
        };
        if[self.len == 0] {
            mutex::unlock_word[addr[self.mu]];
            return false;
        };
        expr esz = sizeof(T) as i64;
        bytes::copy[dst, self.buf + self.head * esz, esz];
        set self.head += 1;
        if[self.head == self.cap] {
            set self.head = 0;
        };
        set self.len -= 1;
        mutex::signal_word[addr[self.not_full]];
        mutex::unlock_word[addr[self.mu]];
        return true;
    }

    // dequeue into dst if an element is waiting right now
    // unsafe: integer address parameter 'dst' has no typed provenance
    internal isolated @unsafe op try_recv_into[self: noescape ptr[channel[T]], dst: i64] return[bool] {
        mutex::lock_word[addr[self.mu]];
        if[self.len == 0] {
            mutex::unlock_word[addr[self.mu]];
            return false;
        };
        expr esz = sizeof(T) as i64;
        bytes::copy[dst, self.buf + self.head * esz, esz];
        set self.head += 1;
        if[self.head == self.cap] {
            set self.head = 0;
        };
        set self.len -= 1;
        mutex::signal_word[addr[self.not_full]];
        mutex::unlock_word[addr[self.mu]];
        return true;
    }

    // no more sends; wakes every blocked sender and receiver
    isolated op close[self: noescape ptr[channel[T]]] {
        @unsafe {
            mutex::lock_word[addr[self.mu]];
            set self.closed = 1;
            mutex::broadcast_word[addr[self.not_empty]];
            mutex::broadcast_word[addr[self.not_full]];
            mutex::unlock_word[addr[self.mu]];
        };
    }

    isolated op count[self: noescape ptr[channel[T]]] return[i64] {
        @unsafe {
            mutex::lock_word[addr[self.mu]];
            expr n = self.len;
            mutex::unlock_word[addr[self.mu]];
            return n;
        };
    }

    isolated op is_closed[self: noescape ptr[channel[T]]] return[bool] {
        @unsafe {
            mutex::lock_word[addr[self.mu]];
            expr c = self.closed != 0;
            mutex::unlock_word[addr[self.mu]];
            return c;
        };
    }

    // free the buffer (no thread may be using the channel)
    // unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
    internal isolated @unsafe op deinit[self: noescape ptr[channel[T]]] {
        if[self.buf != 0] {
            self.alloc.free_addr[self.buf, self.cap * (sizeof(T) as i64), 16];
        };
        set self.buf = 0;
        set self.len = 0;
    }
}

// a channel holding up to cap elements, its buffer from a
// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func channel_new[T][a: allocator::allocator, cap: i64] return[channel[T]!errors::CoreError] {
    if[cap <= 0] {
        return Err[errors::CoreError.InvalidArgument];
    };
    match a.alloc_addr[cap * (sizeof(T) as i64), 16] {
        Ok[p] => {
            return Ok[channel[T][
                mu = atomic::atomic_u32_new[0],
                not_empty = atomic::atomic_u32_new[0],
                not_full = atomic::atomic_u32_new[0],
                closed = 0,
                buf = p,
                cap = cap,
                head = 0,
                len = 0,
                alloc = a,
            ]];
        },
        Err[e] => {
            return Err[errors::CoreError.OutOfMemory];
        },
    };
}
