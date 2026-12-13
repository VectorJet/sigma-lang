/*
 * std/io/threaded — the threaded concurrency runtime (libsig io): every
 * launched unit gets its own native thread, started on its frame (see
 * io/concurrency). On a target without threads (interface::has_threads[] false)
 * reserve returns 0, so async runs inline and concurrent fails.
 *
 *   mut rt = threaded::threaded_new[];
 *   expr fu = concurrency::async[i64][addr[rt], closure[][] return[i64] { return 6 * 7; }];
 *   expr v = concurrency::await[i64][addr[rt], fu];
 *
 * The runtime value must stay put while units run. Launched frames are kept
 * on a list so cancel_requested can find the calling thread's frame by its
 * thread id (the kernel's word at the frame's start).
 */

mode[functional];

use[std::platform::concurrency::interface];
use[std::io::concurrency];
use[std::sync::atomic];
use[std::sync::mutex];
use[std::io::fd];
use[std::platform::syscall::calls];

const THREAD_FRAME: i64 = interface::STACK_SIZE;

// how long a launched unit blocks at a time before it re-checks its cancel flag
const SLICE_NS: i64 = 20000000;
const POLLIN: i64   = 1;
const POLLOUT: i64  = 4;

store[concurrency::runtime] threaded {
    mut lock: i64; // a mutex word
    mut live: i64; // launched frames, linked through F_NEXT / F_PREV

    isolated op reserve[self: threaded, size: i64] return[i64] {
        if[!interface::has_threads[]] {
            return 0;
        };
        @unsafe {
            return concurrency::frame_new[THREAD_FRAME, size];
        };
    }

    isolated op slot[self: threaded, fr: i64] return[i64] {
        return fr + concurrency::FRAME_HEAD;
    }

    isolated op launch[self: threaded, fr: i64, code: rawptr, env: rawptr] return[bool] {
        @unsafe {
            expr lk = bitcast[addr[self.lock], i64];
            mutex::lock_at[lk];
            concurrency::frame_set[fr, concurrency::F_NEXT, self.live];
            concurrency::frame_set[fr, concurrency::F_PREV, 0];
            if[self.live != 0] {
                concurrency::frame_set[self.live, concurrency::F_PREV, fr];
            };
            set self.live = fr;
            concurrency::frame_set[fr, concurrency::F_STATE, 1];
            mutex::unlock_at[lk];
            expr tid = interface::thread_start[fr, THREAD_FRAME, interface::entry[code = code, env = env]];
            if[tid < 0] {
                self.unlink[fr];
                return false;
            };
            return true;
        };
    }

    isolated op await[self: threaded, fr: i64] {
        @unsafe {
            interface::thread_wait_exit[fr];
        };
    }

    isolated op request_cancel[self: threaded, fr: i64] {
        @unsafe {
            atomic::store64[fr + concurrency::F_CANCEL, 1];
            // a parked unit re-checks its flag when woken (it also re-checks
            // every SLICE_NS, should this wake land before it parks)
            expr a = atomic::load64[fr + concurrency::F_WADDR];
            if[a != 0] {
                interface::unpark[a, 2147483647];
            };
        };
    }

    isolated op release[self: threaded, fr: i64] {
        @unsafe {
            self.unlink[fr];
            concurrency::frame_free[fr, THREAD_FRAME];
        };
    }

    isolated op cancel_requested[self: threaded] return[bool] {
        expr me   = interface::thread_self[];
        mut found = false;
        @unsafe {
            expr lk = bitcast[addr[self.lock], i64];
            mutex::lock_at[lk];
            mut f = self.live;
            limit[f != 0] {
                if[atomic::load32[f] == me] {
                    set found = atomic::load64[f + concurrency::F_CANCEL] != 0;
                    break;
                };
                set f = concurrency::frame_word[f, concurrency::F_NEXT];
            };
            mutex::unlock_at[lk];
        };
        return found;
    }

    isolated op yield_now[self: threaded] {
        interface::yield_now[];
    }

    // each unit has its own thread, so blocking calls are right here; a
    // launched unit waits in slices so that a cancel request can stop it
    isolated op read[self: threaded, d: i64, buf: i64, len: i64] return[i64] {
        if[!self.wait_fd[d, POLLIN]] {
            return 0 - concurrency::ECANCELED;
        };
        @unsafe {
            return fd::read_addr[d, bitcast[buf, ptr[u8]], len];
        };
    }

    isolated op write[self: threaded, d: i64, buf: i64, len: i64] return[i64] {
        if[!self.wait_fd[d, POLLOUT]] {
            return 0 - concurrency::ECANCELED;
        };
        @unsafe {
            return fd::write_addr[d, bitcast[buf, ptr[u8]], len];
        };
    }

    isolated op sleep[self: threaded, ns: i64] {
        expr fr = self.my_frame[];
        if[fr == 0] {
            sleep_ns[ns];
            return;
        };
        expr until = interface::now_ns[] + ns;
        limit {
            @unsafe {
                if[atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                    return;
                };
            };
            expr left = until - interface::now_ns[];
            if[left <= 0] {
                return;
            };
            if[left > SLICE_NS] {
                sleep_ns[SLICE_NS];
            } else {
                sleep_ns[left];
            };
        };
    }

    isolated op park[self: threaded, a: i64, v: i64, deadline: i64, cancelable: bool] return[i64] {
        mut fr: i64 = 0;
        if[cancelable] {
            set fr = self.my_frame[];
        };
        @unsafe {
            limit {
                if[fr != 0 && atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                    return concurrency::PARK_CANCELED;
                };
                if[atomic::load32[a] != (v & 4294967295)] {
                    return concurrency::PARK_WOKEN;
                };
                expr now = interface::now_ns[];
                if[deadline != 0 && now >= deadline] {
                    return concurrency::PARK_TIMEOUT;
                };
                mut until = deadline;
                if[fr != 0 && (until == 0 || until > now + SLICE_NS)] {
                    set until = now + SLICE_NS;
                };
                if[fr != 0] {
                    atomic::store64[fr + concurrency::F_WADDR, a];
                };
                expr woke = interface::park_until[a, v & 4294967295, until];
                if[fr != 0] {
                    atomic::store64[fr + concurrency::F_WADDR, 0];
                };
                // woken (or the word changed): done; a slice ran out: re-check
                if[woke] {
                    return concurrency::PARK_WOKEN;
                };
            };
        };
        return concurrency::PARK_WOKEN;
    }

    isolated op unpark[self: threaded, a: i64, n: i64] {
        @unsafe {
            interface::unpark[a, n];
        };
    }

    isolated op await_until[self: threaded, fr: i64, deadline: i64] return[bool] {
        @unsafe {
            limit {
                expr w = atomic::load32[fr];
                if[w == 0] {
                    return true;
                };
                if[interface::now_ns[] >= deadline] {
                    return false;
                };
                interface::park_until[fr, w, deadline];
            };
        };
        return true;
    }

    // the calling thread's launched frame, or 0 outside every unit
    isolated op my_frame[self: threaded] return[i64] {
        expr me        = interface::thread_self[];
        mut found: i64 = 0;
        @unsafe {
            expr lk = bitcast[addr[self.lock], i64];
            mutex::lock_at[lk];
            mut f = self.live;
            limit[f != 0] {
                if[atomic::load32[f] == me] {
                    set found = f;
                    break;
                };
                set f = concurrency::frame_word[f, concurrency::F_NEXT];
            };
            mutex::unlock_at[lk];
        };
        return found;
    }

    // wait until d is ready for ev: false when the calling unit was asked to
    // cancel first (outside a unit, true at once: the call itself blocks)
    isolated op wait_fd[self: threaded, d: i64, ev: i64] return[bool] {
        expr fr = self.my_frame[];
        if[fr == 0] {
            return true;
        };
        limit {
            @unsafe {
                if[atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                    return false;
                };
            };
            if[poll_fd[d, ev, SLICE_NS / 1000000]] {
                return true;
            };
        };
        return true;
    }

    // Deadline-aware readiness wait. Worker threads poll in short slices so
    // cooperative cancellation remains observable without an extra fd.
    isolated op wait_fd_until[self: threaded, d: i64, ev: i64, deadline: i64] return[i64] {
        expr fr = self.my_frame[];
        if[deadline == 0] {
            if[interface::freestanding[]] { return concurrency::FD_READY; };
            if[fr == 0] {
                limit {
                    if[poll_fd_blocking[d, ev]] { return concurrency::FD_READY; };
                };
            };
            if[self.wait_fd[d, ev]] {
                if[fr != 0] {
                    @unsafe {
                        if[atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                            return concurrency::FD_CANCELED;
                        };
                    };
                };
                return concurrency::FD_READY;
            };
            return concurrency::FD_CANCELED;
        };
        limit {
            if[fr != 0] {
                @unsafe {
                    if[atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                        return concurrency::FD_CANCELED;
                    };
                };
            };
            expr left = deadline - interface::now_ns[];
            if[left <= 0] { return concurrency::FD_TIMEOUT; };
            mut ms = (left + 999999) / 1000000;
            if[fr != 0 && ms > (SLICE_NS / 1000000)] {
                set ms = SLICE_NS / 1000000;
            };
            if[ms < 1] { set ms = 1; };
            if[poll_fd[d, ev, ms]] {
                if[fr != 0] {
                    @unsafe {
                        if[atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                            return concurrency::FD_CANCELED;
                        };
                    };
                };
                if[interface::now_ns[] >= deadline] { return concurrency::FD_TIMEOUT; };
                return concurrency::FD_READY;
            };
        };
    }

    // take fr off the live list (no-op when it is not on it)
    isolated op unlink[self: threaded, fr: i64] {
        @unsafe {
            expr lk = bitcast[addr[self.lock], i64];
            mutex::lock_at[lk];
            if[concurrency::frame_word[fr, concurrency::F_STATE] == 1] {
                expr nx = concurrency::frame_word[fr, concurrency::F_NEXT];
                expr pv = concurrency::frame_word[fr, concurrency::F_PREV];
                if[pv == 0] {
                    set self.live = nx;
                } else {
                    concurrency::frame_set[pv, concurrency::F_NEXT, nx];
                };
                if[nx != 0] {
                    concurrency::frame_set[nx, concurrency::F_PREV, pv];
                };
                concurrency::frame_set[fr, concurrency::F_STATE, 0];
            };
            mutex::unlock_at[lk];
        };
    }
}

