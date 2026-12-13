/*
 * std/io/pool — the multi-worker task runtime (libsig io): stackful tasks
 * (as io/tasks) run by a fixed set of worker threads, so tasks run in
 * parallel. A task may resume on a different worker than it last ran on.
 *
 *   mut p = io::pool_new[4];
 *   expr fu = io::async[i64][addr[p], closure[][] return[i64] { return 6 * 7; }];
 *   expr v = io::await[i64][addr[p], fu];
 *   p.deinit[];
 *
 * Units are isolated closures (io::async / concurrent), as on io::threaded.
 * A task gives its worker up when it awaits an unfinished future, yields,
 * sleeps or waits for a descriptor; the worker then runs another ready task.
 * Code outside the pool that awaits a future sleeps until it is done.
 *
 * No task ever puts itself on a queue: it records what it is waiting for in
 * its worker (the action) and switches to the worker, which carries the
 * action out under the pool lock once the task's context is saved, so no
 * other worker can resume a task that has not finished switching away.
 *
 * Idle workers sleep on a futex word; one idle worker at a time polls the
 * descriptor and timer waiters (ppoll(2)), woken early through an eventfd
 * when work arrives. The pool's state lives in its own block, so the pool
 * value may be copied and moved; deinit stops the workers (after the ready
 * tasks have run) and frees everything.
 */

mode[functional];

use[std::platform::concurrency::interface];
use[std::platform::syscall::calls];
use[std::io::concurrency];
use[std::io::fd];
use[std::io::tasks];
use[std::io::threaded];
use[std::sync::atomic];
use[std::sync::mutex];

const POOL_FRAME: i64  = 65536;
const MAX_WORKERS: i64 = 64;

// the state block: words at these offsets, then the worker records
const P_LOCK: i64     = 0;  // mutex word
const P_HEAD: i64     = 8;  // ready queue (F_NEXT links)
const P_TAIL: i64     = 16;
const P_SEQ: i64      = 24; // bumped on every enqueue; idle workers park on it
const P_IDLE: i64     = 32; // workers parked on P_SEQ
const P_STOP: i64     = 40;
const P_NW: i64       = 48; // worker count
const P_WAITING: i64  = 56; // descriptor / timer waiters (F_NEXT links)
const P_POLLING: i64  = 64; // a worker is in ppoll
const P_EVFD: i64     = 72; // eventfd that interrupts the poller
const P_PFDS: i64     = 80; // the poller's pollfd array, and its capacity
const P_PCAP: i64     = 88;
const P_NWAIT: i64    = 96;
const P_FREE: i64     = 104; // released frames kept for reuse (F_NEXT links)
const P_NFREE: i64    = 112;
const FREE_KEEP: i64  = 64;
const P_PARKED: i64   = 120; // tasks in park (F_NEXT links)
const P_NTIMED: i64   = 128; // parked tasks with a deadline
const P_EPFD: i64     = 136; // the epoll instance descriptor waits register with (0 until first use)
const P_NEPOLL: i64   = 144; // tasks waiting through epoll (not on the wait list)
const P_ALLF: i64     = 152; // every frame the pool allocated: a block of addresses
const P_NALL: i64     = 160;
const P_CALL: i64     = 168; // its capacity
const P_WORKERS: i64  = 192; // MAX_WORKERS records of W_SIZE bytes
const STATE_SIZE: i64 = 192 + 64 * 96;

// a worker record
const W_SCHED: i64   = 0;  // the worker loop's saved context
const W_CURRENT: i64 = 8;  // the task it runs, 0 between tasks
const W_ACTION: i64  = 16; // what the task asked for when it switched away
const W_ARG: i64     = 24;
const W_TID: i64     = 32; // its thread id
const W_BLOCK: i64   = 40; // its thread's block
const W_STATE: i64   = 48; // the pool state's address
const W_ENV: i64     = 56; // its thread closure's environment
const W_LOCK: i64    = 64; // its own ready queue: a mutex word, head and tail
const W_HEAD: i64    = 72;
const W_TAIL: i64    = 80;
const W_SIZE: i64    = 96;

// how many times an outside awaiter checks a future (yielding between) before
// it sleeps on the futex: short units finish without a wake-up round trip
const SPIN: i64 = 64;

// a worker takes from the shared queue before its own every this many turns
const GLOBAL_EVERY: i64 = 31;

// actions
const A_NONE: i64  = 0;
const A_YIELD: i64 = 1;
const A_AWAIT: i64 = 2; // ARG: the frame awaited
const A_WAIT: i64  = 3; // fd / timer: in the frame's F_WFD / F_WEV / F_DEADLINE
const A_DONE: i64  = 4;
const A_PARK: i64  = 5; // the word and value in the frame's F_WADDR / F_WVAL

// frame states (F_STATE; its low 32 bits are a futex word for outside awaiters)
const T_NEW: i64     = 1;
const T_RUN: i64     = 2;
const T_DONE: i64    = 3;
const T_PARKED: i64  = 4; // on the parked list
const T_WAITING: i64 = 5; // on the descriptor / timer wait list
const T_EPOLL: i64   = 6; // waiting through epoll

// frame words of this runtime
const F_WAITER: i64 = 0; // the task awaiting this one; -1: a thread outside the pool
const F_WFD: i64    = 48;
const F_WEV: i64    = 40;

const POLLIN: i64        = 1;
const POLLOUT: i64       = 4;
const EINTR: i64         = 4;
const EFD_FLAGS: i64     = 526336; // EFD_CLOEXEC | EFD_NONBLOCK
const EPOLL_CLOEXEC: i64 = 524288;
const EPOLL_CTL_ADD: i64 = 1;
const EPOLL_CTL_DEL: i64 = 2;
const EPOLLONESHOT: i64  = 1073741824;

