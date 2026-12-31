/*
 * std/sync/thread — threads (book 5.13, 25.5.8), portable: everything
 * OS-specific is behind std/platform/concurrency/interface.
 *
 * spawn allocates one block per thread (its stack, plus the exit word join
 * waits on) and starts the closure on it. The thread runs an isolated closure
 * (book 5.13: sendable captures, no mutable globals), so data reaches it
 * only by transfer. Locks and condition variables are std/sync/mutex.
 */

mode[functional];

use[std::platform::concurrency::interface];
use[std::platform::syscall::errno];

// why a thread could not be started
errset ThreadError {
    Unsupported; // the target has no native threads (available[] is false)
    OutOfMemory; // no memory for the thread's block
    Resource;    // the system refused another thread (EAGAIN, limits)
    Other;
}

// kept for callers that split closures themselves; same layout as
// interface::entry
store clo_parts {
    code: rawptr;
    env:  rawptr;
}

const THREAD_BLOCK: i64 = interface::STACK_SIZE;

// a running thread: join takes it. The block address is a private field, so
// a handle can only come from spawn (a value <= 0 is a failed spawn: the
// negative errno, or 0)
store thread {
    private block: i64;
}

// a handle naming no thread, for slots not in use: join ignores it
isolated func idle[] return[thread] {
    return thread[block = 0];
}

// whether this target runs native threads at all: when false, try_spawn
// always fails with Unsupported (use io::tasks for concurrency there)
isolated func available[] return[bool] {
    return interface::has_threads[];
}

// the size of the block (stack and exit word) each thread gets
isolated func stack_size[] return[i64] {
    return THREAD_BLOCK;
}

// the ThreadError for a failed spawn's raw result (a negative errno)
isolated func error_of[r: i64] return[ThreadError] {
    if[r == 0 - errno::ENOMEM] {
        return ThreadError.OutOfMemory;
    };
    if[r == 0 - errno::EAGAIN || r == 0 - errno::EPERM] {
        return ThreadError.Resource;
    };
    if[r == 0 - errno::ENOSYS] {
        return ThreadError.Unsupported;
    };
    return ThreadError.Other;
}

// run f on a new thread: the handle join takes, or why it could not start
func try_spawn[f: isolated closure[] return[void]] return[thread!ThreadError] {
    if[!interface::has_threads[]] {
        return Err[ThreadError.Unsupported];
    };
    @unsafe {
        expr low = interface::stack_alloc[THREAD_BLOCK];
        if[interface::failed[low]] {
            if[low < 0] {
                return Err[error_of[low]];
            };
            return Err[ThreadError.OutOfMemory];
        };
        expr e   = deref[bitcast[addr[f], ptr[interface::entry]]];
        expr tid = interface::thread_start[low, THREAD_BLOCK, e];
        if[tid < 0] {
            interface::stack_release[low, THREAD_BLOCK];
            return Err[error_of[tid]];
        };
        return Ok[thread[block = low]];
    };
}

// whether a handle from spawn names a started thread (spawn's failures are
// handles join ignores; try_spawn reports them as a ThreadError instead)
isolated func started[t: thread] return[bool] {
    return t.block > 0;
}

// run f on a new thread; the handle join takes. On failure the handle is
// one join ignores and started[] rejects: prefer try_spawn, which says why.
func spawn[f: isolated closure[] return[void]] return[thread] {
    @unsafe {
        if[!interface::has_threads[]] {
            return thread[block = 0 - 1];
        };
        expr low = interface::stack_alloc[THREAD_BLOCK];
        if[interface::failed[low]] {
            return thread[block = 0 - 1];
        };
        expr e   = deref[bitcast[addr[f], ptr[interface::entry]]];
        expr tid = interface::thread_start[low, THREAD_BLOCK, e];
        if[tid < 0] {
            interface::stack_release[low, THREAD_BLOCK];
            return thread[block = tid];
        };
        return thread[block = low];
    };
}

// wait until the thread has exited, then free its block
func join[t: thread] {
    @unsafe {
        if[t.block <= 0] {
            return;
        };
        interface::thread_wait_exit[t.block];
        interface::stack_release[t.block, THREAD_BLOCK];
    };
}
