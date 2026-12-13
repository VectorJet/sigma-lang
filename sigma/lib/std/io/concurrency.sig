/*
 * std/io/concurrency — concurrency as part of std::io (libsig io), after
 * Zig 0.16's Io: code that wants concurrency takes a runtime value and
 * calls through it, so the same code runs on threads, on stackful tasks or
 * inline, and does not split into "async" and "blocking" colours.
 *
 *   runtime                  the interface an implementation provides
 *   future[T]                a launched computation's result, taken once
 *   async[T][rt, f]          run f, perhaps concurrently: if the runtime has
 *                            no unit of concurrency to spare, f runs inline,
 *                            now (so f must not wait on work that only a
 *                            concurrent caller would do)
 *   concurrent[T][rt, f]     run f concurrently, or fail with Unavailable
 *   await[T][rt, fu]         wait for fu's result
 *   cancel[T][rt, fu]        request cancellation, then wait for the result
 *   cancel_requested[rt]     whether the running unit was asked to cancel
 *
 * Every future must be awaited or cancelled exactly once: that is what gives
 * its frame, stack and closure environments back.
 *
 * Implementations: io/threaded (one native thread per future) and io/tasks
 * (stackful tasks on one thread, cooperatively scheduled). Cancellation is
 * cooperative: f observes it through cancel_requested and returns early.
 *
 * The runtime protocol is type-erased, as in Zig (interface ops are not
 * generic): a launched unit lives in a frame the runtime owns, whose result
 * area (slot) the generic wrappers here read and write as a T.
 */

mode[functional];

use[std::platform::concurrency::interface];

errset ConcurrencyError {
    Unavailable,
}

// why a wait through the runtime ended without its event
errset WaitError {
    Timeout,  // the deadline passed first
    Canceled, // the waiting unit was asked to cancel
}

// park's results
const PARK_WOKEN: i64    = 0; // woken, or the word no longer held the value
const PARK_TIMEOUT: i64  = 1; // the deadline passed
const PARK_CANCELED: i64 = 2; // the unit was asked to cancel (cancelable waits only)

// results of wait_fd_until: readiness, timeout, or cancellation
const FD_READY: i64    = 0;
const FD_TIMEOUT: i64  = 1;
const FD_CANCELED: i64 = 2;

// what a read / write through the runtime returns when the waiting unit was
// asked to cancel: -ECANCELED
const ECANCELED: i64 = 125;

interface runtime {
    // a frame for one unit whose result is `size` bytes, or 0 when there is
    // no unit of concurrency to spare
    isolated op reserve[self: runtime, size: i64] return[i64];

    // the address of a frame's result area
    isolated op slot[self: runtime, fr: i64] return[i64];

    // start code(env) in the frame; false when it could not be started, in
    // which case the frame is still reserved and the caller releases it
    isolated op launch[self: runtime, fr: i64, code: rawptr, env: rawptr] return[bool];

    // wait until the frame's unit has finished
    isolated op await[self: runtime, fr: i64];

    // ask the frame's unit to stop early (it may already have finished)
    isolated op request_cancel[self: runtime, fr: i64];

    // give a frame back; its unit has finished or never started
    isolated op release[self: runtime, fr: i64];

    // whether the unit calling this was asked to cancel (false outside one)
    isolated op cancel_requested[self: runtime] return[bool];

    // let other units run
    isolated op yield_now[self: runtime];

    // I/O through the runtime: the calling unit waits for the descriptor
    // (a task is suspended, not its thread), then the read(2) / write(2) runs.
    // buf is an address, len its byte count; the count, or -errno.
    isolated op read[self: runtime, fd: i64, buf: i64, len: i64] return[i64];
    isolated op write[self: runtime, fd: i64, buf: i64, len: i64] return[i64];

    // wait until fd is ready for the poll(2) events ev (POLLIN / POLLOUT);
    // false when the waiting unit was asked to cancel first (a task is
    // suspended meanwhile, not its thread)
    isolated op wait_fd[self: runtime, fd: i64, ev: i64] return[bool];

    // wait for fd readiness until an absolute monotonic deadline (0: none).
    // Returns FD_READY, FD_TIMEOUT, or FD_CANCELED; I/O errors are reported
    // by the nonblocking syscall that follows readiness.
    isolated op wait_fd_until[self: runtime, fd: i64, ev: i64, deadline: i64] return[i64];

    // wait at least ns nanoseconds (a task lets the others run meanwhile);
    // a unit asked to cancel wakes early
    isolated op sleep[self: runtime, ns: i64];