store[concurrency::runtime] pool {
    private st: i64;

    isolated op reserve[self: pool, size: i64] return[i64] {
        if[self.st == 0] {
            return 0;
        };
        @unsafe {
            expr st = self.st;
            mutex::lock_at[st + P_LOCK];
            expr fr = word[st + P_FREE];
            if[fr != 0 && size <= POOL_FRAME / 4] {
                set_word[st + P_FREE, concurrency::frame_word[fr, concurrency::F_NEXT]];
                set_word[st + P_NFREE, word[st + P_NFREE] - 1];
                mutex::unlock_at[st + P_LOCK];
                concurrency::frame_clear[fr];
                return fr;
            };
            mutex::unlock_at[st + P_LOCK];
            expr nf = concurrency::frame_new[POOL_FRAME, size];
            if[nf == 0] {
                return 0;
            };
            mutex::lock_at[st + P_LOCK];
            expr ok = track_add[st, nf];
            mutex::unlock_at[st + P_LOCK];
            if[!ok] {
                concurrency::frame_free[nf, POOL_FRAME];
                return 0;
            };
            return nf;
        };
    }

    isolated op slot[self: pool, fr: i64] return[i64] {
        return fr + concurrency::FRAME_HEAD;
    }

    isolated op launch[self: pool, fr: i64, code: rawptr, env: rawptr] return[bool] {
        @unsafe {
            concurrency::frame_set[fr, concurrency::F_CODE, bitcast[code, i64]];
            concurrency::frame_set[fr, concurrency::F_ENV, bitcast[env, i64]];
            concurrency::frame_set[fr, concurrency::F_STATE, T_NEW];
            concurrency::frame_set[fr, F_WAITER, 0];
            concurrency::task_state_clear[fr, POOL_FRAME];
            expr s = self.st;
            expr w = worker_of[s];
            if[w != 0] {
                // a task launching a task: its worker's own queue
                enqueue_local[s, w, fr];
                return true;
            };
            mutex::lock_at[s + P_LOCK];
            enqueue_locked[s, fr];
            mutex::unlock_at[s + P_LOCK];
            return true;
        };
    }

    isolated op await[self: pool, fr: i64] {
        @unsafe {
            expr s = self.st;
            expr w = worker_of[s];
            if[w != 0] {
                // a task: the worker parks it on fr (or requeues it at once
                // when fr is already done)
                if[atomic::load64[fr + concurrency::F_STATE] != T_DONE] {
                    switch_out[w, A_AWAIT, fr];
                };
                return;
            };
            mutex::lock_at[s + P_LOCK];
            if[concurrency::frame_word[fr, concurrency::F_STATE] != T_DONE] {
                concurrency::frame_set[fr, F_WAITER, 0 - 1];
            };
            mutex::unlock_at[s + P_LOCK];
            mut spins: i64 = 0;
            limit {
                expr v = atomic::load64[fr + concurrency::F_STATE];
                if[v == T_DONE] {
                    break;
                };
                if[spins < SPIN] {
                    set spins += 1;
                    interface::yield_now[];
                    continue;
                };
                interface::park[fr + concurrency::F_STATE, v];
            };
        };
    }

    // a task parked in a cancelable wait is woken at once; one waiting
    // for a descriptor or a timer at the poller's next pass
    isolated op request_cancel[self: pool, fr: i64] {
        @unsafe {
            atomic::store64[fr + concurrency::F_CANCEL, 1];
            expr s = self.st;
            if[s == 0] {
                return;
            };
            mutex::lock_at[s + P_LOCK];
            expr st = concurrency::frame_word[fr, concurrency::F_STATE];
            if[st == T_PARKED && concurrency::frame_word[fr, concurrency::F_WCANCEL] != 0] {
                mut prev: i64 = 0;
                mut p         = word[s + P_PARKED];
                limit[p != 0 && p != fr] {
                    set prev = p;
                    set p    = concurrency::frame_word[p, concurrency::F_NEXT];
                };
                if[p == fr] {
                    unpark_at_locked[s, prev, fr, concurrency::PARK_CANCELED];
                };
            } elif[st == T_EPOLL] {
                calls::sys_epoll_ctl[word[s + P_EPFD], EPOLL_CTL_DEL, concurrency::frame_word[fr, F_WFD], 0];
                set_word[s + P_NEPOLL, word[s + P_NEPOLL] - 1];
                concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_CANCELED];
                enqueue_locked[s, fr];
            } elif[st == T_WAITING && word[s + P_POLLING] != 0] {
                wake_poller[s];
            };
            mutex::unlock_at[s + P_LOCK];
        };
    }

    isolated op park[self: pool, a: i64, v: i64, deadline: i64, cancelable: bool] return[i64] {
        @unsafe {
            expr w  = worker_of[self.st];
            expr vv = v & 4294967295;
            if[w == 0] {
                // a thread outside the pool: the futex itself
                limit {
                    if[atomic::load32[a] != vv] {
                        return concurrency::PARK_WOKEN;
                    };
                    if[deadline != 0 && interface::now_ns[] >= deadline] {
                        return concurrency::PARK_TIMEOUT;
                    };
                    if[interface::park_until[a, vv, deadline]] {
                        return concurrency::PARK_WOKEN;
                    };
                };
            };
            expr fr = word[w + W_CURRENT];
            if[cancelable && atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                return concurrency::PARK_CANCELED;
            };
            if[atomic::load32[a] != vv] {
                return concurrency::PARK_WOKEN;
            };
            if[deadline != 0 && interface::now_ns[] >= deadline] {
                return concurrency::PARK_TIMEOUT;
            };
            concurrency::frame_set[fr, concurrency::F_WADDR, a];
            concurrency::frame_set[fr, concurrency::F_WVAL, vv];
            concurrency::frame_set[fr, concurrency::F_DEADLINE, deadline];
            concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_WOKEN];
            mut c: i64 = 0;
            if[cancelable] {
                set c = 1;
            };
            concurrency::frame_set[fr, concurrency::F_WCANCEL, c];
            switch_out[w, A_PARK, 0];
            concurrency::frame_set[fr, concurrency::F_WADDR, 0];
            return concurrency::frame_word[fr, concurrency::F_WRES];
        };
    }

    isolated op unpark[self: pool, a: i64, n: i64] {
        @unsafe {
            expr s = self.st;
            if[s != 0] {
                mutex::lock_at[s + P_LOCK];
                unpark_locked[s, a, n];
                mutex::unlock_at[s + P_LOCK];
            };
            // threads outside the pool park on the futex itself
            interface::unpark[a, n];
        };
    }

    isolated op await_until[self: pool, fr: i64, deadline: i64] return[bool] {
        @unsafe {
            expr s = self.st;
            expr w = worker_of[s];
            if[w == 0] {
                mutex::lock_at[s + P_LOCK];
                if[concurrency::frame_word[fr, concurrency::F_STATE] != T_DONE] {
                    concurrency::frame_set[fr, F_WAITER, 0 - 1];
                };
                mutex::unlock_at[s + P_LOCK];
            };
            mut spins: i64 = 0;
            limit {
                expr v = atomic::load64[fr + concurrency::F_STATE];
                if[v == T_DONE] {
                    return true;
                };
                if[deadline != 0 && interface::now_ns[] >= deadline] {
                    return false;
                };
                if[w == 0] {
                    if[spins < SPIN] {
                        set spins += 1;
                        interface::yield_now[];
                        continue;
                    };
                    interface::park_until[fr + concurrency::F_STATE, v, deadline];
                } else {
                    // A_DONE unparks whoever parks on the state word
                    self.park[fr + concurrency::F_STATE, v, deadline, false];
                };
            };
        };
        return true;
    }

    isolated op release[self: pool, fr: i64] {
        @unsafe {
            // its environments were given back by whoever awaited it
            concurrency::frame_set[fr, concurrency::F_RUN_ENV, 0];
            concurrency::frame_set[fr, concurrency::F_FN_ENV, 0];
            expr st = self.st;
            mutex::lock_at[st + P_LOCK];
            if[word[st + P_NFREE] < FREE_KEEP] {
                concurrency::frame_set[fr, concurrency::F_NEXT, word[st + P_FREE]];
                set_word[st + P_FREE, fr];
                set_word[st + P_NFREE, word[st + P_NFREE] + 1];
                mutex::unlock_at[st + P_LOCK];
                return;
            };
            track_remove[st, fr];
            mutex::unlock_at[st + P_LOCK];
            concurrency::frame_free[fr, POOL_FRAME];
        };
    }

    isolated op cancel_requested[self: pool] return[bool] {
        @unsafe {
            expr w = worker_of[self.st];
            if[w == 0] {
                return false;
            };
            return atomic::load64[word[w + W_CURRENT] + concurrency::F_CANCEL] != 0;
        };
    }

    isolated op yield_now[self: pool] {
        @unsafe {
            expr w = worker_of[self.st];
            if[w == 0] {
                interface::yield_now[];
                return;
            };
            switch_out[w, A_YIELD, 0];
        };
    }

    isolated op read[self: pool, d: i64, buf: i64, len: i64] return[i64] {
        if[!self.wait_fd[d, POLLIN]] {
            return 0 - concurrency::ECANCELED;
        };
        @unsafe {
            return fd::read_addr[d, bitcast[buf, ptr[u8]], len];
        };
    }

    isolated op write[self: pool, d: i64, buf: i64, len: i64] return[i64] {
        if[!self.wait_fd[d, POLLOUT]] {
            return 0 - concurrency::ECANCELED;
        };
        @unsafe {
            return fd::write_addr[d, bitcast[buf, ptr[u8]], len];
        };
    }

    isolated op sleep[self: pool, ns: i64] {
        @unsafe {
            expr w = worker_of[self.st];
            if[w == 0 || ns <= 0] {
                threaded::sleep_ns[ns];
                return;
            };
            expr fr = word[w + W_CURRENT];
            if[atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                return;
            };
            concurrency::frame_set[fr, F_WFD, 0 - 1];
            concurrency::frame_set[fr, F_WEV, 0];
            concurrency::frame_set[fr, concurrency::F_DEADLINE, tasks::now_ns[] + ns];
            concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_WOKEN];
            switch_out[w, A_WAIT, 0];
        };
    }

    // a task: suspend until d is ready for ev (at once if it is now); false
    // when the task was asked to cancel
    isolated op wait_fd[self: pool, d: i64, ev: i64] return[bool] {
        @unsafe {
            expr w = worker_of[self.st];
            if[w == 0] {
                return true;
            };
            expr fr = word[w + W_CURRENT];
            if[atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                return false;
            };
            if[tasks::poll_one[d, ev, 0]] {
                return true;
            };
            concurrency::frame_set[fr, F_WFD, d];
            concurrency::frame_set[fr, F_WEV, ev];
            concurrency::frame_set[fr, concurrency::F_DEADLINE, 0];
            concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_WOKEN];
            switch_out[w, A_WAIT, 0];
            return concurrency::frame_word[fr, concurrency::F_WRES] != concurrency::PARK_CANCELED;
        };
    }

    // Deadline-aware wait. Pool tasks are entered on the shared wait list;
    // the poller already combines descriptor readiness, cancellation and the
    // earliest absolute deadline in one ppoll pass.
    isolated op wait_fd_until[self: pool, d: i64, ev: i64, deadline: i64] return[i64] {
        if[deadline == 0] {
            if[interface::freestanding[]] { return concurrency::FD_READY; };
            @unsafe {
                if[worker_of[self.st] == 0] {
                    limit {
                        if[tasks::poll_one_blocking[d, ev]] { return concurrency::FD_READY; };
                    };
                };
            };
            if[self.wait_fd[d, ev]] { return concurrency::FD_READY; };
            return concurrency::FD_CANCELED;
        };
        @unsafe {
            expr w = worker_of[self.st];
            if[w == 0] {
                limit {
                    expr left = deadline - tasks::now_ns[];
                    if[left <= 0] { return concurrency::FD_TIMEOUT; };
                    mut ms = (left + 999999) / 1000000;
                    if[ms < 1] { set ms = 1; };
                    if[ms > 2147483647] { set ms = 2147483647; };
                    if[tasks::poll_one[d, ev, ms]] {
                        if[tasks::now_ns[] >= deadline] { return concurrency::FD_TIMEOUT; };
                        return concurrency::FD_READY;
                    };
                };
            };
            expr fr = word[w + W_CURRENT];
            if[atomic::load64[fr + concurrency::F_CANCEL] != 0] {
                return concurrency::FD_CANCELED;
            };
            if[tasks::now_ns[] >= deadline] { return concurrency::FD_TIMEOUT; };
            if[tasks::poll_one[d, ev, 0]] { return concurrency::FD_READY; };
            concurrency::frame_set[fr, F_WFD, d];
            concurrency::frame_set[fr, F_WEV, ev];
            concurrency::frame_set[fr, concurrency::F_DEADLINE, deadline];
            concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_WOKEN];
            switch_out[w, A_WAIT, 0];
            expr result = concurrency::frame_word[fr, concurrency::F_WRES];
            if[result == concurrency::PARK_CANCELED] { return concurrency::FD_CANCELED; };
            if[result == concurrency::PARK_TIMEOUT || tasks::now_ns[] >= deadline] {
                return concurrency::FD_TIMEOUT;
            };
            return concurrency::FD_READY;
        };
    }

    // stop the workers once the ready tasks have run, and free the pool;
    // futures still pending are never finished
    op deinit[self: pool] {
        @unsafe {
            expr s = self.st;
            if[s == 0] {
                return;
            };
            mutex::lock_at[s + P_LOCK];
            set_word[s + P_STOP, 1];
            set_word[s + P_SEQ, word[s + P_SEQ] + 1];
            mutex::unlock_at[s + P_LOCK];
            interface::unpark[s + P_SEQ, MAX_WORKERS];
            wake_poller[s];
            expr n = word[s + P_NW];
            over[i = 0 until n] {
                expr w = s + P_WORKERS + i * W_SIZE;
                interface::thread_wait_exit[word[w + W_BLOCK]];
                interface::stack_release[word[w + W_BLOCK], interface::STACK_SIZE];
                interface::env_free[bitcast[word[w + W_ENV], rawptr]];
            };
            if[word[s + P_PCAP] > 0] {
                interface::stack_release[word[s + P_PFDS], word[s + P_PCAP] * 8];
            };
            // every frame, cached or not: futures never awaited (and tasks
            // that never finished) included, with their closure environments
            over[i = 0 until word[s + P_NALL]] {
                expr fr = word[word[s + P_ALLF] + i * 8];
                interface::env_free[bitcast[concurrency::frame_word[fr, concurrency::F_RUN_ENV], rawptr]];
                interface::env_free[bitcast[concurrency::frame_word[fr, concurrency::F_FN_ENV], rawptr]];
                concurrency::frame_free[fr, POOL_FRAME];
            };
            if[word[s + P_CALL] > 0] {
                interface::stack_release[word[s + P_ALLF], word[s + P_CALL] * 8];
            };
            if[word[s + P_EPFD] > 0] {
                calls::sys_close[word[s + P_EPFD]];
            };
            calls::sys_close[word[s + P_EVFD]];
            interface::stack_release[s, STATE_SIZE];
        };
    }
}