func threaded_new[] return[threaded] {
    return threaded[lock = 0, live = 0];
}

// sleep the calling thread for ns nanoseconds (restarting after signals)
isolated func sleep_ns[ns: i64] {
    if[ns <= 0] {
        return;
    };
    if[interface::freestanding[]] {
        // no kernel to sleep in: watch the clock
        expr until = interface::now_ns[] + ns;
        limit[interface::now_ns[] < until] {};
        return;
    };
    @unsafe {
        mut ts: array[i64, 2];
        set ts[0] = ns / 1000000000;
        set ts[1] = ns % 1000000000;
        expr p    = bitcast[addr[ts[0]], i64];
        limit[calls::sys_nanosleep[p, p] == 0 - 4] {};
    };
}

// whether fd is ready for ev within ms milliseconds (errors count as ready:
// the read or write that follows reports them)
isolated func poll_fd[fd: i64, ev: i64, ms: i64] return[bool] {
    @unsafe {
        mut p: array[i32, 2];
        set p[0] = fd as i32;
        set p[1] = ev as i32;
        mut ts: array[i64, 2];
        set ts[0] = ms / 1000;
        set ts[1] = (ms % 1000) * 1000000;
        expr r    = calls::sys_ppoll[bitcast[addr[p[0]], i64], 1, bitcast[addr[ts[0]], i64], 0, 8];
        return r != 0;
    };
}

// Infinite readiness wait for callers outside a launched threaded unit.
isolated func poll_fd_blocking[fd: i64, ev: i64] return[bool] {
    if[interface::freestanding[]] { return true; };
    @unsafe {
        mut p: array[i32, 2];
        set p[0] = fd as i32;
        set p[1] = ev as i32;
        expr r   = calls::sys_ppoll[bitcast[addr[p[0]], i64], 1, 0, 0, 8];
        return r > 0;
    };
}