    /*
     * the futex of the runtime, for task-aware synchronisation (io/sync):
     * suspend the calling unit while the 32-bit word at address a holds v,
     * until unpark on a, the deadline (monotonic ns, 0 = none) or, when
     * cancelable, a cancel request. A task is suspended, not its thread.
     * PARK_WOKEN / PARK_TIMEOUT / PARK_CANCELED; spurious wake-ups allowed.
     */
    isolated op park[self: runtime, a: i64, v: i64, deadline: i64, cancelable: bool] return[i64];

    // wake up to n units parked on the word at a
    isolated op unpark[self: runtime, a: i64, n: i64];

    // wait until the frame's unit has finished or the deadline (monotonic
    // ns) passes: whether it finished
    isolated op await_until[self: runtime, fr: i64, deadline: i64] return[bool];
}

/*
 * a runtime as plain data: the interface value's two words. Unlike the
 * interface value it may be captured by an isolated closure (it holds no
 * pointer type), so a task body reaches its runtime as h.runtime[] with no
 * address juggling. The runtime it names must outlive every copy in use.
 */
store handle {
    private self_w:  i64;
    private table_w: i64;

    // the runtime the handle names
    isolated op runtime[self: handle] return[runtime] {
        @unsafe {
            mut words: array[i64, 2];
            set words[0] = self.self_w;
            set words[1] = self.table_w;
            return deref[bitcast[addr[words[0]], ptr[runtime]]];
        };
    }
}

// the sendable handle of rt
isolated func handle_of[rt: noescape runtime] return[handle] {
    @unsafe {
        expr w = bitcast[addr[rt], ptr[array[i64, 2]]];
        return handle[self_w = deref[w][0], table_w = deref[w][1]];
    };
}

// a launched computation. frame 0 means the result was computed inline and
// is in `value`.
store future[T] {
    private mut frame: i64;
    private mut value: T;
}

// run f on a frame, or inline when that fails and inline is allowed:
// the future, or frame -1 when !inline and nothing was started
private isolated func start[T][rt: noescape runtime, f: isolated closure[] return[T], inline: bool] return[future[T]] {
    @unsafe {
        mut local: future[T];
        set local.frame = 0;
        expr fr         = rt.reserve[sizeof(T) as i64];
        mut slot: i64   = bitcast[addr[local.value], i64];
        if[fr != 0] {
            set slot = rt.slot[fr];
        };
        // the environments to free once the unit has run: f's (moved into
        // run, so no other copy exists) and run's own
        expr fenv = bitcast[addr[f], ptr[interface::entry]].env;
        expr run = closure[move[f], value[slot]][] {
            expr r                              = f[];
            set deref[bitcast[slot, rawptr], T] = r;
        };
        expr e = interface::entry_of[run];
        if[fr != 0] {
            frame_set[fr, F_RUN_ENV, bitcast[e.env, i64]];
            frame_set[fr, F_FN_ENV, bitcast[fenv, i64]];
            if[rt.launch[fr, e.code, e.env]] {
                set local.frame = fr;
                return local;
            };
        };
        if[!inline] {
            if[fr != 0] {
                rt.release[fr];
            };
            interface::env_free[e.env];
            interface::env_free[fenv];
            set local.frame = 0 - 1;
            return local;
        };
        // run's body is the literal above: it only calls the isolated f
        interface::entry_call[e];
        interface::env_free[e.env];
        interface::env_free[fenv];
        if[fr != 0] {
            set local.value = deref[bitcast[slot, rawptr], T];
            rt.release[fr];
        };
        return local;
    };
}

// start for a plain (not isolated) closure: only for runtimes that run every
// unit on the calling thread (io::tasks::async_local checks that by type)
internal func start_local[T][rt: noescape runtime, f: closure[] return[T], inline: bool] return[future[T]] {
    @unsafe {
        mut local: future[T];
        set local.frame = 0;
        expr fr         = rt.reserve[sizeof(T) as i64];
        mut slot: i64   = bitcast[addr[local.value], i64];
        if[fr != 0] {
            set slot = rt.slot[fr];
        };
        // the environments to free once the unit has run: f's (moved into
        // run, so no other copy exists) and run's own
        expr fenv = bitcast[addr[f], ptr[interface::entry]].env;
        expr run = closure[move[f], value[slot]][] {
            expr r                              = f[];
            set deref[bitcast[slot, rawptr], T] = r;
        };
        expr e = interface::entry_of[run];
        if[fr != 0] {
            frame_set[fr, F_RUN_ENV, bitcast[e.env, i64]];
            frame_set[fr, F_FN_ENV, bitcast[fenv, i64]];
            if[rt.launch[fr, e.code, e.env]] {
                set local.frame = fr;
                return local;
            };
        };
        if[!inline] {
            if[fr != 0] {
                rt.release[fr];
            };
            interface::env_free[e.env];
            interface::env_free[fenv];
            set local.frame = 0 - 1;
            return local;
        };
        // run's body is the literal above: it only calls the isolated f
        interface::entry_call[e];
        interface::env_free[e.env];
        interface::env_free[fenv];
        if[fr != 0] {
            set local.value = deref[bitcast[slot, rawptr], T];
            rt.release[fr];
        };
        return local;
    };
}