// a pool of n worker threads (1 .. 64); on a target without threads, or when
// nothing can be started, a pool that runs every unit inline
func pool_new[n: i64] return[pool] {
    @unsafe {
        if[!interface::has_threads[] || n < 1] {
            return pool[st = 0];
        };
        mut k = n;
        if[k > MAX_WORKERS] {
            set k = MAX_WORKERS;
        };
        expr s = interface::stack_alloc[STATE_SIZE];
        if[interface::failed[s]] {
            return pool[st = 0];
        };
        set_word[s + P_EVFD, calls::sys_eventfd2[0, EFD_FLAGS]];
        mut started: i64 = 0;
        over[i = 0 until k] {
            expr w = s + P_WORKERS + i * W_SIZE;
            set_word[w + W_STATE, s];
            expr blk = interface::stack_alloc[interface::STACK_SIZE];
            if[interface::failed[blk]] {
                break;
            };
            set_word[w + W_BLOCK, blk];
            expr run = closure[value[w]][] {
                @unsafe {
                    worker_main[w];
                };
            };
            expr e = interface::entry_of[run];
            set_word[w + W_ENV, bitcast[e.env, i64]];
            expr tid = interface::thread_start[blk, interface::STACK_SIZE, e];
            if[tid < 0] {
                interface::stack_release[blk, interface::STACK_SIZE];
                interface::env_free[e.env];
                break;
            };
            set_word[w + W_TID, tid];
            set started += 1;
        };
        set_word[s + P_NW, started];
        if[started == 0] {
            calls::sys_close[word[s + P_EVFD]];
            interface::stack_release[s, STATE_SIZE];
            return pool[st = 0];
        };
        return pool[st = s];
    };
}

