/*
 * std/io/tasks — the stackful task runtime (libsig io): launched units are
 * tasks, each on its own small stack (its frame, see io/concurrency), run one
 * at a time on the thread that awaits them and switched cooperatively. A
 * task gives the processor up only when it awaits an unfinished future or
 * yields; it never needs threads, so it is also the runtime for targets
 * without them.
 *
 *   mut rt = tasks::tasks_new[];
 *   expr fu = async[i64][addr[rt], closure[][] return[i64] { return 6 * 7; }];
 *   expr v = await[i64][addr[rt], fu];
 *
 * I/O through the runtime (read / write) suspends the calling task until its
 * descriptor is ready, and sleep until its deadline; when no task is ready
 * the scheduler blocks until one can go. Descriptor waits register one-shot
 * with an epoll instance (so a wake-up costs nothing per idle waiter); timers
 * and a second waiter on an already registered descriptor stay on a short
 * list that one ppoll(2) watches together with the epoll descriptor. So one thread
 * overlaps any number of tasks' I/O, while each task's code stays ordinary
 * straight-line calls.
 *
 * Scheduling is first-in first-out over one ready queue (or, from
 * tasks_seeded, a pseudo-random pick driven by a seed), so a run is
 * deterministic: the same program interleaves its tasks the same way every
 * time. Awaiting from outside any task runs the scheduler until the future
 * is done; awaiting from inside a task yields until it is.
 *
 * The runtime value must stay put while tasks exist, and must be used from
 * one thread only.
 */

mode[functional];

use[std::platform::concurrency::interface];
use[std::io::concurrency];
use[std::io::fd];
use[std::io::threaded];
use[std::platform::syscall::calls];

/*
 * a task's frame (header, result, stack): 256 KiB like a thread's stack, or
 * 4 KiB on a freestanding target (the GBA's runtime heap is 64 KiB in all).
 * Hosted frames are anonymous mappings, so untouched pages cost address
 * space only. 64 KiB was too small for TLS certificate verification (RSA,
 * ECDSA and SCT checks keep 16-46 KiB frames on amd64).
 */
isolated func task_frame[] return[i64] {
    if[interface::freestanding[]] {
        return 4096;
    };
    return interface::STACK_SIZE;
}

// frame states
const T_FREE: i64   = 0;
const T_NEW: i64    = 1;
const T_READY: i64  = 2;
const T_DONE: i64   = 3;
const T_PARKED: i64 = 4; // on the parked list (park)
const T_EPOLL: i64  = 5; // waiting through epoll
const T_LISTED: i64 = 6; // on the wait list (descriptor or timer)

// a waiting task's frame words (beside io/concurrency's): the descriptor it
// waits on (-1: a timer only) and the poll(2) events it waits for
const F_WFD: i64 = 48;
const F_WEV: i64 = 40;

const POLLIN: i64          = 1;
const POLLOUT: i64         = 4;
const CLOCK_MONOTONIC: i64 = 1;
const EPOLL_CLOEXEC: i64   = 524288;
const EPOLL_CTL_ADD: i64   = 1;
const EPOLL_CTL_DEL: i64   = 2;
const EPOLLONESHOT: i64    = 1073741824;
const EINTR: i64           = 4;

// how many task switches may pass before the waiters are polled even though
// tasks are ready (so a task that keeps yielding cannot starve I/O)
const POLL_EVERY: i64 = 64;

