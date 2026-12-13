/*
 * std/platform/linux/signal — signals on the raw rt_sigaction interface
 * (libsig platform), after musl's src/signal/. The kernel's struct
 * sigaction differs by architecture: amd64 and arm64 carry a restorer (the
 * stub a handler returns through, arch::sigreturn_stub) and set
 * SA_RESTORER; rv64 has none and the kernel supplies the return. The layout
 * offsets come from std/platform/linux/select, so this file is the same for
 * all three.
 *
 *   signal::set_handler[SIGUSR1, handler, 0, 0, 0]     handler: func[i64] return[void]
 *   signal::set_info_handler[SIGSEGV, h, 0, 0]        h: isolated func[i64, ptr[siginfo], ptr[ucontext]] return[void]
 *
 * A signal mask is a u64 as i64: bit n-1 is signal n (sigset_add / sigset_has).
 * Results are 0 / a value, or -errno.
 */

mode[functional];

use[std::platform::linux::consts];
use[std::platform::linux::select];
use[std::platform::linux::arch];
use[std::platform::syscall::calls];
use[std::platform::syscall::errno];
use[std::platform::virtual_memory::mapping];

const SIG_DFL: i64 = 0;
const SIG_IGN: i64 = 1;

// ---- signal sets -------------------------------------------------------------------------------

pure func sigset_empty[] return[i64] {
    return 0;
}

pure func sigset_full[] return[i64] {
    return 0 - 1;
}

pure func sigset_add[sigs: i64, sig: i64] return[i64] {
    return sigs | (1 << (sig - 1));
}

pure func sigset_del[sigs: i64, sig: i64] return[i64] {
    return sigs & ~(1 << (sig - 1));
}

pure func sigset_has[sigs: i64, sig: i64] return[bool] {
    return (sigs & (1 << (sig - 1))) != 0;
}

// ---- sigaction -------------------------------------------------------------------------------------

// install the handler at the code address `code` (or SIG_DFL / SIG_IGN) for
// sig; the previous action goes to the k_sigaction at old (0: not wanted)
private isolated @unsafe func set_action[sig: i64, code: i64, flags: i64, mask: i64, old: i64] return[i64] {
    mut act: array[i64, 4];
    set act[0]                                                              = 0;
    set act[1]                                                              = 0;
    set act[2]                                                              = 0;
    set act[3]                                                              = 0;
    expr base_at                                                            = bitcast[addr[act[0]], i64];
    set deref[bitcast[base_at + select::KSIGACTION_HANDLER[], rawptr], i64] = code;
    mut fl                                                                  = flags;
    if[select::KSIGACTION_NEEDS_RESTORER[] != 0 && code > 1] {
        set fl                                                                   = fl | select::SA_RESTORER[];
        set deref[bitcast[base_at + select::KSIGACTION_RESTORER[], rawptr], i64] = bitcast[arch::sigreturn_stub, i64];
    };
    set deref[bitcast[base_at + select::KSIGACTION_FLAGS[], rawptr], i64] = fl;
    set deref[bitcast[base_at + select::KSIGACTION_MASK[], rawptr], i64]  = mask;
    return calls::sys_rt_sigaction[sig, base_at, old, 8];
}

// install an isolated handler: it can touch no mutable global and call only
// isolated code, so a signal arriving at any point cannot race with the
// program's own state
isolated func set_handler[sig: i64, handler: isolated func[i64] return[void], flags: i64, mask: i64] return[i64] {
    @unsafe {
        return set_action[sig, bitcast[handler, i64], flags, mask, 0];
    };
}

// a handler of any kind, which may read and write plain globals: the program is
// responsible for the races with the code it interrupts. Prefer set_handler with
// an isolated handler that shares state through a store[sync] global.
// unsafe: platform boundary: the handler runs asynchronously and may race with the interrupted code
internal isolated @unsafe func set_handler_raw[
    sig: i64,
    handler: func[i64] return[void],
    flags: i64,
    mask: i64,
    old: i64,
] return[i64] {
    return set_action[sig, bitcast[handler, i64], flags, mask, old];
}

// a handler that also receives the siginfo and the interrupted context, as raw addresses
// unsafe: platform boundary: the handler runs asynchronously and receives raw kernel structures
internal isolated @unsafe func set_info_handler_raw[
    sig: i64,
    handler: func[i64, i64, i64] return[void],
    flags: i64,
    mask: i64,
    old: i64,
] return[i64] {
    return set_action[sig, bitcast[handler, i64], flags | consts::SA_SIGINFO, mask, old];
}

isolated func set_default[sig: i64] return[i64] {
    @unsafe {
        return set_action[sig, SIG_DFL, 0, 0, 0];
    };
}

isolated func set_ignore[sig: i64] return[i64] {
    @unsafe {
        return set_action[sig, SIG_IGN, 0, 0, 0];
    };
}

// ---- masks and delivery -----------------------------------------------------------------------------

// change the blocked set (how: SIG_BLOCK 0, SIG_UNBLOCK 1, SIG_SETMASK 2);
// the previous mask is stored at old (0: not wanted)
// unsafe: integer address parameter 'old' has no typed provenance
internal isolated @unsafe func set_mask_old[how: i64, sigs: i64, old: i64] return[i64] {
    mut s: array[i64, 1];
    set s[0] = sigs;
    return calls::sys_rt_sigprocmask[how, bitcast[addr[s[0]], i64], old, 8];
}

