/*
 * std/platform/linux/auxv — the auxiliary vector the kernel hands every
 * process (libsig platform), after musl's getauxval: (type, value) pairs
 * with the page size, hardware capabilities, the AT_RANDOM bytes, the vDSO
 * base and so on.
 *
 * The kernel puts it on the initial stack after argv's and envp's NULLs,
 * and the runtime records argv before main runs (__sigma_args_set), so `get`
 * walks past them to the pairs: no system call, no /proc. Before argv is
 * recorded it reads /proc/self/auxv instead. `get` is `isolated`.
 *
 *   auxv::get[consts::AT_PAGESZ]     4096 (arm64 may report 16384 or 65536)
 *   auxv::hwcap[]                    ELF_HWCAP: arm64 feature bits, rv64 ISA letters, x86 cpuid(1).edx
 */

mode[functional];

use[std::platform::linux::consts];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];

const AUXV_BYTES: i64 = 1024;

// argc and argv as the runtime recorded them (0 before main)
isolated effect[env] func argc_rt[] return[i64] = @sigil {
    %r = call i64 @__sigma_argc()
    ret i64 %r
};

isolated effect[env] func argv_ptr[] return[rawptr] = @sigil {
    %p = call ptr(ptr(u8)) @__sigma_argv()
    %q = bitcast ptr(ptr(u8)) %p to ptr(void)
    ret ptr(void) %q
};

// the value for an auxv type, or 0 when the kernel did not supply it
// unsafe: platform boundary: raw syscall, ABI or kernel structure layout
internal isolated @unsafe func get[kind: i64] return[i64] {
    // the pointer converts at the target's width (book 7.9)
    expr argv = bitcast[argv_ptr[], i64];
    if[argv != 0] {
        // argv[argc] is NULL, envp follows up to its NULL, then the pairs
        mut p = argv + (argc_rt[] + 1) * 8;
        limit[deref[bitcast[p, rawptr], i64] != 0] {
            set p += 8;
        };
        set p += 8;
        limit[deref[bitcast[p, rawptr], i64] != 0][p += 16] {
            if[deref[bitcast[p, rawptr], i64] == kind] {
                return deref[bitcast[p + 8, rawptr], i64];
            };
        };
        return 0;
    };
    mut buf: array[i64, 128];
    expr fd = posix::open[bitcast["/proc/self/auxv\0".data, i64], 0, 0];
    if[fd < 0] {
        return 0;
    };
    expr n = calls::sys_read[fd, bitcast[addr[buf[0]], i64], AUXV_BYTES];
    calls::sys_close[fd];
    if[n < 16] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i + 1 < n / 8][i += 2] {
        if[buf[i] == 0] {
            return 0;
        };
        if[buf[i] == kind] {
            return buf[i + 1];
        };
    };
    return 0;
}

// clock ticks per second (sysconf(_SC_CLK_TCK))
// unsafe: platform boundary: raw syscall, ABI or kernel structure layout
internal isolated @unsafe func clock_ticks[] return[i64] {
    return get[consts::AT_CLKTCK];
}

// the address of the 16 random bytes the kernel put on the stack
// unsafe: platform boundary: raw syscall, ABI or kernel structure layout
internal isolated @unsafe func random_bytes_addr[] return[i64] {
    return get[consts::AT_RANDOM];
}