// ---- workers ----------------------------------------------------------------------------------------------

// unsafe: a must be a live word
private isolated @unsafe func word[a: i64] return[i64] {
    return deref[bitcast[a, rawptr], i64];
}

// unsafe: a must be a live word
private isolated @unsafe func set_word[a: i64, v: i64] {
    set deref[bitcast[a, rawptr], i64] = v;
}

// the calling thread's worker record in the pool at s, or 0 outside it
// unsafe: s must be a live pool state
private isolated @unsafe func worker_of[s: i64] return[i64] {
    if[s == 0] {
        return 0;
    };
    expr me = interface::thread_self[];
    expr n  = word[s + P_NW];
    over[i = 0 until n] {
        expr w = s + P_WORKERS + i * W_SIZE;
        if[word[w + W_TID] == me] {
            if[word[w + W_CURRENT] == 0] {
                return 0;
            };
            return w;
        };
    };
    return 0;
}

// put fr on the ready queue and wake a worker (the pool lock is held)
// unsafe: s must be a live pool state, fr one of its frames
private isolated @unsafe func enqueue_locked[s: i64, fr: i64] {
    if[concurrency::frame_word[fr, concurrency::F_STATE] >= T_PARKED] {
        atomic::store64[fr + concurrency::F_STATE, T_RUN];
    };
    concurrency::frame_set[fr, concurrency::F_NEXT, 0];
    if[word[s + P_TAIL] == 0] {
        set_word[s + P_HEAD, fr];
    } else {
        concurrency::frame_set[word[s + P_TAIL], concurrency::F_NEXT, fr];
    };
    set_word[s + P_TAIL, fr];
    atomic::fetch_add64[s + P_SEQ, 1];
    if[word[s + P_IDLE] > 0] {
        interface::unpark[s + P_SEQ, 1];
    };
    if[word[s + P_POLLING] != 0] {
        wake_poller[s];
    };
}

