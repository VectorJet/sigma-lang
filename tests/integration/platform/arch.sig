// platform/linux: per-target constants and layouts, the thread pointer,
// context save/restore, struct stat through its per-arch offsets, and signals
// (rt_sigaction with and without a restorer, SA_SIGINFO + ucontext, masks,
// pending, alternate stacks).
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::platform::syscall::errno];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::platform::linux::consts];
use[std::platform::linux::select];
use[std::platform::linux::arch];
use[std::platform::linux::kstat];
use[std::platform::linux::signal];

mut g_hits: i64 = 0;
mut g_last: i64 = 0;
mut g_info_sig: i64 = 0;
mut g_info_pid: i64 = 0;
mut g_info_sp: i64 = 0;
mut g_info_pc: i64 = 0;
mut g_stack_probe: i64 = 0;
mut g_passes: i64 = 0;   // a global: locals changed after context_save are unspecified

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

func on_signal[sig: i64] {
    set g_hits += 1;
    set g_last = sig;
}

@unsafe func on_info[sig: i64, info: i64, uc: i64] {
    set g_info_sig = deref[bitcast[info, rawptr], i32] as i64;          // si_signo
    set g_info_pid = deref[bitcast[info + 16, rawptr], i32] as i64;     // si_pid (SI_TKILL / SI_USER)
    set g_info_sp = signal::context_sp_at[uc];
    set g_info_pc = signal::context_pc_at[uc];
    set g_hits += 1;
}

@unsafe func on_altstack[sig: i64] {
    mut probe: i64 = 0;
    set g_stack_probe = bitcast[addr[probe], i64];
    set g_hits += 1;
}

// a few frames deep, then back to the context_save
@unsafe func jump_back[buf: i64, depth: i64] {
    if[depth == 0] {
        arch::context_restore[buf, 42];
    } else {
        jump_back[buf, depth - 1];
    };
}