store[concurrency::runtime] tasks {
    mut sched:   i64; // the scheduler's saved context
    mut current: i64; // the running task's frame, 0 in the scheduler
    mut head:    i64; // the ready queue, linked through F_NEXT
    mut tail:    i64;
    mut waiting: i64; // tasks waiting on I/O or a timer, linked through F_NEXT
    mut nwait:   i64;
    mut pfds:    i64; // the pollfd array poll_waiters fills (stack_alloc'd)
    mut pcap:    i64; // its capacity in entries
    mut ticks:   i64; // switches since the last poll
    mut nready:  i64; // tasks on the ready queue
    mut seed:    i64; // 0: first in, first out; else the xorshift state picking the next task
    mut epfd:    i64; // the epoll instance descriptor waits register with (0 until first use)
    mut nepoll:  i64; // tasks waiting through epoll (counted in nwait, not on the wait list)
    mut free:    i64; // released frames kept for reuse (F_NEXT links)
    mut nfree:   i64;
    mut parked:  i64; // tasks in park, linked through F_NEXT
    mut npark:   i64;
    mut ntimed:  i64; // parked tasks with a deadline

    isolated op reserve[self: tasks, size: i64] return[i64] {
        if[interface::HAS_TASKS == 0] {
            return 0;
        };
        @unsafe {
            expr fr = self.free;
            if[fr != 0 && size <= task_frame[] / 4] {
                set self.free = concurrency::frame_word[fr, concurrency::F_NEXT];
                set self.nfree -= 1;
                concurrency::frame_clear[fr];
                return fr;
            };
            return concurrency::frame_new[task_frame[], size];
        };
    }

    isolated op slot[self: tasks, fr: i64] return[i64] {
        return fr + concurrency::FRAME_HEAD;
    }

    isolated op launch[self: tasks, fr: i64, code: rawptr, env: rawptr] return[bool] {
        @unsafe {
            concurrency::frame_set[fr, concurrency::F_CODE, bitcast[code, i64]];
            concurrency::frame_set[fr, concurrency::F_ENV, bitcast[env, i64]];
            concurrency::frame_set[fr, concurrency::F_STATE, T_NEW];
            concurrency::task_state_clear[fr, task_frame[]];
            self.enqueue[fr];
            return true;
        };
    }

    isolated op await[self: tasks, fr: i64] {
        self.await_until[fr, 0];
    }

    // deadline 0: no deadline
    isolated op await_until[self: tasks, fr: i64, deadline: i64] return[bool] {
        @unsafe {
            limit {
                expr st = concurrency::frame_word[fr, concurrency::F_STATE];
                if[st == T_DONE] {
                    return true;
                };
                if[deadline != 0 && interface::now_ns[] >= deadline] {
                    return false;
                };
                if[self.current != 0] {
                    // task_exit unparks whoever waits on the state word
                    self.park[fr + concurrency::F_STATE, st, deadline, false];
                } elif[self.head != 0] {
                    self.run_one[];
                } elif[self.nwait != 0 || self.ntimed != 0] {
                    self.poll_waiters[true, deadline];
                } elif[deadline != 0] {
                    threaded::sleep_ns[deadline - interface::now_ns[]];
                } else {
                    panic["io::tasks: await on a task that can never finish"];
                };
            };
        };
        return true;
    }

    isolated op park[self: tasks, a: i64, v: i64, deadline: i64, cancelable: bool] return[i64] {
        @unsafe {
            expr fr = self.current;
            if[fr == 0] {
                // the scheduler: run tasks until the word changes
                limit {
                    if[deref[bitcast[a, rawptr], u32] as i64 != (v & 4294967295)] {
                        return concurrency::PARK_WOKEN;
                    };
                    if[deadline != 0 && interface::now_ns[] >= deadline] {
                        return concurrency::PARK_TIMEOUT;
                    };
                    if[self.head != 0] {
                        self.run_one[];
                    } elif[self.nwait != 0 || self.ntimed != 0] {
                        self.poll_waiters[true, deadline];
                    } elif[deadline != 0] {
                        threaded::sleep_ns[deadline - interface::now_ns[]];
                    } else {
                        panic["io::tasks: park on a word no task can change"];
                    };
                };
            };
            if[cancelable && concurrency::frame_word[fr, concurrency::F_CANCEL] != 0] {
                return concurrency::PARK_CANCELED;
            };
            if[deref[bitcast[a, rawptr], u32] as i64 != (v & 4294967295)] {
                return concurrency::PARK_WOKEN;
            };
            if[deadline != 0 && interface::now_ns[] >= deadline] {
                return concurrency::PARK_TIMEOUT;
            };
            concurrency::frame_set[fr, concurrency::F_WADDR, a];
            concurrency::frame_set[fr, concurrency::F_DEADLINE, deadline];
            concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_WOKEN];
            mut c: i64 = 0;
            if[cancelable] {
                set c = 1;
            };
            concurrency::frame_set[fr, concurrency::F_WCANCEL, c];
            concurrency::frame_set[fr, concurrency::F_STATE, T_PARKED];
            concurrency::frame_set[fr, concurrency::F_NEXT, self.parked];
            set self.parked = fr;
            set self.npark += 1;
            if[deadline != 0] {
                set self.ntimed += 1;
            };
            interface::task_swap[fr + concurrency::F_CTX, self.sched];
            concurrency::frame_set[fr, concurrency::F_WADDR, 0];
            return concurrency::frame_word[fr, concurrency::F_WRES];
        };
    }

    isolated op unpark[self: tasks, a: i64, n: i64] {
        @unsafe {
            mut left      = n;
            mut prev: i64 = 0;
            mut p         = self.parked;
            limit[p != 0 && left > 0] {
                expr nx = concurrency::frame_word[p, concurrency::F_NEXT];
                if[concurrency::frame_word[p, concurrency::F_WADDR] == a] {
                    self.unpark_at[prev, p, concurrency::PARK_WOKEN];
                    set left -= 1;
                } else {
                    set prev = p;
                };
                set p = nx;
            };
        };
    }

    // take the parked p (after prev on the list, 0: the head) off the list
    // and make it ready with wake result res
    isolated op unpark_at[self: tasks, prev: i64, p: i64, res: i64] {
        @unsafe {
            expr nx = concurrency::frame_word[p, concurrency::F_NEXT];
            if[prev == 0] {
                set self.parked = nx;
            } else {
                concurrency::frame_set[prev, concurrency::F_NEXT, nx];
            };
            set self.npark -= 1;
            if[concurrency::frame_word[p, concurrency::F_DEADLINE] != 0] {
                set self.ntimed -= 1;
            };
            concurrency::frame_set[p, concurrency::F_WRES, res];
            self.enqueue[p];
        };
    }

    // a task blocked in a cancelable wait is woken at once (its wait
    // reports the cancel); one on the wait list at the next poll
    isolated op request_cancel[self: tasks, fr: i64] {
        @unsafe {
            concurrency::frame_set[fr, concurrency::F_CANCEL, 1];
            expr st = concurrency::frame_word[fr, concurrency::F_STATE];
            if[st == T_PARKED && concurrency::frame_word[fr, concurrency::F_WCANCEL] != 0] {
                mut prev: i64 = 0;
                mut p         = self.parked;
                limit[p != 0 && p != fr] {
                    set prev = p;
                    set p    = concurrency::frame_word[p, concurrency::F_NEXT];
                };
                if[p == fr] {
                    self.unpark_at[prev, fr, concurrency::PARK_CANCELED];
                };
            } elif[st == T_EPOLL] {
                calls::sys_epoll_ctl[self.epfd, EPOLL_CTL_DEL, concurrency::frame_word[fr, F_WFD], 0];
                set self.nepoll -= 1;
                set self.nwait -= 1;
                concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_CANCELED];
                self.enqueue[fr];
            };
        };
    }

    isolated op release[self: tasks, fr: i64] {
        @unsafe {
            if[self.nfree < 64] {
                concurrency::frame_set[fr, concurrency::F_NEXT, self.free];
                set self.free = fr;
                set self.nfree += 1;
                return;
            };
            concurrency::frame_free[fr, task_frame[]];
        };
    }

    isolated op cancel_requested[self: tasks] return[bool] {
        if[self.current == 0] {
            return false;
        };
        @unsafe {
            return concurrency::frame_word[self.current, concurrency::F_CANCEL] != 0;
        };
    }

    // inside a task: requeue it and run the others first; in the
    // scheduler: run one ready task
    isolated op yield_now[self: tasks] {
        @unsafe {
            expr fr = self.current;
            if[fr == 0] {
                if[self.head != 0] {
                    self.run_one[];
                } elif[self.nwait != 0 || self.ntimed != 0] {
                    self.poll_waiters[false, 0];
                };
                return;
            };
            self.enqueue[fr];
            interface::task_swap[fr + concurrency::F_CTX, self.sched];
        };
    }

    // put fr at the back of the ready queue
    isolated op enqueue[self: tasks, fr: i64] {
        @unsafe {
            if[concurrency::frame_word[fr, concurrency::F_STATE] >= T_PARKED] {
                concurrency::frame_set[fr, concurrency::F_STATE, T_READY];
            };
            concurrency::frame_set[fr, concurrency::F_NEXT, 0];
            if[self.tail == 0] {
                set self.head = fr;
            } else {
                concurrency::frame_set[self.tail, concurrency::F_NEXT, fr];
            };
            set self.tail = fr;
            set self.nready += 1;
        };
    }

    // take the next task off the ready queue: the head, or with a seed a
    // pseudo-random one (the same seed gives the same interleaving)
    isolated op dequeue[self: tasks] return[i64] {
        @unsafe {
            mut k: i64 = 0;
            if[self.seed != 0 && self.nready > 1] {
                mut x         = self.seed;
                set x         = x ^^ (x << 13);
                set x         = x ^^ ((x >> 7) & 144115188075855871);
                set x         = x ^^ (x << 17);
                set self.seed = x;
                mut r         = x % self.nready;
                if[r < 0] {
                    set r = 0 - r;
                };
                set k = r;
            };
            mut prev: i64 = 0;
            mut fr        = self.head;
            limit[k > 0] {
                set prev = fr;
                set fr   = concurrency::frame_word[fr, concurrency::F_NEXT];
                set k -= 1;
            };
            expr nx = concurrency::frame_word[fr, concurrency::F_NEXT];
            if[prev == 0] {
                set self.head = nx;
            } else {
                concurrency::frame_set[prev, concurrency::F_NEXT, nx];
            };
            if[self.tail == fr] {
                set self.tail = prev;
            };
            set self.nready -= 1;
            return fr;
        };
    }

    isolated op read[self: tasks, d: i64, buf: i64, len: i64] return[i64] {
        if[interface::freestanding[]] {
            return 0 - 38; // no descriptors without an operating system
        };
        if[!self.wait_fd[d, POLLIN]] {
            return 0 - concurrency::ECANCELED;
        };
        @unsafe {
            return fd::read_addr[d, bitcast[buf, ptr[u8]], len];
        };
    }

    isolated op write[self: tasks, d: i64, buf: i64, len: i64] return[i64] {
        if[interface::freestanding[]] {
            return 0 - 38;
        };
        if[!self.wait_fd[d, POLLOUT]] {
            return 0 - concurrency::ECANCELED;
        };
        @unsafe {
            return fd::write_addr[d, bitcast[buf, ptr[u8]], len];
        };
    }

    isolated op sleep[self: tasks, ns: i64] {
        if[self.current == 0] {
            threaded::sleep_ns[ns];
            return;
        };
        if[ns <= 0] {
            self.yield_now[];
            return;
        };
        if[self.cancel_requested[]] {
            return;
        };
        self.suspend[0 - 1, 0, now_ns[] + ns];
    }

    // inside a task: suspend until fd is ready for ev (at once if it is now);
    // outside one there is nothing else to run, so the call just blocks.
    // false when the task was asked to cancel (before or while it waited)
    isolated op wait_fd[self: tasks, fd: i64, ev: i64] return[bool] {
        if[self.current == 0 || interface::freestanding[]] {
            return true;
        };
        if[self.cancel_requested[]] {
            return false;
        };
        if[poll_one[fd, ev, 0]] {
            return true;
        };
        if[self.epoll_add[fd, ev]] {
            @unsafe {
                expr fr = self.current;
                concurrency::frame_set[fr, F_WFD, fd];
                concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_WOKEN];
                concurrency::frame_set[fr, concurrency::F_STATE, T_EPOLL];
                set self.nwait += 1;
                set self.nepoll += 1;
                interface::task_swap[fr + concurrency::F_CTX, self.sched];
                return concurrency::frame_word[fr, concurrency::F_WRES] != concurrency::PARK_CANCELED;
            };
        };
        // fd is already registered (another task waits on it): the wait list
        return self.suspend[fd, ev, 0] != concurrency::PARK_CANCELED;
    }

    // Wait for readiness until an absolute monotonic deadline. Deadline
    // waits use the scheduler's poll list so the timer and descriptor share
    // one ppoll; no helper task or second timer is needed.
    isolated op wait_fd_until[self: tasks, fd: i64, ev: i64, deadline: i64] return[i64] {
        if[deadline == 0] {
            if[interface::freestanding[]] { return concurrency::FD_READY; };
            if[self.current == 0] {
                limit {
                    if[poll_one_blocking[fd, ev]] { return concurrency::FD_READY; };
                };
            };
            if[self.wait_fd[fd, ev]] { return concurrency::FD_READY; };
            return concurrency::FD_CANCELED;
        };
        if[self.current == 0 || interface::freestanding[]] {
            limit {
                expr left = deadline - now_ns[];
                if[left <= 0] { return concurrency::FD_TIMEOUT; };
                mut ms = (left + 999999) / 1000000;
                if[ms < 1] { set ms = 1; };
                if[ms > 2147483647] { set ms = 2147483647; };
                if[poll_one[fd, ev, ms]] {
                    if[now_ns[] >= deadline] { return concurrency::FD_TIMEOUT; };
                    return concurrency::FD_READY;
                };
            };
        };
        if[self.cancel_requested[]] { return concurrency::FD_CANCELED; };
        if[now_ns[] >= deadline] { return concurrency::FD_TIMEOUT; };
        if[poll_one[fd, ev, 0]] { return concurrency::FD_READY; };
        expr waited = self.suspend[fd, ev, deadline];
        if[waited == concurrency::PARK_CANCELED] { return concurrency::FD_CANCELED; };
        if[waited == concurrency::PARK_TIMEOUT || now_ns[] >= deadline] {
            return concurrency::FD_TIMEOUT;
        };
        return concurrency::FD_READY;
    }

    // register the running task's wait for ev on fd with the epoll instance
    // (one-shot, the frame as its data); false when it cannot be registered
    isolated op epoll_add[self: tasks, fd: i64, ev: i64] return[bool] {
        @unsafe {
            if[self.epfd == 0] {
                expr e = calls::sys_epoll_create1[EPOLL_CLOEXEC];
                if[e < 0] {
                    return false;
                };
                set self.epfd = e;
            };
            mut evb: array[i64, 2];
            set evb[0]                                             = 0;
            set evb[1]                                             = 0;
            expr ea                                                = bitcast[addr[evb[0]], i64];
            set deref[bitcast[ea, rawptr], u32]                    = (ev | EPOLLONESHOT) as u32;
            set deref[bitcast[ea + epoll_data_off[], rawptr], i64] = self.current;
            return calls::sys_epoll_ctl[self.epfd, EPOLL_CTL_ADD, fd, ea] == 0;
        };
    }

    // wake every task epoll reports ready (never blocks)
    isolated op epoll_drain[self: tasks] {
        @unsafe {
            mut evs: array[i64, 128]; // 64 events of up to 16 bytes
            expr ea  = bitcast[addr[evs[0]], i64];
            expr esz = epoll_event_size[];
            limit[self.nepoll > 0] {
                expr r = calls::sys_epoll_pwait[self.epfd, ea, 64, 0, 0, 8];
                if[r <= 0] {
                    break;
                };
                over[i = 0 until r] {
                    expr fr = deref[bitcast[ea + i * esz + epoll_data_off[], rawptr], i64];
                    calls::sys_epoll_ctl[self.epfd, EPOLL_CTL_DEL, concurrency::frame_word[fr, F_WFD], 0];
                    set self.nepoll -= 1;
                    set self.nwait -= 1;
                    self.enqueue[fr];
                };
                if[r < 64] {
                    break;
                };
            };
        };
    }

    // give back what the runtime holds (its epoll descriptor, poll set and
    // cached frames);
    // no task may still be waiting
    op deinit[self: tasks] {
        @unsafe {
            if[self.epfd > 0] {
                calls::sys_close[self.epfd];
                set self.epfd = 0;
            };
            if[self.pcap > 0] {
                interface::stack_release[self.pfds, self.pcap * 8];
                set self.pcap = 0;
                set self.pfds = 0;
            };
            limit[self.free != 0] {
                expr nx = concurrency::frame_word[self.free, concurrency::F_NEXT];
                concurrency::frame_free[self.free, task_frame[]];
                set self.free = nx;
            };
            set self.nfree = 0;
        };
    }

    // put the running task on the wait list and switch to the scheduler:
    // its wake result (PARK_*)
    isolated op suspend[self: tasks, fd: i64, ev: i64, deadline: i64] return[i64] {
        @unsafe {
            expr fr = self.current;
            concurrency::frame_set[fr, F_WFD, fd];
            concurrency::frame_set[fr, F_WEV, ev];
            concurrency::frame_set[fr, concurrency::F_DEADLINE, deadline];
            concurrency::frame_set[fr, concurrency::F_WRES, concurrency::PARK_WOKEN];
            concurrency::frame_set[fr, concurrency::F_STATE, T_LISTED];
            concurrency::frame_set[fr, concurrency::F_NEXT, self.waiting];
            set self.waiting = fr;
            set self.nwait += 1;
            interface::task_swap[fr + concurrency::F_CTX, self.sched];
            return concurrency::frame_word[fr, concurrency::F_WRES];
        };
    }

    // poll the waiters once (blocking until one can go, or until `extra`
    // when it is not 0, when block), then move every ready, timed-out or
    // cancelled one to the ready queue (scheduler only)
    isolated op poll_waiters[self: tasks, block: bool, extra: i64] {
        @unsafe {
            expr listed = self.nwait - self.nepoll + 1;
            if[listed > self.pcap] {
                if[self.pcap > 0] {
                    interface::stack_release[self.pfds, self.pcap * 8];
                };
                mut cap: i64 = 64;
                limit[cap < listed] {
                    set cap = cap * 2;
                };
                expr b = interface::stack_alloc[cap * 8];
                if[interface::failed[b]] {
                    panic["io::tasks: out of memory for the poll set"];
                };
                set self.pfds = b;
                set self.pcap = cap;
            };
            // the pollfd entries: the epoll instance (when tasks wait through
            // it), then the wait list in order; the earliest deadline
            mut n: i64    = 0;
            mut base: i64 = 0;
            if[self.nepoll > 0] {
                set deref[bitcast[self.pfds, rawptr], i32]     = self.epfd as i32;
                set deref[bitcast[self.pfds + 4, rawptr], i16] = POLLIN as i16;
                set deref[bitcast[self.pfds + 6, rawptr], i16] = 0 as i16;
                set n                                          = 1;
                set base                                       = 1;
            };
            mut soonest: i64 = extra;
            mut urgent       = false;
            mut pk           = self.parked;
            limit[pk != 0 && self.ntimed > 0] {
                expr dl = concurrency::frame_word[pk, concurrency::F_DEADLINE];
                if[dl != 0 && (soonest == 0 || dl < soonest)] {
                    set soonest = dl;
                };
                set pk = concurrency::frame_word[pk, concurrency::F_NEXT];
            };
            mut w = self.waiting;
            limit[w != 0] {
                if[concurrency::frame_word[w, concurrency::F_CANCEL] != 0] {
                    set urgent = true;
                };
                expr wfd                               = concurrency::frame_word[w, F_WFD];
                expr e                                 = self.pfds + n * 8;
                set deref[bitcast[e, rawptr], i32]     = wfd as i32;
                set deref[bitcast[e + 4, rawptr], i16] = concurrency::frame_word[w, F_WEV] as i16;
                set deref[bitcast[e + 6, rawptr], i16] = 0 as i16;
                expr dl                                = concurrency::frame_word[w, concurrency::F_DEADLINE];
                if[dl != 0 && (soonest == 0 || dl < soonest)] {
                    set soonest = dl;
                };
                set n += 1;
                set w = concurrency::frame_word[w, concurrency::F_NEXT];
            };
            mut ts: array[i64, 2];
            set ts[0] = 0;
            set ts[1] = 0;
            mut tsp   = bitcast[addr[ts[0]], i64];
            if[block && !urgent] {
                if[soonest == 0] {
                    set tsp = 0;
                } else {
                    mut left = soonest - now_ns[];
                    if[left < 0] {
                        set left = 0;
                    };
                    set ts[0] = left / 1000000000;
                    set ts[1] = left % 1000000000;
                };
            };
            mut r: i64 = 0;
            if[interface::freestanding[]] {
                // no descriptors, only deadlines: watch the clock
                if[block && !urgent && soonest != 0] {
                    limit[interface::now_ns[] < soonest] {};
                };
            } else {
                set r = calls::sys_ppoll[self.pfds, n, tsp, 0, 8];
                if[r < 0 && r != 0 - EINTR] {
                    panic["io::tasks: ppoll failed"];
                };
            };
            expr now = now_ns[];
            if[base == 1 && r > 0 && deref[bitcast[self.pfds + 6, rawptr], i16] != 0 as i16] {
                self.epoll_drain[];
            };
            mut i: i64    = base;
            mut prev: i64 = 0;
            set w         = self.waiting;
            limit[w != 0] {
                expr nx        = concurrency::frame_word[w, concurrency::F_NEXT];
                expr rev       = deref[bitcast[self.pfds + i * 8 + 6, rawptr], i16] as i64;
                expr dl        = concurrency::frame_word[w, concurrency::F_DEADLINE];
                expr io_ready  = concurrency::frame_word[w, F_WFD] >= 0 && rev != 0;
                expr timed_out = dl != 0 && dl <= now;
                expr canceled  = concurrency::frame_word[w, concurrency::F_CANCEL] != 0;
                if[io_ready || timed_out || canceled] {
                    if[canceled] {
                        concurrency::frame_set[w, concurrency::F_WRES, concurrency::PARK_CANCELED];
                    } elif[timed_out] {
                        concurrency::frame_set[w, concurrency::F_WRES, concurrency::PARK_TIMEOUT];
                    };
                    if[prev == 0] {
                        set self.waiting = nx;
                    } else {
                        concurrency::frame_set[prev, concurrency::F_NEXT, nx];
                    };
                    set self.nwait -= 1;
                    self.enqueue[w];
                } else {
                    set prev = w;
                };
                set i += 1;
                set w = nx;
            };
            // parked tasks whose deadline passed
            if[self.ntimed > 0] {
                mut pprev: i64 = 0;
                mut p          = self.parked;
                limit[p != 0] {
                    expr pnx = concurrency::frame_word[p, concurrency::F_NEXT];
                    expr pdl = concurrency::frame_word[p, concurrency::F_DEADLINE];
                    if[pdl != 0 && pdl <= now] {
                        self.unpark_at[pprev, p, concurrency::PARK_TIMEOUT];
                    } else {
                        set pprev = p;
                    };
                    set p = pnx;
                };
            };
            set self.ticks = 0;
        };
    }

    // run the first ready task until it yields or finishes (scheduler only)
    isolated op run_one[self: tasks] {
        @unsafe {
            if[self.nwait != 0 || self.ntimed != 0] {
                set self.ticks += 1;
                if[self.ticks >= POLL_EVERY] {
                    self.poll_waiters[false, 0];
                };
            };
            expr fr          = self.dequeue[];
            set self.current = fr;
            expr save        = bitcast[addr[self.sched], i64];
            // the task's error state in, the scheduler's kept in its place
            concurrency::task_state_swap[fr, task_frame[]];
            if[concurrency::frame_word[fr, concurrency::F_STATE] == T_NEW] {
                concurrency::frame_set[fr, concurrency::F_STATE, T_READY];
                expr e = interface::entry[
                    code = bitcast[
                        concurrency::frame_word[fr, concurrency::F_CODE],
                        rawptr,
                    ],
                    env = bitcast[concurrency::frame_word[fr, concurrency::F_ENV], rawptr],
                ];
                // the finisher: task_exit[address of this runtime], no closure needed
                expr f = interface::entry[code = bitcast[task_exit, rawptr], env = bitcast[addr[self.sched], rawptr]];
                interface::task_start[save, fr + task_frame[], e, f];
            } else {
                interface::task_swap[save, concurrency::frame_word[fr, concurrency::F_CTX]];
            };
            concurrency::task_state_swap[fr, task_frame[]];
            set self.current = 0;
        };
    }
}