// change the blocked set without reading the previous one
isolated func set_mask[how: i64, sigs: i64] return[i64] {
    @unsafe {
        return set_mask_old[how, sigs, 0];
    };
}

// the signals raised while blocked and not yet delivered: stored at out (8 bytes)
// unsafe: integer address parameter 'out' has no typed provenance
internal isolated @unsafe func pending_set[out: i64] return[i64] {
    return calls::sys_rt_sigpending[out, 8];
}

// the pending set as a signal mask (see sigset_has), or a negative errno
isolated func pending[] return[i64] {
    mut s: array[i64, 1];
    set s[0] = 0;
    @unsafe {
        expr r = pending_set[bitcast[addr[s[0]], i64]];
        if[r < 0] {
            return r;
        };
    };
    return s[0];
}

isolated func kill[pid: i64, sig: i64] return[i64] {
    return calls::sys_kill[pid, sig];
}

isolated func tgkill[tgid: i64, tid: i64, sig: i64] return[i64] {
    return calls::sys_tgkill[tgid, tid, sig];
}

// deliver sig to the calling thread
isolated func raise[sig: i64] return[i64] {
    return calls::sys_tgkill[calls::sys_getpid[], calls::sys_gettid[], sig];
}

// ---- alternate stack ------------------------------------------------------------------------------------

// handlers marked SA_ONSTACK run on this stack: ss_sp, ss_flags (+pad), ss_size
// unsafe: integer address parameter 'stack' has no typed provenance
internal isolated @unsafe func set_alt_stack[stack: i64, bytes_n: i64, old: i64] return[i64] {
    mut ss: array[i64, 3];
    set ss[0] = stack;
    set ss[1] = 0;
    set ss[2] = bytes_n;
    return calls::sys_sigaltstack[bitcast[addr[ss[0]], i64], old];
}

isolated func disable_alt_stack[] return[i64] {
    @unsafe {
        mut ss: array[i64, 3];
        set ss[0] = 0;
        set ss[1] = consts::SS_DISABLE;
        set ss[2] = 0;
        return calls::sys_sigaltstack[bitcast[addr[ss[0]], i64], 0];
    };
}

// ---- the interrupted context (the third argument of an info handler) --------------------------------------

// unsafe: integer address parameter 'uc' has no typed provenance
internal isolated @unsafe func context_pc_at[uc: i64] return[i64] {
    return deref[bitcast[uc + select::MCONTEXT_PC[], rawptr], i64];
}

// unsafe: integer address parameter 'uc' has no typed provenance
internal isolated @unsafe func context_sp_at[uc: i64] return[i64] {
    return deref[bitcast[uc + select::MCONTEXT_SP[], rawptr], i64];
}

/*
 * ---- typed views of what the kernel hands a handler -------------------------------------------------------------
 *
 * An info handler receives pointers to the kernel's siginfo and ucontext. These
 * stores are views large enough for every field read here (siginfo is 128 bytes;
 * a ucontext view covers the machine context of all three targets), so any
 * instance, real or not, can be read in bounds.
 */

store siginfo {
    data_: array[u8, 128];
}

store ucontext {
    data_: array[u8, 1024];
}

// si_signo
isolated func si_signo[si: noescape ptr[siginfo]] return[i64] {
    @unsafe {
        return deref[bitcast[bitcast[si, i64], rawptr], i32] as i64;
    };
}

// si_code: why the signal was sent (SI_USER, SI_TKILL, a fault code, ...)
isolated func si_code[si: noescape ptr[siginfo]] return[i64] {
    @unsafe {
        return deref[bitcast[bitcast[si, i64] + 8, rawptr], i32] as i64;
    };
}

// si_pid for a signal sent by kill / tkill, or the faulting address for a fault
isolated func si_value[si: noescape ptr[siginfo]] return[i64] {
    @unsafe {
        return deref[bitcast[bitcast[si, i64] + 16, rawptr], i64];
    };
}

// the interrupted program counter and stack pointer
isolated func context_pc[uc: noescape ptr[ucontext]] return[i64] {
    @unsafe {
        return context_pc_at[bitcast[uc, i64]];
    };
}

isolated func context_sp[uc: noescape ptr[ucontext]] return[i64] {
    @unsafe {
        return context_sp_at[bitcast[uc, i64]];
    };
}

// install an isolated info handler: it sees typed siginfo / ucontext and can
// touch no mutable global
isolated func set_info_handler[
    sig: i64,
    handler: isolated func[i64, ptr[siginfo], ptr[ucontext]] return[void],
    flags: i64,
    mask: i64,
] return[i64] {
    @unsafe {
        return set_action[sig, bitcast[handler, i64], flags | consts::SA_SIGINFO, mask, 0];
    };
}

// give the calling thread an alternate signal stack of at least bytes_n bytes.
// The stack is allocated here and kept for the life of the thread (never
// unmapped), so a handler running on it cannot find it gone.
func enable_alt_stack[bytes_n: i64] return[i64] {
    @unsafe {
        expr stack = mapping::map_anon[mapping::round_up[bytes_n], mapping::RW];
        if[errno::is_error[stack]] {
            return stack;
        };
        return set_alt_stack[stack, mapping::round_up[bytes_n], 0];
    };
}