// put fr on worker w's own queue (the pool lock may be held: it is always
// taken before a worker lock) and wake an idle worker to steal it
// unsafe: s must be a live pool state, w one of its workers, fr a frame of it
private isolated @unsafe func enqueue_local[s: i64, w: i64, fr: i64] {
    if[concurrency::frame_word[fr, concurrency::F_STATE] >= T_PARKED] {
        atomic::store64[fr + concurrency::F_STATE, T_RUN];
    };
    concurrency::frame_set[fr, concurrency::F_NEXT, 0];
    mutex::lock_at[w + W_LOCK];
    if[word[w + W_TAIL] == 0] {
        set_word[w + W_HEAD, fr];
    } else {
        concurrency::frame_set[word[w + W_TAIL], concurrency::F_NEXT, fr];
    };
    set_word[w + W_TAIL, fr];
    mutex::unlock_at[w + W_LOCK];
    atomic::fetch_add64[s + P_SEQ, 1];
    if[atomic::load64[s + P_IDLE] > 0] {
        interface::unpark[s + P_SEQ, 1];
    };
}

// take the first task off worker w's own queue, or 0
// unsafe: w must be a live worker record
private isolated @unsafe func pop_local[w: i64] return[i64] {
    if[atomic::load64[w + W_HEAD] == 0] {
        return 0;
    };
    mutex::lock_at[w + W_LOCK];
    expr fr = word[w + W_HEAD];
    if[fr != 0] {
        expr nx = concurrency::frame_word[fr, concurrency::F_NEXT];
        set_word[w + W_HEAD, nx];
        if[nx == 0] {
            set_word[w + W_TAIL, 0];
        };
    };
    mutex::unlock_at[w + W_LOCK];
    return fr;
}

// take a task off the shared queue, or 0
// unsafe: s must be a live pool state
private isolated @unsafe func pop_global[s: i64] return[i64] {
    if[atomic::load64[s + P_HEAD] == 0] {
        return 0;
    };
    mutex::lock_at[s + P_LOCK];
    expr fr = word[s + P_HEAD];
    if[fr != 0] {
        expr nx = concurrency::frame_word[fr, concurrency::F_NEXT];
        set_word[s + P_HEAD, nx];
        if[nx == 0] {
            set_word[s + P_TAIL, 0];
        };
    };
    mutex::unlock_at[s + P_LOCK];
    return fr;
}

// take a task off another worker's queue (the first that has one), or 0
// unsafe: s must be a live pool state, w its calling worker
private isolated @unsafe func steal[s: i64, w: i64] return[i64] {
    expr n  = word[s + P_NW];
    expr me = (w - (s + P_WORKERS)) / W_SIZE;
    over[k = 1 until n] {
        mut i = me + k;
        if[i >= n] {
            set i -= n;
        };
        expr fr = pop_local[s + P_WORKERS + i * W_SIZE];
        if[fr != 0] {
            return fr;
        };
    };
    return 0;
}

// record a newly allocated frame (the pool lock is held): false when the
// record cannot grow
// unsafe: s must be a live pool state
private isolated @unsafe func track_add[s: i64, fr: i64] return[bool] {
    expr n = word[s + P_NALL];
    if[n == word[s + P_CALL]] {
        mut cap: i64 = 512;
        if[n > 0] {
            set cap = n * 2;
        };
        expr nb = interface::stack_alloc[cap * 8];
        if[interface::failed[nb]] {
            return false;
        };
        over[i = 0 until n] {
            set_word[nb + i * 8, word[word[s + P_ALLF] + i * 8]];
        };
        if[n > 0] {
            interface::stack_release[word[s + P_ALLF], n * 8];
        };
        set_word[s + P_ALLF, nb];
        set_word[s + P_CALL, cap];
    };
    set_word[word[s + P_ALLF] + n * 8, fr];
    set_word[s + P_NALL, n + 1];
    return true;
}

// forget a frame about to be freed (the pool lock is held)
// unsafe: s must be a live pool state
private isolated @unsafe func track_remove[s: i64, fr: i64] {
    expr n = word[s + P_NALL];
    expr b = word[s + P_ALLF];
    over[i = 0 until n] {
        if[word[b + i * 8] == fr] {
            set_word[b + i * 8, word[b + (n - 1) * 8]];
            set_word[s + P_NALL, n - 1];
            return;
        };
    };
}

