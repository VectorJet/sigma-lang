/*
 * std/platform/linux/futex — futex(2) wait and wake on a 32-bit word, and
 * sched_yield (libsig platform). The Linux backend of park / unpark /
 * yield_now in std/platform/concurrency/interface; nothing above platform
 * should use this module directly.
 *
 * All are effect[none]: waiting for another thread is part of using a lock,
 * not a capability. Starting a thread (clone.sig) is effect[thread].
 */

mode[functional];

// sleep while the 32-bit word at w holds v; returns when woken, when the
// word differs, or on a signal (callers re-check their condition)
isolated effect[none] func wait32[w: rawptr, v: i64] = @sigil {
    %w = arg w
    %v = arg v
    syscall futex ptr(void) %w, 0, %v, 0
    ret void
};

// sleep while the 32-bit word at w holds v, at most until the absolute
// CLOCK_MONOTONIC time in the timespec at ts (FUTEX_WAIT_BITSET); 0 when
// woken, -ETIMEDOUT (-110) at the deadline, another -errno otherwise
isolated effect[none] func wait32_until[w: rawptr, v: i64, ts: i64] return[i64] = @sigil {
    %w = arg w
    %v = arg v
    %t = arg ts
    %r = syscall futex ptr(void) %w, 9, %v, %t, 0, 4294967295
    ret i64 %r
};

// wake up to n sleepers on the word at w
isolated effect[none] func wake[w: rawptr, n: i64] = @sigil {
    %w = arg w
    %n = arg n
    syscall futex ptr(void) %w, 1, %n
    ret void
};

// give up the processor to another runnable thread
isolated effect[none] func yield_now[] = @sigil {
    syscall sched_yield
    ret void
};
