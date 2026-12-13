// platform/syscall: errno, the named calls, numbers chosen at run time, and
// the POSIX emulations (open, stat, pipe, fork ... on targets that only have
// openat, newfstatat, pipe2, clone ...).
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::core::strings];
use[std::platform::syscall::errno];
use[std::platform::syscall::calls];
use[std::platform::syscall::syscall];
use[std::platform::syscall::posix];
use[std::platform::linux::amd64::syscalls as nr_amd64];
use[std::platform::linux::arm64::syscalls as nr_arm64];
use[std::platform::linux::rv64::syscalls as nr_rv64];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func addr_of_str[s: str] return[i64] {
    return bitcast[s.data, i64];
}

@unsafe func main[] {
    // ---- errno ----
    check[errno::ENOENT == 2 && errno::EAGAIN == 11 && errno::EWOULDBLOCK == 11 && errno::ENOTTY == 25, "errno values"];
    check[errno::is_error[0 - 2] && errno::is_error[0 - 4095] && !errno::is_error[0 - 4096] && !errno::is_error[0] && !errno::is_error[7], "is_error"];
    check[errno::errno_of[0 - 13] == 13 && errno::errno_of[5] == 0, "errno_of"];
    check[strings::equal[errno::name[2], "ENOENT"] && strings::equal[errno::name[11], "EAGAIN"] && strings::equal[errno::name[9999], "E?"], "names"];
    check[strings::equal[errno::message[2], "No such file or directory"] && strings::equal[errno::message[13], "Permission denied"], "messages"];
    check[strings::equal[errno::message[99999], "No error information"], "unknown message"];

    // ---- named calls ----
    expr pid = calls::sys_getpid[];
    check[pid > 0 && calls::sys_gettid[] == pid && calls::sys_getppid[] > 0, "ids"];
    check[calls::sys_close[0 - 1] == 0 - errno::EBADF, "close(-1) is EBADF"];
    mut ts: array[i64, 2];
    check[calls::sys_clock_gettime[0, bitcast[addr[ts[0]], i64]] == 0 && ts[0] > 1600000000, "clock_gettime"];
    check[posix::time[] >= ts[0], "time"];
    mut rnd: array[i64, 2];
    check[calls::sys_getrandom[bitcast[addr[rnd[0]], i64], 16, 0] == 16 && (rnd[0] != 0 || rnd[1] != 0), "getrandom"];
    mut fut: array[i64, 1];
    set fut[0] = 5;
    check[calls::sys_futex[bitcast[addr[fut[0]], i64], 0, 4, 0, 0, 0] == 0 - errno::EAGAIN, "futex wait on a changed word is EAGAIN"];
    mut wsz: array[i64, 1];
    check[calls::sys_ioctl[1, 21523, bitcast[addr[wsz[0]], i64]] <= 0, "ioctl TIOCGWINSZ"];

    // ---- numbers chosen at run time: the right table for this machine ----
    mut un: array[u8, 390];
    check[calls::sys_uname[bitcast[addr[un[0]], i64]] == 0, "uname"];
    expr machine = view[bitcast[bitcast[addr[un[0]], i64] + 260, ptr[u8]], 8] as str;
    mut nr_getpid: i64 = 0 - 1;
    mut nr_write: i64 = 0 - 1;
    if[machine[0] == 120] {                       // x86_64
        set nr_getpid = nr_amd64::SYS_getpid;
        set nr_write = nr_amd64::SYS_write;
    } elif[machine[0] == 97] {                    // aarch64
        set nr_getpid = nr_arm64::SYS_getpid;
        set nr_write = nr_arm64::SYS_write;
    } else {                                      // riscv64
        set nr_getpid = nr_rv64::SYS_getpid;
        set nr_write = nr_rv64::SYS_write;
    };
    check[syscall::syscall0[nr_getpid] == pid, "syscall0 with the machine's own table"];
    check[syscall::syscall3[nr_write, 0 - 1, 0, 0] == 0 - errno::EBADF, "syscall3 reports errno"];
    check[syscall::syscall6[nr_getpid, 1, 2, 3, 4, 5, 6] == pid, "syscall6 ignores extra registers"];
    check[syscall::interrupted[0 - errno::EINTR] && syscall::would_block[0 - errno::EAGAIN] && !syscall::interrupted[0], "classifiers"];
    match syscall::result[0 - errno::ENOMEM] { Ok[v] => { check[false, "result of an error"]; }, Err[e] => {}, };
    match syscall::result[42] { Ok[v] => { check[v == 42, "result value"]; }, Err[e] => { check[false, "result of a value"]; }, };

    // ---- files through the POSIX emulations ----
    expr dir = addr_of_str["/tmp/sigma_platform_dir\0"];
    expr file = addr_of_str["/tmp/sigma_platform_dir/file\0"];
    expr file2 = addr_of_str["/tmp/sigma_platform_dir/renamed\0"];
    expr hard = addr_of_str["/tmp/sigma_platform_dir/hard\0"];
    expr soft = addr_of_str["/tmp/sigma_platform_dir/soft\0"];
    posix::unlink[file2]; posix::unlink[hard]; posix::unlink[soft]; posix::unlink[file];
    posix::rmdir[dir];
    check[posix::open[addr_of_str["/nonexistent/x\0"], 0, 0] == 0 - errno::ENOENT, "open of a missing file"];
    check[posix::mkdir[dir, 493] == 0, "mkdir"];
    check[posix::mkdir[dir, 493] == 0 - errno::EEXIST, "mkdir twice"];
    expr fd = posix::creat[file, 420];
    check[fd >= 0, "creat"];
    check[calls::sys_write[fd, addr_of_str["hello, platform"], 15] == 15, "write"];
    check[calls::sys_lseek[fd, 0, 1] == 15, "lseek(SEEK_CUR)"];
    check[calls::sys_fsync[fd] == 0 && calls::sys_ftruncate[fd, 5] == 0, "fsync / ftruncate"];
    check[calls::sys_close[fd] == 0, "close"];
    expr rfd = posix::open[file, 0, 0];
    mut rb: array[u8, 32];
    check[calls::sys_read[rfd, bitcast[addr[rb[0]], i64], 32] == 5 && rb[0] == 104 && rb[4] == 111, "read back five bytes"];
    check[calls::sys_lseek[rfd, 0, 2] == 5, "size via lseek(SEEK_END)"];
    check[calls::sys_close[rfd] == 0, "close read fd"];
    mut st: array[i64, 24];
    check[posix::stat[file, bitcast[addr[st[0]], i64]] == 0 && st[6] == 5, "stat: st_size at offset 48 on all three targets"];
    check[posix::stat[addr_of_str["/nonexistent\0"], bitcast[addr[st[0]], i64]] == 0 - errno::ENOENT, "stat of a missing file"];
    check[posix::access[file, 4] == 0 && posix::access[addr_of_str["/nonexistent\0"], 0] == 0 - errno::ENOENT, "access"];
    check[posix::chmod[file, 384] == 0, "chmod"];
    check[posix::rename[file, file2] == 0 && posix::access[file, 0] != 0 && posix::access[file2, 0] == 0, "rename"];
    check[posix::link[file2, hard] == 0 && posix::symlink[addr_of_str["renamed\0"], soft] == 0, "link / symlink"];
    mut lb: array[u8, 32];
    check[posix::readlink[soft, bitcast[addr[lb[0]], i64], 32] == 7 && lb[0] == 114, "readlink"];
    check[posix::lstat[soft, bitcast[addr[st[0]], i64]] == 0, "lstat"];
    check[posix::unlink[hard] == 0 && posix::unlink[soft] == 0 && posix::unlink[file2] == 0, "unlink"];
    check[posix::rmdir[dir] == 0 && posix::rmdir[dir] == 0 - errno::ENOENT, "rmdir"];
    mut cwd: array[u8, 256];
    check[calls::sys_getcwd[bitcast[addr[cwd[0]], i64], 256] > 0 && cwd[0] == 47, "getcwd returns an absolute path"];

    // ---- pipes, dup2, poll ----
    mut pf: array[i32, 2];
    check[posix::pipe[bitcast[addr[pf[0]], i64]] == 0, "pipe"];
    expr rd = pf[0] as i64;
    expr wr = pf[1] as i64;
    mut pfd: array[i32, 2];                   // one struct pollfd: fd, events(POLLIN) | revents << 16
    set pfd[0] = rd as i32;
    set pfd[1] = 1;
    check[posix::poll[bitcast[addr[pfd[0]], i64], 1, 0] == 0, "poll: nothing to read yet"];
    check[calls::sys_write[wr, addr_of_str["x"], 1] == 1, "write to the pipe"];
    check[posix::poll[bitcast[addr[pfd[0]], i64], 1, 1000] == 1 && (pfd[1] >> 16) == 1, "poll: POLLIN after a write"];
    check[posix::dup2[wr, wr] == wr, "dup2 onto itself"];
    check[posix::dup2[0 - 1, 100] == 0 - errno::EBADF, "dup2 of a bad fd"];
    expr dup = posix::dup2[wr, 100];
    check[dup == 100 && calls::sys_close[100] == 0, "dup2 onto another fd"];
    check[calls::sys_close[rd] == 0 && calls::sys_close[wr] == 0, "close the pipe"];

    // ---- fork / wait ----
    mut status: array[i64, 1];
    set status[0] = 0;
    expr child = posix::fork[];
    if[child == 0] {
        calls::sys_exit_group[7];
    };
    check[child > 0, "fork"];
    check[posix::waitpid[child, bitcast[addr[status[0]], i64], 0] == child, "waitpid"];
    check[((status[0] >> 8) & 255) == 7 && (status[0] & 127) == 0, "the child's exit status"];
    check[posix::waitpid[child, 0, 0] == 0 - errno::ECHILD, "no child left"];

    // ---- memory ----
    expr map = calls::sys_mmap[0, 8192, 3, 34, 0 - 1, 0];
    check[!errno::is_error[map] && map % 4096 == 0, "mmap"];
    set deref[bitcast[map, rawptr], i64] = 77;
    check[deref[bitcast[map, rawptr], i64] == 77 && calls::sys_mprotect[map, 8192, 1] == 0 && calls::sys_munmap[map, 8192] == 0, "mprotect / munmap"];
    check[calls::sys_munmap[1, 4096] == 0 - errno::EINVAL, "munmap of a misaligned address"];
    io::print["ok\n"];
}