// register the frame fr's wait for ev on d with the pool's epoll instance
// (one-shot, the frame as its data; the pool lock is held): false when it
// cannot be registered (d already is, for another waiter)
// unsafe: s must be a live pool state
private isolated @unsafe func epoll_add_locked[s: i64, d: i64, ev: i64, fr: i64] return[bool] {
    if[word[s + P_EPFD] == 0] {
        expr e = calls::sys_epoll_create1[EPOLL_CLOEXEC];
        if[e < 0] {
            set_word[s + P_EPFD, 0 - 1];
            return false;
        };
        set_word[s + P_EPFD, e];
    };
    if[word[s + P_EPFD] < 0] {
        return false;
    };
    mut evb: array[i64, 2];
    set evb[0]                                                    = 0;
    set evb[1]                                                    = 0;
    expr ea                                                       = bitcast[addr[evb[0]], i64];
    set deref[bitcast[ea, rawptr], u32]                           = (ev | EPOLLONESHOT) as u32;
    set deref[bitcast[ea + tasks::epoll_data_off[], rawptr], i64] = fr;
    return calls::sys_epoll_ctl[word[s + P_EPFD], EPOLL_CTL_ADD, d, ea] == 0;
}

// requeue every task epoll reports ready (never blocks; the pool lock is held)
// unsafe: s must be a live pool state
private isolated @unsafe func epoll_drain_locked[s: i64] {
    mut evs: array[i64, 128];
    expr ea  = bitcast[addr[evs[0]], i64];
    expr esz = tasks::epoll_event_size[];
    limit[word[s + P_NEPOLL] > 0] {
        expr r = calls::sys_epoll_pwait[word[s + P_EPFD], ea, 64, 0, 0, 8];
        if[r <= 0] {
            break;
        };
        over[i = 0 until r] {
            expr fr = deref[bitcast[ea + i * esz + tasks::epoll_data_off[], rawptr], i64];
            // a cancel may have taken it off epoll already (and requeued it)
            if[concurrency::frame_word[fr, concurrency::F_STATE] == T_EPOLL] {
                calls::sys_epoll_ctl[word[s + P_EPFD], EPOLL_CTL_DEL, concurrency::frame_word[fr, F_WFD], 0];
                set_word[s + P_NEPOLL, word[s + P_NEPOLL] - 1];
                enqueue_locked[s, fr];
            };
        };
        if[r < 64] {
            break;
        };
    };
}

// take the parked p (after prev, 0: the head) off the parked list and make
// it ready with wake result res (the pool lock is held)
// unsafe: s must be a live pool state, p on its parked list
private isolated @unsafe func unpark_at_locked[s: i64, prev: i64, p: i64, res: i64] {
    expr nx = concurrency::frame_word[p, concurrency::F_NEXT];
    if[prev == 0] {
        set_word[s + P_PARKED, nx];
    } else {
        concurrency::frame_set[prev, concurrency::F_NEXT, nx];
    };
    if[concurrency::frame_word[p, concurrency::F_DEADLINE] != 0] {
        set_word[s + P_NTIMED, word[s + P_NTIMED] - 1];
    };
    concurrency::frame_set[p, concurrency::F_WRES, res];
    enqueue_locked[s, p];
}

// wake up to n tasks parked on the word at a (the pool lock is held): how
// many were woken
// unsafe: s must be a live pool state
private isolated @unsafe func unpark_locked[s: i64, a: i64, n: i64] return[i64] {
    mut woken: i64 = 0;
    mut prev: i64  = 0;
    mut p          = word[s + P_PARKED];
    limit[p != 0 && woken < n] {
        expr nx = concurrency::frame_word[p, concurrency::F_NEXT];
        if[concurrency::frame_word[p, concurrency::F_WADDR] == a] {
            unpark_at_locked[s, prev, p, concurrency::PARK_WOKEN];
            set woken += 1;
        } else {
            set prev = p;
        };
        set p = nx;
    };
    return woken;
}

// wake an idle worker and the poller so that a new waiter or deadline is seen
// (the pool lock is held)
// unsafe: s must be a live pool state
private isolated @unsafe func nudge_locked[s: i64] {
    atomic::fetch_add64[s + P_SEQ, 1];
    if[word[s + P_IDLE] > 0] {
        interface::unpark[s + P_SEQ, 1];
    };
    if[word[s + P_POLLING] != 0] {
        wake_poller[s];
    };
}

// interrupt a worker blocked in ppoll
// unsafe: s must be a live pool state
private isolated @unsafe func wake_poller[s: i64] {
    mut one: i64 = 1;
    calls::sys_write[word[s + P_EVFD], bitcast[addr[one], i64], 8];
}

// the running task (on worker w) asks for `action` and switches to w; it
// continues here when some worker resumes it
// unsafe: runs on a task of the worker w
private isolated @unsafe func switch_out[w: i64, action: i64, arg: i64] {
    expr fr = word[w + W_CURRENT];
    set_word[w + W_ACTION, action];
    set_word[w + W_ARG, arg];
    interface::task_swap[fr + concurrency::F_CTX, word[w + W_SCHED]];
}

// a finished task's last step (context::ctx_start passes the pool state; the
// task may have moved since it started, so its worker is looked up now)
// unsafe: runs only as the finisher of a task of the pool at s
private isolated @unsafe func task_exit[s: i64] {
    switch_out[worker_of[s], A_DONE, 0];
}