// run f, concurrently when the runtime can, else inline right now
isolated func async[T][rt: noescape runtime, f: isolated closure[] return[T]] return[future[T]] {
    return start[T][rt, f, true];
}

// run f concurrently with the caller, or fail
isolated func concurrent[T][rt: noescape runtime, f: isolated closure[] return[T]] return[future[T]!ConcurrencyError] {
    expr fu = start[T][rt, f, false];
    if[fu.frame < 0] {
        return Err[ConcurrencyError.Unavailable];
    };
    return Ok[fu];
}

// wait for the result
isolated func await[T][rt: noescape runtime, fu: future[T]] return[T] {
    if[fu.frame == 0] {
        return fu.value;
    };
    rt.await[fu.frame];
    @unsafe {
        expr r = deref[bitcast[rt.slot[fu.frame], rawptr], T];
        interface::env_free[bitcast[frame_word[fu.frame, F_RUN_ENV], rawptr]];
        interface::env_free[bitcast[frame_word[fu.frame, F_FN_ENV], rawptr]];
        rt.release[fu.frame];
        return r;
    };
}

// the frame of a future (0: computed inline), for io/group
internal isolated func frame_of[T][fu: future[T]] return[i64] {
    return fu.frame;
}

// wait for the unit in frame fr and give everything back, dropping its
// result (io/group: the futures of a group are awaited type-erased)
internal isolated func finish_frame[rt: noescape runtime, fr: i64] {
    if[fr <= 0] {
        return;
    };
    rt.await[fr];
    @unsafe {
        interface::env_free[bitcast[frame_word[fr, F_RUN_ENV], rawptr]];
        interface::env_free[bitcast[frame_word[fr, F_FN_ENV], rawptr]];
    };
    rt.release[fr];
}

// request cancellation, then wait for the result (f decides how much of it
// to compute)
isolated func cancel[T][rt: noescape runtime, fu: future[T]] return[T] {
    if[fu.frame != 0] {
        rt.request_cancel[fu.frame];
    };
    return await[T][rt, fu];
}

// wait for the result for at most ns nanoseconds: Err[Timeout] leaves the
// future pending (await or cancel it later, still exactly once)
isolated func await_for[T][rt: noescape runtime, fu: future[T], ns: i64] return[T!WaitError] {
    if[fu.frame == 0] {
        return Ok[fu.value];
    };
    if[!rt.await_until[fu.frame, interface::now_ns[] + ns]] {
        return Err[WaitError.Timeout];
    };
    return Ok[await[T][rt, fu]];
}

// whether the future's result is ready (await will not wait)
isolated func is_done[T][rt: noescape runtime, fu: future[T]] return[bool] {
    if[fu.frame == 0] {
        return true;
    };
    return rt.await_until[fu.frame, 1];
}

// the monotonic clock in nanoseconds (deadlines for park / await_until)
isolated func now_ns[] return[i64] {
    return interface::now_ns[];
}

// read up to buf.len bytes from fd through the runtime: the count (0 at
// end), or -errno
isolated func read_on[rt: noescape runtime, fd: i64, buf: mut slice[u8]] return[i64] {
    if[buf.len == 0] {
        return 0;
    };
    @unsafe {
        return rt.read[fd, bitcast[addr[buf[0]], i64], buf.len as i64];
    };
}

// write buf's bytes to fd through the runtime: the count written, or -errno
isolated func write_on[rt: noescape runtime, fd: i64, buf: slice[u8]] return[i64] {
    if[buf.len == 0] {
        return 0;
    };
    @unsafe {
        return rt.write[fd, bitcast[addr[buf[0]], i64], buf.len as i64];
    };
}

const POLLIN: i64  = 1;
const POLLOUT: i64 = 4;

// wait until fd can be read without blocking: false on a cancel request
isolated func wait_readable[rt: noescape runtime, fd: i64] return[bool] {
    return rt.wait_fd[fd, POLLIN];
}

// wait until fd can be written without blocking: false on a cancel request
isolated func wait_writable[rt: noescape runtime, fd: i64] return[bool] {
    return rt.wait_fd[fd, POLLOUT];
}

// Wait for read readiness until an absolute monotonic deadline (0: no limit).
isolated func wait_readable_until[rt: noescape runtime, fd: i64, deadline: i64] return[i64] {
    return rt.wait_fd_until[fd, POLLIN, deadline];
}

