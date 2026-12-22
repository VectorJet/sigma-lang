/*
 * std/platform/concurrency/interface — the contract between libsig and an
 * operating system's concurrency mechanisms (libsig platform).
 *
 * Everything above platform (std::sync, the task runtime) reaches threads,
 * parking and thread stacks only through here; no OS module leaks past it.
 * A backend supplies:
 *
 *   freestanding[]                 true on a target with no operating system
 *                                  (arm32: the GBA); then has_threads[] is false
 *   has_threads[]                  whether thread_start can work at all
 *   stack_alloc / stack_release    the memory block a thread (or a stackful
 *                                  task) runs on
 *   thread_start                   run an entry (code, env) on a block
 *   thread_wait_exit               block until that thread has exited (join)
 *   yield_now                      give the processor to another thread
 *   park / unpark                  sleep while a 32-bit word holds a value;
 *                                  wake sleepers on it (spurious wakeups allowed)
 *   park_until                     park with a monotonic deadline
 *   now_ns                         the monotonic clock
 *   thread_self                    the calling thread's id (thread_start's
 *                                  result for a thread it started)
 *
 * Stackful tasks switch stacks within one thread; that depends on the CPU,
 * not the OS, so it is concurrency/context, re-exported here:
 *
 *   HAS_TASKS                      1: task_start / task_swap work on every target
 *                                  (amd64, arm64, rv64, arm32)
 *   task_start / task_swap         run a closure on a new stack / resume one
 *
 * Two backends: Linux (linux/thread, linux/futex, linux/clone, mmap for
 * stacks) and freestanding (the GBA): no threads (thread_start fails with
 * -ENOSYS), stacks from the runtime heap (__sigma_alloc / __sigma_free),
 * parking a no-op (there is nobody else to wait for), the clock from the
 * runtime's free-running timer. The language selects code per CPU (@asm),
 * so the backend is chosen by freestanding[], which is per CPU too: arm32
 * means the GBA. Code above platform asks freestanding[] / has_threads[],
 * never the CPU.
 *
 * Thread termination: a thread ends by returning from its entry; there is no
 * way to stop another thread (cancellation is cooperative, above platform).
 */

mode[functional];

use[std::platform::linux::thread];
use[std::platform::linux::futex];
use[std::platform::virtual_memory::mapping];
use[std::platform::syscall::errno];
use[std::platform::concurrency::context];
use[std::platform::syscall::calls];

const HAS_TASKS: i64 = 1;

// no operating system under this program (the GBA)
isolated func freestanding[] return[bool] = @asm x86_64 {
    xor eax, eax
};

isolated func freestanding[] return[bool] = @asm aarch64 {
    mov x0, #0
};

isolated func freestanding[] return[bool] = @asm riscv64 {
    li a0, 0
};

isolated func freestanding[] return[bool] = @asm arm32 {
    mov r0, #1
};

// whether native threads can be started here
isolated func has_threads[] return[bool] {
    return !freestanding[];
}

// the runtime's free-running clock in ticks of 1 / 16384 s (the GBA's timer 3,
// extended past its 16-bit wrap by the runtime); 0 on other targets
isolated func board_ticks[] return[i64] = @asm x86_64 {
    xor eax, eax
};

isolated func board_ticks[] return[i64] = @asm aarch64 {
    mov x0, #0
};

isolated func board_ticks[] return[i64] = @asm riscv64 {
    li a0, 0
};

isolated func board_ticks[] return[i64] = @asm arm32 {
    push {r4, lr}
    bl __gba_clock_ticks
    pop {r4, lr}
};

// a block from the runtime heap (zeroed), for a freestanding target's stacks
isolated func heap_block[size: i64] return[i64] {
    @unsafe {
        return bitcast[heap_alloc[size], i64];
    };
}

isolated effect[alloc] func heap_alloc[size: i64] return[rawptr] = @sigil {
    %n = arg size
    %p = call ptr(void) @__sigma_alloc(i64 %n)
    ret ptr(void) %p
};

// the default size of a thread's block (stack plus its exit word)
const STACK_SIZE: i64 = 262144;

// an entry point: a closure value's two words, code and environment
// (sigil's @clo). Split a closure with `entry_of`.
store entry {
    code: rawptr;
    env:  rawptr;
}

// the code and environment words of a closure of no arguments
// unsafe: reinterprets a closure value as its raw code and environment words; the closure must outlive any thread started on it
isolated @unsafe func entry_of[f: closure[] return[void]] return[entry] {
    return deref[bitcast[addr[f], ptr[entry]]];
}

// a fresh block of `size` bytes: its address, or -errno
// unsafe: returns raw memory the caller owns and must release exactly once
isolated @unsafe func stack_alloc[size: i64] return[i64] {
    if[freestanding[]] {
        return heap_block[size];
    };
    return mapping::map_anon[size, mapping::RW];
}

// unsafe: frees a block; nothing (no running thread) may still use it
isolated @unsafe func stack_release[low: i64, size: i64] {
    if[freestanding[]] {
        env_free[bitcast[low, rawptr]];
        return;
    };
    mapping::unmap[low, size];
}