// a finished task's last step: mark it done and switch to the scheduler for
// good. `me` is the address of its runtime's sched field (the store's start);
// context::ctx_start passes it as the argument.
// unsafe: runs only as the finisher of a task of the runtime at me
private isolated @unsafe func task_exit[me: i64] {
    expr t  = bitcast[me, ptr[tasks]];
    expr fr = t.current;
    concurrency::frame_set[fr, concurrency::F_STATE, T_DONE];
    if[t.npark > 0] {
        t.unpark[fr + concurrency::F_STATE, 9223372036854775807];
    };
    interface::task_swap[fr + concurrency::F_CTX, t.sched];
}

func tasks_new[] return[tasks] {
    return tasks[
        sched = 0,
        current = 0,
        head = 0,
        tail = 0,
        waiting = 0,
        nwait = 0,
        pfds = 0,
        pcap = 0,
        ticks = 0,
        nready = 0,
        seed = 0,
        epfd = 0,
        nepoll = 0,
        free = 0,
        nfree = 0,
        parked = 0,
        npark = 0,
        ntimed = 0,
    ];
}

// the monotonic clock in nanoseconds
isolated func now_ns[] return[i64] {
    return interface::now_ns[];
}

// whether fd is ready for ev within ms milliseconds (0: right now)
isolated func poll_one[fd: i64, ev: i64, ms: i64] return[bool] {
    @unsafe {
        mut p: array[i32, 2];
        set p[0] = fd as i32;
        set p[1] = ev as i32; // events in the low half, revents 0
        mut ts: array[i64, 2];
        set ts[0] = ms / 1000;
        set ts[1] = (ms % 1000) * 1000000;
        expr r    = calls::sys_ppoll[bitcast[addr[p[0]], i64], 1, bitcast[addr[ts[0]], i64], 0, 8];
        return r > 0;
    };
}

