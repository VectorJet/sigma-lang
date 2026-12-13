/*
 * std/io/sync — synchronisation that suspends the calling unit through a
 * concurrency runtime instead of blocking its thread (libsig io), after
 * Zig 0.16's Io.Mutex / Io.Condition / Io.Queue. On io::tasks and io::pool a
 * task waiting for a lock, a permit or a message is parked and its thread
 * runs other tasks; on io::threaded the thread itself sleeps (a futex). The
 * same code runs on every runtime.
 *
 *   mutex        lock / unlock / try_lock (lock_cancelable: give up on cancel)
 *   condition    wait / signal / broadcast, with a mutex (wait_until: deadline)
 *   semaphore    acquire / release / try_acquire (permits)
 *   channel[T]   a bounded multi-producer multi-consumer queue: send / recv /
 *                close; recv reports Closed or Canceled
 *
 * Every wait takes the runtime the calling unit runs on. The values must stay
 * put while units use them (share their address, as with std::sync); none
 * of them allocates except channel's buffer.
 *
 * Each is built on the runtime's futex (park / unpark on a 32-bit word): the
 * words come first in every store, so their address is the store's address.
 */

mode[functional];

use[std::io::concurrency];
use[std::core::errors];
use[std::core::bytes];
use[std::alloc::allocator];
use[std::sync::atomic];

errset ChannelError {
    Closed,   // no more elements will come (recv) or be taken (send)
    Canceled, // the waiting unit was asked to cancel
    Timeout,  // the deadline passed first
}

/*
 * ---- mutex ------------------------------------------------------------------------------------------------
 *
 * state: 0 unlocked, 1 locked, 2 locked and someone may be parked (Drepper's
 * three-state futex mutex)
 */

store mutex {
    mut state: i32;
    mut pad:   i32;

    isolated op lock[self: noescape ptr[mutex], rt: noescape concurrency::runtime] {
        @unsafe {
            expr a = bitcast[self, i64];
            if[atomic::cas32[a, 0, 1] == 0] {
                return;
            };
            limit[atomic::exchange32[a, 2] != 0] {
                rt.park[a, 2, 0, false];
            };
        };
    }

    // lock, unless the calling unit is asked to cancel first: whether it locked
    isolated op lock_cancelable[self: noescape ptr[mutex], rt: noescape concurrency::runtime] return[bool] {
        @unsafe {
            expr a = bitcast[self, i64];
            if[atomic::cas32[a, 0, 1] == 0] {
                return true;
            };
            limit[atomic::exchange32[a, 2] != 0] {
                if[rt.park[a, 2, 0, true] == concurrency::PARK_CANCELED] {
                    return false;
                };
            };
            return true;
        };
    }

    isolated op try_lock[self: noescape ptr[mutex]] return[bool] {
        @unsafe {
            return atomic::cas32[bitcast[self, i64], 0, 1] == 0;
        };
    }

    isolated op unlock[self: noescape ptr[mutex], rt: noescape concurrency::runtime] {
        @unsafe {
            expr a = bitcast[self, i64];
            if[atomic::exchange32[a, 0] == 2] {
                rt.unpark[a, 1];
            };
        };
    }
}

isolated func mutex_new[] return[mutex] {
    return mutex[state = 0, pad = 0];
}

/*
 * ---- condition --------------------------------------------------------------------------------------------
 *
 * seq: bumped by every signal / broadcast; a waiter parks on the value it saw
 * before it let the mutex go, so a wake between unlock and park is not lost
 */

store condition {
    mut seq:     i32;
    mut waiters: i32;

    // let m go, wait for a signal, take m again (wake-ups may be spurious:
    // re-check the condition in a loop)
    isolated op wait[self: noescape ptr[condition], rt: noescape concurrency::runtime, m: noescape ptr[mutex]] {
        self.wait_until[rt, m, 0, false];
    }

    // wait with a deadline (monotonic ns, 0 = none) and, when cancelable, give
    // up on a cancel request; the mutex is held again on return either way.
    // PARK_WOKEN, PARK_TIMEOUT or PARK_CANCELED
    isolated op wait_until[
        self: noescape ptr[condition],
        rt: noescape concurrency::runtime,
        m: noescape ptr[mutex],
        deadline: i64,
        cancelable: bool,
    ] return[i64] {
        @unsafe {
            expr a    = bitcast[self, i64];
            expr seen = atomic::load32[a];
            atomic::fetch_add32[a + 4, 1];
            m.unlock[rt];
            expr r = rt.park[a, seen, deadline, cancelable];
            atomic::fetch_add32[a + 4, 0 - 1];
            m.lock[rt];
            return r;
        };
    }

    isolated op signal[self: noescape ptr[condition], rt: noescape concurrency::runtime] {
        @unsafe {
            expr a = bitcast[self, i64];
            atomic::fetch_add32[a, 1];
            if[atomic::load32[a + 4] != 0] {
                rt.unpark[a, 1];
            };
        };
    }

    isolated op broadcast[self: noescape ptr[condition], rt: noescape concurrency::runtime] {
        @unsafe {
            expr a = bitcast[self, i64];
            atomic::fetch_add32[a, 1];
            if[atomic::load32[a + 4] != 0] {
                rt.unpark[a, 2147483647];
            };
        };
    }
}