// run e on a new thread whose block is [low, low + size); the thread's id
// (> 0), or -errno. The block must stay allocated until thread_wait_exit
// has returned for it.
// unsafe: runs raw code on caller-owned memory with no ownership or isolation checks
isolated @unsafe func thread_start[low: i64, size: i64, e: entry] return[i64] {
    if[freestanding[]] {
        return 0 - 38; // ENOSYS
    };
    return thread::start[low, size, e.code, e.env];
}

// block until the thread started on the block at low has exited
// unsafe: reads the exit word of a block the caller must still own
isolated @unsafe func thread_wait_exit[low: i64] {
    if[freestanding[]] {
        return;
    };
    thread::wait_exit[low];
}

isolated func yield_now[] {
    if[freestanding[]] {
        return;
    };
    futex::yield_now[];
}

// sleep while the 32-bit word at address a holds v
// unsafe: waits on a raw address; the word must stay valid while parked
isolated @unsafe func park[a: i64, v: i64] {
    if[freestanding[]] {
        return; // nobody else runs: a spurious wake-up
    };
    futex::wait32[bitcast[a, rawptr], v];
}

// sleep while the 32-bit word at a holds v, at most until `deadline` (the
// monotonic clock in ns; 0 = no deadline): false when the deadline passed
// (spurious wakeups allowed: callers re-check their condition)
// unsafe: waits on a raw address; the word must stay valid while parked
isolated @unsafe func park_until[a: i64, v: i64, deadline: i64] return[bool] {
    if[freestanding[]] {
        return deadline == 0 || now_ns[] < deadline;
    };
    if[deadline == 0] {
        futex::wait32[bitcast[a, rawptr], v];
        return true;
    };
    mut ts: array[i64, 2];
    set ts[0] = deadline / 1000000000;
    set ts[1] = deadline % 1000000000;
    expr r    = futex::wait32_until[bitcast[a, rawptr], v, bitcast[addr[ts[0]], i64]];
    return r != 0 - 110;
}

// the monotonic clock in nanoseconds
isolated func now_ns[] return[i64] {
    if[freestanding[]] {
        // ticks * 10^9 / 2^14 = ticks * 1953125 / 32 (10^9 = 2^9 * 1953125)
        return board_ticks[] *% 1953125 / 32;
    };
    @unsafe {
        mut ts: array[i64, 2];
        calls::sys_clock_gettime[1, bitcast[addr[ts[0]], i64]];
        return ts[0] * 1000000000 + ts[1];
    };
}

// wake up to n sleepers parked on the word at address a
// unsafe: wakes waiters on a raw address
isolated @unsafe func unpark[a: i64, n: i64] {
    if[freestanding[]] {
        return;
    };
    futex::wake[bitcast[a, rawptr], n];
}

// true when a stack_alloc / thread_start result is a failure
isolated func failed[r: i64] return[bool] {
    return r <= 0 || errno::is_error[r];
}

// the calling thread's id
isolated func thread_self[] return[i64] {
    if[freestanding[]] {
        return 1;
    };
    return thread::self_id[];
}

// save the running context into the word at `save`, then on the stack whose
// top is `top` run e and then fin; fin must switch away and never return
// unsafe: runs raw code on caller-owned memory; see context::ctx_start
isolated @unsafe func task_start[save: i64, top: i64, e: entry, fin: entry] {
    context::ctx_start[bitcast[save, rawptr], top, e.code, e.env, fin.code, fin.env];
}

// save the running context into the word at `save`, resume the context `to`
// unsafe: `to` must be a saved context that has not been resumed since
isolated @unsafe func task_swap[save: i64, to: i64] {
    context::ctx_swap[bitcast[save, rawptr], to];
}

// run e now, on the calling stack
// unsafe: runs raw code; the caller vouches for its effects
isolated @unsafe func entry_call[e: entry] {
    context::ctx_call[e.code, e.env];
}

// bytes of the runtime's per-thread error state (Zork's trace, onerror
// rows, caller site) a stackful task keeps a copy of; 0 when the runtime
// keeps none
isolated effect[none] func zork_state_size[] return[i64] = @sigil {
    %n = call i64 @__sigma_zork_state_size()
    ret i64 %n
};

// exchange the calling thread's live error state with the area at a
// unsafe: a must be zork_state_size[] writable bytes
isolated @unsafe effect[none] func zork_state_swap[a: rawptr] = @sigil {
    %p = arg a
    call void @__sigma_zork_state_swap(ptr(u8) %p)
    ret void
};

// give back a closure environment (an entry's env word) to the runtime heap;
// null is ignored. A closure's environment belongs to the closure value: free
// it only when no copy of that value can run again.
// unsafe: frees memory the caller vouches nothing still uses
isolated @unsafe effect[alloc] func env_free[env: rawptr] = @sigil {
    %p = arg env
    call void @__sigma_free(ptr(void) %p)
    ret void
};