// the worker thread: run ready tasks (its own queue first, then the shared
// one, then other workers'), poll waiters, sleep; until stopped
// unsafe: w must be a live worker record
private isolated @unsafe func worker_main[w: i64] {
    expr s        = word[w + W_STATE];
    mut turn: i64 = 0;
    limit {
        // read before looking for work: a task queued after this changes it,
        // so the park below returns at once
        expr seq = atomic::load64[s + P_SEQ];
        // its own queue first, but the shared one every GLOBAL_EVERY turns,
        // so tasks queued there are never starved by local work
        set turn += 1;
        mut fr: i64 = 0;
        if[turn % GLOBAL_EVERY == 0] {
            set fr = pop_global[s];
        };
        if[fr == 0] {
            set fr = pop_local[w];
        };
        if[fr == 0] {
            set fr = pop_global[s];
        };
        if[fr == 0] {
            set fr = steal[s, w];
        };
        if[fr != 0] {
            run_task[s, w, fr];
            continue;
        };
        mutex::lock_at[s + P_LOCK];
        if[word[s + P_HEAD] != 0] {
            mutex::unlock_at[s + P_LOCK];
            continue;
        };
        if[word[s + P_STOP] != 0] {
            mutex::unlock_at[s + P_LOCK];
            return;
        };
        if[(word[s + P_NWAIT] > 0 || word[s + P_NTIMED] > 0 || word[s + P_NEPOLL] > 0) && word[s + P_POLLING] == 0] {
            set_word[s + P_POLLING, 1];
            mutex::unlock_at[s + P_LOCK];
            poll_waiters[s];
            continue;
        };
        set_word[s + P_IDLE, word[s + P_IDLE] + 1];
        mutex::unlock_at[s + P_LOCK];
        interface::park[s + P_SEQ, seq & 4294967295];
        mutex::lock_at[s + P_LOCK];
        set_word[s + P_IDLE, word[s + P_IDLE] - 1];
        mutex::unlock_at[s + P_LOCK];
    };
}

// run fr until it switches back, then carry out what it asked for
// unsafe: fr must be a ready frame of the pool at s, w the calling worker
private isolated @unsafe func run_task[s: i64, w: i64, fr: i64] {
    set_word[w + W_CURRENT, fr];
    set_word[w + W_ACTION, A_NONE];
    expr save = w + W_SCHED;
    // the task's error state in (it may have last run on another worker),
    // this worker's kept in its place; out again once it switched back
    concurrency::task_state_swap[fr, POOL_FRAME];
    if[concurrency::frame_word[fr, concurrency::F_STATE] == T_NEW] {
        atomic::store64[fr + concurrency::F_STATE, T_RUN];
        expr e = interface::entry[
            code = bitcast[
                concurrency::frame_word[fr, concurrency::F_CODE],
                rawptr,
            ],
            env = bitcast[concurrency::frame_word[fr, concurrency::F_ENV], rawptr],
        ];
        expr f = interface::entry[code = bitcast[task_exit, rawptr], env = bitcast[s, rawptr]];
        interface::task_start[save, fr + POOL_FRAME, e, f];
    } else {
        interface::task_swap[save, concurrency::frame_word[fr, concurrency::F_CTX]];
    };
    concurrency::task_state_swap[fr, POOL_FRAME];
    set_word[w + W_CURRENT, 0];
    expr action = word[w + W_ACTION];
    expr arg    = word[w + W_ARG];
    mutex::lock_at[s + P_LOCK];
    if[action == A_YIELD] {
        // a yield lets the others run first: the back of the shared queue
        // (its worker's own queue is taken first, so it would starve them)
        enqueue_locked[s, fr];
    } elif[action == A_AWAIT] {
        if[concurrency::frame_word[arg, concurrency::F_STATE] == T_DONE] {
            enqueue_local[s, w, fr];
        } else {
            concurrency::frame_set[arg, F_WAITER, fr];
        };
    } elif[action == A_WAIT && concurrency::frame_word[fr, F_WFD] >= 0 && epoll_add_locked[s, concurrency::frame_word[fr, F_WFD], concurrency::frame_word[fr, F_WEV], fr]] {
        atomic::store64[fr + concurrency::F_STATE, T_EPOLL];
        set_word[s + P_NEPOLL, word[s + P_NEPOLL] + 1];
        nudge_locked[s];
    } elif[action == A_WAIT] {
        atomic::store64[fr + concurrency::F_STATE, T_WAITING];
        concurrency::frame_set[fr, concurrency::F_NEXT, word[s + P_WAITING]];
        set_word[s + P_WAITING, fr];
        set_word[s + P_NWAIT, word[s + P_NWAIT] + 1];
        nudge_locked[s];
    } elif[action == A_PARK] {
        expr waddr = concurrency::frame_word[fr, concurrency::F_WADDR];
        if[atomic::load32[waddr] != concurrency::frame_word[fr, concurrency::F_WVAL]] {
            enqueue_local[s, w, fr];
        } elif[concurrency::frame_word[fr, concurrency::F_WCANCEL] != 0 && atomic::load64[fr + concurrency::F_CANCEL] != 0] {
            concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_CANCELED];
            enqueue_locked[s, fr];
        } else {
            atomic::store64[fr + concurrency::F_STATE, T_PARKED];
            concurrency::frame_set[fr, concurrency::F_NEXT, word[s + P_PARKED]];
            set_word[s + P_PARKED, fr];
            if[concurrency::frame_word[fr, concurrency::F_DEADLINE] != 0] {
                set_word[s + P_NTIMED, word[s + P_NTIMED] + 1];
                nudge_locked[s];
            };
        };
    } elif[action == A_DONE] {
        atomic::store64[fr + concurrency::F_STATE, T_DONE];
        if[word[s + P_PARKED] != 0] {
            unpark_locked[s, fr + concurrency::F_STATE, 9223372036854775807];
        };
        expr waiter = concurrency::frame_word[fr, F_WAITER];
        if[waiter == 0 - 1] {
            interface::unpark[fr + concurrency::F_STATE, MAX_WORKERS];
        } elif[waiter != 0] {
            enqueue_locked[s, waiter];
        };
    };
    mutex::unlock_at[s + P_LOCK];
}