isolated func condition_new[] return[condition] {
    return condition[seq = 0, waiters = 0];
}

// ---- semaphore --------------------------------------------------------------------------------------------

store semaphore {
    mut permits: i32;
    mut waiters: i32;

    // take a permit, waiting while there is none
    isolated op acquire[self: noescape ptr[semaphore], rt: noescape concurrency::runtime] {
        self.acquire_until[rt, 0, false];
    }

    // take a permit, waiting until the deadline (monotonic ns, 0 = none) or,
    // when cancelable, a cancel request: PARK_WOKEN when one was taken
    isolated op acquire_until[
        self: noescape ptr[semaphore],
        rt: noescape concurrency::runtime,
        deadline: i64,
        cancelable: bool,
    ] return[i64] {
        @unsafe {
            expr a = bitcast[self, i64];
            limit {
                expr c = atomic::load32[a];
                if[c > 0] {
                    if[atomic::cas32[a, c, c - 1] == c] {
                        return concurrency::PARK_WOKEN;
                    };
                    continue;
                };
                atomic::fetch_add32[a + 4, 1];
                expr r = rt.park[a, 0, deadline, cancelable];
                atomic::fetch_add32[a + 4, 0 - 1];
                if[r != concurrency::PARK_WOKEN] {
                    return r;
                };
            };
        };
        return concurrency::PARK_WOKEN;
    }

    isolated op try_acquire[self: noescape ptr[semaphore]] return[bool] {
        @unsafe {
            expr a = bitcast[self, i64];
            limit {
                expr c = atomic::load32[a];
                if[c <= 0] {
                    return false;
                };
                if[atomic::cas32[a, c, c - 1] == c] {
                    return true;
                };
            };
        };
        return false;
    }

    isolated op release[self: noescape ptr[semaphore], rt: noescape concurrency::runtime] {
        @unsafe {
            expr a = bitcast[self, i64];
            atomic::fetch_add32[a, 1];
            if[atomic::load32[a + 4] != 0] {
                rt.unpark[a, 1];
            };
        };
    }

    isolated op available[self: noescape ptr[semaphore]] return[i64] {
        @unsafe {
            return atomic::load32[bitcast[self, i64]];
        };
    }
}

isolated func semaphore_new[permits: i64] return[semaphore] {
    return semaphore[permits = permits as i32, waiters = 0];
}

/*
 * ---- channel ----------------------------------------------------------------------------------------------
 *
 * A ring buffer under a mutex, with a condition for "not empty" and one for
 * "not full" (as std::sync::channel, but suspending units, not threads).
 * Elements are copied bytewise.
 */