@unsafe func main[] {
    // ---- the machine, from uname ----
    mut un: array[u8, 390];
    check[calls::sys_uname[bitcast[addr[un[0]], i64]] == 0, "uname"];
    expr m0 = un[260];
    expr is_amd64 = m0 == 120;          // "x86_64"
    expr is_arm64 = m0 == 97;           // "aarch64"

    // ---- constants selected for the target ----
    check[consts::O_CREAT == 64 && consts::O_NONBLOCK == 2048 && consts::O_CLOEXEC == 524288, "shared O_* flags"];
    if[is_arm64] {
        check[select::O_DIRECTORY[] == 16384 && select::O_NOFOLLOW[] == 32768 && select::O_DIRECT[] == 65536 && select::O_LARGEFILE[] == 131072, "arm64 overrides four O_* flags"];
        check[select::MINSIGSTKSZ[] == 6144 && select::SA_RESTORER[] == 67108864, "arm64 signal stack / restorer"];
    } else {
        check[select::O_DIRECTORY[] == 65536 && select::O_NOFOLLOW[] == 131072 && select::O_DIRECT[] == 16384, "the generic O_* flags"];
        check[select::MINSIGSTKSZ[] == 2048, "default minimum signal stack"];
    };
    check[(is_amd64 && select::MAP_32BIT[] == 64) || (!is_amd64 && select::MAP_32BIT[] == 0), "MAP_32BIT only on amd64"];
    check[(is_amd64 && select::KSTAT_ST_MODE[] == 24 && select::KSTAT_BYTES[] == 144) || (!is_amd64 && select::KSTAT_ST_MODE[] == 16 && select::KSTAT_BYTES[] == 128), "stat layout selected"];
    check[(is_amd64 && select::JMPBUF_WORDS[] == 8) || (is_arm64 && select::JMPBUF_WORDS[] == 22) || (!is_amd64 && !is_arm64 && select::JMPBUF_WORDS[] == 26), "jmp_buf size"];
    check[select::STACK_ALIGN[] == 16, "stack alignment"];

    // ---- the thread pointer ----
    expr tp0 = arch::tp_get[];
    check[arch::tp_set[4096] == 0 && arch::tp_get[] == 4096, "tp_set / tp_get"];
    check[arch::tp_set[tp0] == 0 && arch::tp_get[] == tp0, "tp restored"];

    // ---- context save / restore ----
    mut jb: array[i64, 32];
    expr jba = bitcast[addr[jb[0]], i64];
    set g_passes = 0;
    expr r = arch::context_save[jba];
    set g_passes += 1;
    if[r == 0] {
        jump_back[jba, 5];
        check[false, "context_restore returned"];
    };
    check[r == 42 && g_passes == 2, "context_restore returns the value to context_save, 5 frames up"];
    set g_passes = 0;
    expr r2 = arch::context_save[jba];
    set g_passes += 1;
    if[r2 == 0] {
        arch::context_restore[jba, 0];
    };
    check[r2 == 1 && g_passes == 2, "a restore value of 0 reads as 1"];

    // ---- struct stat through the per-arch offsets ----
    expr dir = bitcast["/tmp/sigma_arch_dir\0".data, i64];
    expr file = bitcast["/tmp/sigma_arch_dir/f\0".data, i64];
    expr hard = bitcast["/tmp/sigma_arch_dir/h\0".data, i64];
    expr soft = bitcast["/tmp/sigma_arch_dir/s\0".data, i64];
    posix::unlink[hard]; posix::unlink[soft]; posix::unlink[file]; posix::rmdir[dir];
    check[posix::mkdir[dir, 493] == 0, "mkdir"];
    expr fd = posix::creat[file, 384];
    check[fd >= 0 && calls::sys_write[fd, bitcast["12345678".data, i64], 8] == 8, "create a file with 8 bytes"];
    mut st: array[i64, 18];
    expr sb = bitcast[addr[st[0]], i64];
    check[kstat::fstat[fd, sb] == 0, "fstat"];
    check[kstat::st_size[sb] == 8 && kstat::is_reg[kstat::st_mode[sb]] && !kstat::is_dir[kstat::st_mode[sb]], "size 8, a regular file"];
    check[kstat::st_nlink[sb] == 1 && kstat::st_uid[sb] == calls::sys_getuid[] && kstat::st_gid[sb] == calls::sys_getgid[], "nlink / uid / gid"];
    check[kstat::st_blksize[sb] > 0 && kstat::st_blocks[sb] >= 0 && kstat::st_ino[sb] > 0, "blksize / blocks / ino"];
    expr now = posix::time[];
    check[kstat::st_mtime[sb] > now - 100 && kstat::st_mtime[sb] <= now + 1 && kstat::st_atime[sb] > now - 100 && kstat::st_ctime[sb] > now - 100, "timestamps are recent"];
    check[kstat::st_mtime_nsec[sb] >= 0 && kstat::st_mtime_nsec[sb] < 1000000000, "nanoseconds in range"];
    calls::sys_close[fd];
    check[kstat::stat[file, sb] == 0 && kstat::permissions[kstat::st_mode[sb]] == 384, "stat: mode 0600"];
    check[posix::link[file, hard] == 0 && kstat::stat[file, sb] == 0 && kstat::st_nlink[sb] == 2, "nlink after link"];
    check[posix::symlink[bitcast["f\0".data, i64], soft] == 0 && kstat::lstat[soft, sb] == 0 && kstat::is_lnk[kstat::st_mode[sb]], "lstat of a symlink"];
    check[kstat::stat[soft, sb] == 0 && kstat::is_reg[kstat::st_mode[sb]], "stat follows it"];
    check[kstat::stat[dir, sb] == 0 && kstat::is_dir[kstat::st_mode[sb]], "directory"];
    check[kstat::stat[bitcast["/dev/null\0".data, i64], sb] == 0 && kstat::is_chr[kstat::st_mode[sb]] && kstat::st_rdev[sb] != 0, "character device"];
    mut pf: array[i32, 2];
    check[posix::pipe[bitcast[addr[pf[0]], i64]] == 0 && kstat::fstat[pf[0] as i64, sb] == 0 && kstat::is_fifo[kstat::st_mode[sb]], "fifo"];
    calls::sys_close[pf[0] as i64]; calls::sys_close[pf[1] as i64];
    check[kstat::stat[bitcast["/nonexistent\0".data, i64], sb] == 0 - errno::ENOENT, "stat of nothing"];
    posix::unlink[hard]; posix::unlink[soft]; posix::unlink[file];
    check[posix::rmdir[dir] == 0, "cleanup"];

    // ---- signals ----
    check[signal::sigset_has[signal::sigset_add[0, 10], 10] && !signal::sigset_has[signal::sigset_add[0, 10], 11] && !signal::sigset_has[signal::sigset_del[signal::sigset_add[0, 10], 10], 10], "sigsets"];
    check[signal::set_handler_raw[consts::SIGUSR1, on_signal, 0, 0, 0] == 0, "install a handler"];
    check[signal::raise[consts::SIGUSR1] == 0 && g_hits == 1 && g_last == consts::SIGUSR1, "the handler ran, with the signal number"];
    check[signal::raise[consts::SIGUSR1] == 0 && g_hits == 2, "and again (the restorer returns cleanly)"];
    check[signal::set_ignore[consts::SIGUSR1] == 0 && signal::raise[consts::SIGUSR1] == 0 && g_hits == 2, "ignored"];
    check[signal::set_default[consts::SIGUSR1] == 0, "back to default"];

    // SA_SIGINFO: the siginfo and the interrupted context
    set g_hits = 0;
    check[signal::set_info_handler_raw[consts::SIGUSR2, on_info, 0, 0, 0] == 0, "install an info handler"];
    mut marker: i64 = 0;
    expr marker_at = bitcast[addr[marker], i64];
    check[signal::raise[consts::SIGUSR2] == 0 && g_hits == 1, "info handler ran"];
    check[g_info_sig == consts::SIGUSR2 && g_info_pid == calls::sys_getpid[], "siginfo: signo and sender pid"];
    check[g_info_sp != 0 && g_info_sp <= marker_at && marker_at - g_info_sp < 1048576, "ucontext: the interrupted sp is just below our frame"];
    check[g_info_pc != 0, "ucontext: a pc"];

    // a blocked signal waits until it is unblocked
    set g_hits = 0;
    check[signal::set_handler_raw[consts::SIGUSR1, on_signal, 0, 0, 0] == 0, "reinstall"];
    expr one = signal::sigset_add[0, consts::SIGUSR1];
    mut old: array[i64, 1];
    check[signal::set_mask_old[consts::SIG_BLOCK, one, bitcast[addr[old[0]], i64]] == 0, "block"];
    check[signal::raise[consts::SIGUSR1] == 0 && g_hits == 0, "blocked: the handler has not run"];
    mut pend: array[i64, 1];
    check[signal::pending_set[bitcast[addr[pend[0]], i64]] == 0 && signal::sigset_has[pend[0], consts::SIGUSR1], "and the signal is pending"];
    check[signal::set_mask_old[consts::SIG_UNBLOCK, one, 0] == 0 && g_hits == 1, "unblocked: delivered immediately"];
    check[signal::pending_set[bitcast[addr[pend[0]], i64]] == 0 && !signal::sigset_has[pend[0], consts::SIGUSR1], "nothing pending any more"];

    // a handler on an alternate stack
    set g_hits = 0;
    expr alt = calls::sys_mmap[0, 65536, 3, 34, 0 - 1, 0];
    check[!errno::is_error[alt], "mmap an alternate stack"];
    check[signal::set_alt_stack[alt, 65536, 0] == 0, "sigaltstack"];
    check[signal::set_handler_raw[consts::SIGUSR1, on_altstack, consts::SA_ONSTACK, 0, 0] == 0, "SA_ONSTACK handler"];
    check[signal::raise[consts::SIGUSR1] == 0 && g_hits == 1, "ran"];
    check[g_stack_probe >= alt && g_stack_probe < alt + 65536, "on the alternate stack"];
    check[signal::disable_alt_stack[] == 0 && signal::set_default[consts::SIGUSR1] == 0, "tear down"];
    check[calls::sys_munmap[alt, 65536] == 0, "munmap"];

    // kill
    check[signal::kill[calls::sys_getpid[], 0] == 0 && signal::kill[2000000000, 0] == 0 - errno::ESRCH, "kill(pid, 0) probes a process"];
    check[signal::raise[999] == 0 - errno::EINVAL, "an invalid signal number"];
    io::print["ok\n"];
}