// Wait without a deadline. Unlike poll_one(..., 0), this passes a null
// timeout to ppoll and is safe for nonblocking socket adapters outside tasks.
isolated func poll_one_blocking[fd: i64, ev: i64] return[bool] {
    if[interface::freestanding[]] { return true; };
    @unsafe {
        mut p: array[i32, 2];
        set p[0] = fd as i32;
        set p[1] = ev as i32;
        expr r   = calls::sys_ppoll[bitcast[addr[p[0]], i64], 1, 0, 0, 8];
        return r > 0;
    };
}

// a task runtime whose ready tasks run in an order picked by seed (not 0)
// instead of first in, first out: for tests that explore interleavings; the
// same seed always gives the same order
func tasks_seeded[seed: i64] return[tasks] {
    mut t      = tasks_new[];
    set t.seed = seed;
    if[t.seed == 0] {
        set t.seed = 1;
    };
    return t;
}

// run f as a task of the runtime tk. Unlike async, f may be any closure (it
// may print, use readers and writers, touch the caller's state): tasks of
// one tasks runtime all run on the thread that awaits them, never at once.
func async_local[T][tk: noescape ptr[tasks], f: closure[] return[T]] return[concurrency::future[T]] {
    expr rt: concurrency::runtime = tk;
    return concurrency::start_local[T][rt, f, true];
}

// struct epoll_event: { u32 events; u64 data } is packed on x86-64 (12
// bytes, data at 4) and naturally aligned elsewhere (16 bytes, data at 8)
isolated func epoll_event_size[] return[i64] = @asm x86_64 {
    mov eax, 12
};

isolated func epoll_event_size[] return[i64] = @asm aarch64 {
    mov x0, #16
};

isolated func epoll_event_size[] return[i64] = @asm riscv64 {
    li a0, 16
};

// no epoll here (arm32 / GBA): the natural layout, never used
isolated func epoll_event_size[] return[i64] {
    return 16;
}

isolated func epoll_data_off[] return[i64] {
    return epoll_event_size[] - 8;
}