// ppoll the waiters (and the eventfd) until one is ready, a deadline passes
// or work arrives; requeue the ready ones. Called with P_POLLING set.
// unsafe: s must be a live pool state
private isolated @unsafe func poll_waiters[s: i64] {
    mutex::lock_at[s + P_LOCK];
    expr need = word[s + P_NWAIT] + 2;
    if[need > word[s + P_PCAP]] {
        if[word[s + P_PCAP] > 0] {
            interface::stack_release[word[s + P_PFDS], word[s + P_PCAP] * 8];
        };
        mut cap: i64 = 64;
        limit[cap < need] {
            set cap = cap * 2;
        };
        expr b = interface::stack_alloc[cap * 8];
        if[interface::failed[b]] {
            panic["io::pool: out of memory for the poll set"];
        };
        set_word[s + P_PFDS, b];
        set_word[s + P_PCAP, cap];
    };
    expr pf                                 = word[s + P_PFDS];
    set deref[bitcast[pf, rawptr], i32]     = word[s + P_EVFD] as i32;
    set deref[bitcast[pf + 4, rawptr], i16] = POLLIN as i16;
    set deref[bitcast[pf + 6, rawptr], i16] = 0 as i16;
    mut n: i64                              = 1;
    // the epoll instance next (when tasks wait through it), then the list
    mut base: i64 = 1;
    if[word[s + P_NEPOLL] > 0] {
        set deref[bitcast[pf + 8, rawptr], i32]  = word[s + P_EPFD] as i32;
        set deref[bitcast[pf + 12, rawptr], i16] = POLLIN as i16;
        set deref[bitcast[pf + 14, rawptr], i16] = 0 as i16;
        set n                                    = 2;
        set base                                 = 2;
    };
    mut soonest: i64 = 0;
    mut urgent       = false;
    mut pk           = word[s + P_PARKED];
    limit[pk != 0 && word[s + P_NTIMED] > 0] {
        expr pdl = concurrency::frame_word[pk, concurrency::F_DEADLINE];
        if[pdl != 0 && (soonest == 0 || pdl < soonest)] {
            set soonest = pdl;
        };
        set pk = concurrency::frame_word[pk, concurrency::F_NEXT];
    };
    mut q = word[s + P_WAITING];
    limit[q != 0] {
        if[atomic::load64[q + concurrency::F_CANCEL] != 0] {
            set urgent = true;
        };
        expr e                                 = pf + n * 8;
        set deref[bitcast[e, rawptr], i32]     = concurrency::frame_word[q, F_WFD] as i32;
        set deref[bitcast[e + 4, rawptr], i16] = concurrency::frame_word[q, F_WEV] as i16;
        set deref[bitcast[e + 6, rawptr], i16] = 0 as i16;
        expr dl                                = concurrency::frame_word[q, concurrency::F_DEADLINE];
        if[dl != 0 && (soonest == 0 || dl < soonest)] {
            set soonest = dl;
        };
        set n += 1;
        set q = concurrency::frame_word[q, concurrency::F_NEXT];
    };
    mutex::unlock_at[s + P_LOCK];
    mut ts: array[i64, 2];
    set ts[0] = 0;
    set ts[1] = 0;
    mut tsp   = bitcast[addr[ts[0]], i64];
    if[urgent] {
        set ts[0] = 0;
    } elif[soonest == 0] {
        set tsp = 0;
    } else {
        mut left = soonest - tasks::now_ns[];
        if[left < 0] {
            set left = 0;
        };
        set ts[0] = left / 1000000000;
        set ts[1] = left % 1000000000;
    };
    expr r = calls::sys_ppoll[pf, n, tsp, 0, 8];
    if[r < 0 && r != 0 - EINTR] {
        panic["io::pool: ppoll failed"];
    };
    mut junk: i64 = 0;
    calls::sys_read[word[s + P_EVFD], bitcast[addr[junk], i64], 8];
    expr now = tasks::now_ns[];
    // the list is only changed under the lock, and only this poller removes
    // from it, so the first n - 1 entries are still the ones polled
    mutex::lock_at[s + P_LOCK];
    if[base == 2 && deref[bitcast[pf + 14, rawptr], i16] != 0 as i16] {
        epoll_drain_locked[s];
    };
    mut i: i64    = base;
    mut prev: i64 = 0;
    // new waiters were pushed at the head since: skip them
    expr pushed = word[s + P_NWAIT] - (n - base);
    set q       = word[s + P_WAITING];
    over[k = 0 until pushed] {
        set prev = q;
        set q    = concurrency::frame_word[q, concurrency::F_NEXT];
    };
    limit[q != 0] {
        expr nx        = concurrency::frame_word[q, concurrency::F_NEXT];
        expr rev       = deref[bitcast[pf + i * 8 + 6, rawptr], i16] as i64;
        expr dl        = concurrency::frame_word[q, concurrency::F_DEADLINE];
        expr io_ready  = concurrency::frame_word[q, F_WFD] >= 0 && rev != 0;
        expr timed_out = dl != 0 && dl <= now;
        expr ready     = io_ready || timed_out;
        expr canceled  = atomic::load64[q + concurrency::F_CANCEL] != 0;
        if[ready || canceled] {
            if[canceled] {
                concurrency::frame_set[q, concurrency::F_WRES, concurrency::PARK_CANCELED];
            } elif[timed_out] {
                concurrency::frame_set[q, concurrency::F_WRES, concurrency::PARK_TIMEOUT];
            };
            if[prev == 0] {
                set_word[s + P_WAITING, nx];
            } else {
                concurrency::frame_set[prev, concurrency::F_NEXT, nx];
            };
            set_word[s + P_NWAIT, word[s + P_NWAIT] - 1];
            enqueue_locked[s, q];
        } else {
            set prev = q;
        };
        set i += 1;
        set q = nx;
    };
    // parked tasks whose deadline passed
    if[word[s + P_NTIMED] > 0] {
        mut pprev: i64 = 0;
        mut p          = word[s + P_PARKED];
        limit[p != 0] {
            expr pnx = concurrency::frame_word[p, concurrency::F_NEXT];
            expr pdl = concurrency::frame_word[p, concurrency::F_DEADLINE];
            if[pdl != 0 && pdl <= now] {
                unpark_at_locked[s, pprev, p, concurrency::PARK_TIMEOUT];
            } else {
                set pprev = p;
            };
            set p = pnx;
        };
    };
    set_word[s + P_POLLING, 0];
    mutex::unlock_at[s + P_LOCK];
}
