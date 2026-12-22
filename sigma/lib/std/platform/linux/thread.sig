/*
 * std/platform/linux/thread — native threads on Linux (libsig platform): the
 * Linux backend of thread_start / thread_wait_exit in
 * std/platform/concurrency/interface.
 *
 * A thread runs on a block of memory the caller provides (interface's
 * stack_alloc). The block's first word is the exit word: the kernel stores
 * the thread id there at start (CLONE_PARENT_SETTID) and clears it, waking
 * futex waiters, when the thread exits (CLONE_CHILD_CLEARTID). The stack
 * grows down from the block's top. The start shim itself is linux/clone.
 */

mode[functional];

use[std::platform::linux::clone];
use[std::platform::linux::futex];
use[std::platform::atomic::ops];
use[std::platform::syscall::calls];

/*
 * start code(env) on the block [low, low + size); the thread id, or -errno.
 * When the program has thread-local storage, the thread's copy takes the
 * top of the block (the runtime fills it) and the stack grows down below it.
 * With the C library linked, the thread is the C library's (pthread_create,
 * runtime/thread_libc.sigil): it owns the thread pointer and the TLS, and
 * runs the thread on the block (its stack, with the C library's thread
 * descriptor at the top); wait_exit then joins it before the block is freed.
 */
// unsafe: starts code(env) on caller-owned memory; the block must outlive the thread
internal isolated @unsafe func start[low: i64, size: i64, code: rawptr, env: rawptr] return[i64] {
    mt_on[]; // from here on the heaps lock (runtime/sigma_rt.sigil: __sigma_mt)
    if[libc_threads[] != 0] {
        return libc_start[low, size, bitcast[code, i64], bitcast[env, i64]];
    };
    expr word = bitcast[low, rawptr];
    expr need = tls_size[];
    if[need == 0] {
        return clone::clone_start[clone::THREAD_FLAGS, bitcast[low + size, rawptr], word, 0, code, env];
    };
    expr area = (low + size - need) & (0 - 16);
    if[area - low < size / 2] {
        return 0 - 12; // ENOMEM: no room left for a stack
    };
    expr tp = tls_place[area];
    return clone::clone_start[clone::THREAD_FLAGS | clone::SETTLS, bitcast[area, rawptr], word, tp, code, env];
}

// mark the program multi-threaded (before the first clone; never undone)
isolated effect[none] func mt_on[] = @sigil {
    call void @__sigma_mt_on()
    ret void
};

// 1 when the program links the C library (the driver picks the runtime file)
isolated effect[none] func libc_threads[] return[i64] = @sigil {
    %n = call i64 @__sigma_thread_libc()
    ret i64 %n
};

isolated effect[thread] func libc_start[low: i64, size: i64, code: i64, env: i64] return[i64] = @sigil {
    %l = arg low
    %z = arg size
    %c = arg code
    %e = arg env
    %cp = bitcast i64 %c to ptr(void)
    %ep = bitcast i64 %e to ptr(void)
    %t = call i64 @__sigma_thread_libc_start(i64 %l, i64 %z, ptr(void) %cp, ptr(void) %ep)
    ret i64 %t
};

isolated effect[thread] func libc_join[low: i64] = @sigil {
    %l = arg low
    call void @__sigma_thread_libc_join(i64 %l)
    ret void
};

// bytes the runtime needs for a thread's thread-local area (0: none)
isolated effect[none] func tls_size[] return[i64] = @sigil {
    %n = call i64 @__sigma_tls_size()
    ret i64 %n
};

// fill the area at a; the new thread's thread pointer
isolated effect[none] func tls_place[a: i64] return[i64] = @sigil {
    %a = arg a
    %t = call i64 @__sigma_tls_place(i64 %a)
    ret i64 %t
};

// block until the thread started on the block at low has exited
// unsafe: reads the exit word of a block the caller must still own
internal isolated @unsafe func wait_exit[low: i64] {
    if[libc_threads[] != 0] {
        // the thread runs on the block: the C library must be done with it
        libc_join[low];
        return;
    };
    limit {
        expr v = ops::load32_acquire[low];
        if[v == 0] {
            break;
        };
        futex::wait32[bitcast[low, rawptr], v];
    };
}

// the calling thread's id: the value start's exit word holds while it runs
internal isolated func self_id[] return[i64] {
    return calls::sys_gettid[];
}