store channel[T] {
    mut mu:        mutex;
    mut not_empty: condition;
    mut not_full:  condition;
    mut closed:    i64;
    mut buf:       i64;
    mut cap:       i64;
    mut head:      i64;
    mut len:       i64;
    mut alloc:     allocator::allocator;

    // wait for room, then enqueue v: Err[Closed] once the channel is closed,
    // Err[Canceled] when the calling unit is asked to cancel while it waits
    isolated op send[
        self: noescape ptr[channel[T]],
        rt: noescape concurrency::runtime,
        v: T,
    ] return[bool!ChannelError] {
        return self.send_until[rt, v, 0];
    }

    // send, giving up at the deadline (monotonic ns, 0 = none) with Err[Timeout]
    isolated op send_until[
        self: noescape ptr[channel[T]],
        rt: noescape concurrency::runtime,
        v: T,
        deadline: i64,
    ] return[bool!ChannelError] {
        @unsafe {
            expr mu = addr[self.mu];
            mu.lock[rt];
            limit[self.len == self.cap && self.closed == 0] {
                expr r = addr[self.not_full].wait_until[rt, mu, deadline, true];
                if[r == concurrency::PARK_CANCELED] {
                    mu.unlock[rt];
                    return Err[ChannelError.Canceled];
                };
                if[r == concurrency::PARK_TIMEOUT && self.len == self.cap] {
                    mu.unlock[rt];
                    return Err[ChannelError.Timeout];
                };
            };
            if[self.closed != 0] {
                mu.unlock[rt];
                return Err[ChannelError.Closed];
            };
            expr esz = sizeof(T) as i64;
            mut at   = self.head + self.len;
            if[at >= self.cap] {
                set at -= self.cap;
            };
            bytes::copy[self.buf + at * esz, bitcast[addr[v], i64], esz];
            set self.len += 1;
            addr[self.not_empty].signal[rt];
            mu.unlock[rt];
            return Ok[true];
        };
    }

    // enqueue v if there is room right now
    isolated op try_send[self: noescape ptr[channel[T]], rt: noescape concurrency::runtime, v: T] return[bool] {
        @unsafe {
            expr mu = addr[self.mu];
            mu.lock[rt];
            if[self.len == self.cap || self.closed != 0] {
                mu.unlock[rt];
                return false;
            };
            expr esz = sizeof(T) as i64;
            mut at   = self.head + self.len;
            if[at >= self.cap] {
                set at -= self.cap;
            };
            bytes::copy[self.buf + at * esz, bitcast[addr[v], i64], esz];
            set self.len += 1;
            addr[self.not_empty].signal[rt];
            mu.unlock[rt];
            return true;
        };
    }

    // wait for an element and take it: Err[Closed] once the channel is
    // closed and drained, Err[Canceled] on a cancel request while waiting
    isolated op recv[self: noescape ptr[channel[T]], rt: noescape concurrency::runtime] return[T!ChannelError] {
        return self.recv_until[rt, 0];
    }

    // recv, giving up at the deadline (monotonic ns, 0 = none) with Err[Timeout]
    isolated op recv_until[
        self: noescape ptr[channel[T]],
        rt: noescape concurrency::runtime,
        deadline: i64,
    ] return[T!ChannelError] {
        @unsafe {
            expr mu = addr[self.mu];
            mu.lock[rt];
            limit[self.len == 0 && self.closed == 0] {
                expr r = addr[self.not_empty].wait_until[rt, mu, deadline, true];
                if[r == concurrency::PARK_CANCELED] {
                    mu.unlock[rt];
                    return Err[ChannelError.Canceled];
                };
                if[r == concurrency::PARK_TIMEOUT && self.len == 0] {
                    mu.unlock[rt];
                    return Err[ChannelError.Timeout];
                };
            };
            if[self.len == 0] {
                mu.unlock[rt];
                return Err[ChannelError.Closed];
            };
            mut out: T;
            expr esz = sizeof(T) as i64;
            bytes::copy[bitcast[addr[out], i64], self.buf + self.head * esz, esz];
            set self.head += 1;
            if[self.head == self.cap] {
                set self.head = 0;
            };
            set self.len -= 1;
            addr[self.not_full].signal[rt];
            mu.unlock[rt];
            return Ok[out];
        };
    }

    // no more sends; wakes every unit waiting to send or receive
    isolated op close[self: noescape ptr[channel[T]], rt: noescape concurrency::runtime] {
        @unsafe {
            expr mu = addr[self.mu];
            mu.lock[rt];
            set self.closed = 1;
            addr[self.not_empty].broadcast[rt];
            addr[self.not_full].broadcast[rt];
            mu.unlock[rt];
        };
    }

    isolated op count[self: noescape ptr[channel[T]], rt: noescape concurrency::runtime] return[i64] {
        @unsafe {
            expr mu = addr[self.mu];
            mu.lock[rt];
            expr n = self.len;
            mu.unlock[rt];
            return n;
        };
    }

    // free the buffer (no unit may be using the channel any more)
    op deinit[self: noescape ptr[channel[T]]] {
        @unsafe {
            if[self.buf != 0] {
                self.alloc.free_addr[self.buf, self.cap * (sizeof(T) as i64), 16];
            };
            set self.buf = 0;
            set self.len = 0;
        };
    }
}

// a channel holding up to cap elements, its buffer from a
isolated func channel_new[T][a: allocator::allocator, cap: i64] return[channel[T]!errors::CoreError] {
    if[cap <= 0] {
        return Err[errors::CoreError.InvalidArgument];
    };
    match a.alloc_addr[cap * (sizeof(T) as i64), 16] {
        Ok[p] => {
            return Ok[channel[T][
                mu = mutex_new[],
                not_empty = condition_new[],
                not_full = condition_new[],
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