// Wait for write readiness until an absolute monotonic deadline (0: no limit).
isolated func wait_writable_until[rt: noescape runtime, fd: i64, deadline: i64] return[i64] {
    return rt.wait_fd_until[fd, POLLOUT, deadline];
}

// wait at least ns nanoseconds through the runtime
isolated func sleep_on[rt: noescape runtime, ns: i64] {
    rt.sleep[ns];
}

// whether the running unit was asked to cancel
isolated func cancel_requested[rt: noescape runtime] return[bool] {
    return rt.cancel_requested[];
}

/*
 * ---- frames -----------------------------------------------------------------------------------------------
 *
 * Both implementations run a unit on one block from interface::stack_alloc:
 *
 *   0   exit word (threads: the kernel's thread-id word)
 *   8   state (tasks)
 *   16  saved context (tasks)
 *   24  cancel flag
 *   32  next link
 *   40  prev link
 *   48  owner (the implementation's state)
 *   56  entry code (tasks)
 *   64  entry environment (tasks)
 *   72  the launched closure's environment (freed by await)
 *   80  the user closure's environment (freed by await)
 *   88  wake-up deadline, monotonic ns (tasks; 0 = none)
 *   96  the word address the unit is parked on (0: not parked)
 *   104 the wake result (PARK_*) of its last wait
 *   112 the value it parked against
 *   120 1 when that wait is cancelable
 *   FRAME_HEAD  result area, then free space, then the stack down from the top
 */

const FRAME_HEAD: i64 = 128;
const F_STATE: i64    = 8;
const F_CTX: i64      = 16;
const F_CANCEL: i64   = 24;
const F_NEXT: i64     = 32;
const F_PREV: i64     = 40;
const F_OWNER: i64    = 48;
const F_CODE: i64     = 56;
const F_ENV: i64      = 64;
const F_RUN_ENV: i64  = 72;
const F_FN_ENV: i64   = 80;
const F_DEADLINE: i64 = 88;
const F_WADDR: i64    = 96;
const F_WRES: i64     = 104;
const F_WVAL: i64     = 112;
const F_WCANCEL: i64  = 120;

// a fresh frame of `size` bytes able to hold a `res`-byte result (header
// cleared), or 0
// unsafe: the frame is raw memory the caller must release with frame_free
internal isolated @unsafe func frame_new[size: i64, res: i64] return[i64] {
    if[res > size / 4] {
        return 0;
    };
    expr low = interface::stack_alloc[size];
    if[interface::failed[low]] {
        return 0;
    };
    // anonymous memory is zeroed: the header starts cleared
    return low;
}

// clear a reused frame's header (as frame_new hands it out)
// unsafe: fr must be a frame no unit uses
internal isolated @unsafe func frame_clear[fr: i64] {
    over[i = 0 until FRAME_HEAD / 8] {
        set deref[bitcast[fr + i * 8, rawptr], i64] = 0;
    };
}

// unsafe: the frame must not be in use
internal isolated @unsafe func frame_free[fr: i64, size: i64] {
    interface::stack_release[fr, size];
}

/*
 * a task's copy of the runtime's per-thread error state (Zork's trace,
 * onerror rows, caller site) lives in its frame past the result area, so a
 * task that suspends between raising an error and reporting it keeps its
 * own rows on whichever thread it resumes. The scheduler calls task_state_in
 * before it runs a task and task_state_out when it switched back.
 */
internal isolated func task_state_at[fr: i64, size: i64] return[i64] {
    return (fr + FRAME_HEAD + size / 4 + 15) & (0 - 16);
}

// a fresh task's state: empty (frames are reused, so it is cleared)
// unsafe: fr must be a frame of `size` bytes no task runs on
internal isolated @unsafe func task_state_clear[fr: i64, size: i64] {
    expr n = interface::zork_state_size[];
    expr a = task_state_at[fr, size];
    over[i = 0 until n / 8] {
        set deref[bitcast[a + i * 8, rawptr], i64] = 0;
    };
}

// unsafe: fr must be a frame of `size` bytes about to run / just switched out
internal isolated @unsafe func task_state_swap[fr: i64, size: i64] {
    if[interface::zork_state_size[] > 0] {
        interface::zork_state_swap[bitcast[task_state_at[fr, size], rawptr]];
    };
}

// unsafe: fr must be a live frame
internal isolated @unsafe func frame_word[fr: i64, off: i64] return[i64] {
    return deref[bitcast[fr + off, rawptr], i64];
}

// unsafe: fr must be a live frame
internal isolated @unsafe func frame_set[fr: i64, off: i64, v: i64] {
    set deref[bitcast[fr + off, rawptr], i64] = v;
}
