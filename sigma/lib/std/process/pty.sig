/*
 * std/process/pty — pseudo-terminals (Linux /dev/ptmx), for driving a
 * full-screen program as a terminal would: tests, expect-style scripts.
 *
 *   mut p = pty::open[]?;                  // the master side
 *   p.resize[80, 24];
 *   expr slave = p.slave_path[]?;          // "/dev/pts/N"
 *   mut c = cmd::new[];
 *   c.arg[prog];  c.terminal[slave[..]];   // stdio on the slave, its ctty
 *   expr pid = c.spawn[]?;
 *   p.send["hello\r"];
 *   mut out = text::builder_new[heap::default_allocator[]];
 *   limit[p.pump[out, 200] >= 0] {};       // read until the program exits
 *   p.close[];
 *
 * pump waits up to ms milliseconds for output and appends what arrived:
 * the byte count, 0 on a timeout, -1 once the slave side is gone (EIO or
 * hang-up after the last program on it exits).
 */

mode[functional];

use[std::core::errors];
use[std::core::strings];
use[std::collections::text];
use[std::alloc::heap];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::platform::syscall::errno];

const O_RDWR_NOCTTY_CLOEXEC: i64 = 524546; // O_RDWR | O_NOCTTY | O_CLOEXEC
const TIOCGPTN: i64              = 2147767344;
const TIOCSPTLCK: i64            = 1074025521;
const TIOCSWINSZ: i64            = 21524;
const POLLIN: i64                = 1;

store Pty {
    mut fd:  i64; // the master
    mut num: i64; // N of /dev/pts/N

    // the slave's path, owned by the caller
    op slave_path[self: Pty] return[own str!heap::AllocError] {
        mut d: array[u8, 24];
        expr n = strings::write_i64[d[..], self.num];
        @unsafe {
            expr s = view[bitcast[addr[d[0]], ptr[u8]], n] as str;
            return text::join[["/dev/pts/", s], ""];
        };
    }

    // set the window size (the program gets SIGWINCH)
    op resize[self: Pty, cols: i64, rows: i64] return[i64] {
        @unsafe {
            mut w: array[u16, 4];
            set w[0] = rows as u16;
            set w[1] = cols as u16;
            return calls::sys_ioctl[self.fd, TIOCSWINSZ, bitcast[addr[w[0]], i64]];
        };
    }

    // write all of s to the program's input; false if the pty is gone
    op send[self: Pty, s: str] return[bool] {
        @unsafe {
            mut at = 0;
            expr n = s.len as i64;
            limit[at < n] {
                expr w = calls::sys_write[self.fd, bitcast[s.data, i64] + at, n - at];
                if[w == 0 - errno::EINTR] {
                    continue;
                };
                if[w <= 0] {
                    return false;
                };
                set at += w;
            };
            return true;
        };
    }

    // wait up to ms (-1: forever) for output and append it to out: the
    // byte count, 0 on a timeout, -1 when the slave side is gone
    op pump[self: Pty, out: inout text::builder, ms: i64] return[i64] {
        @unsafe {
            mut pfd: array[i32, 2];
            set pfd[0] = self.fd as i32;
            set pfd[1] = POLLIN as i32; // events; revents 0
            expr r     = posix::poll[bitcast[addr[pfd[0]], i64], 1, ms];
            if[r == 0 || r == 0 - errno::EINTR] {
                return 0;
            };
            if[r < 0] {
                return 0 - 1;
            };
            mut buf: array[u8, 16384];
            mut got = 0 - 1;
            limit {
                set got = calls::sys_read[self.fd, bitcast[addr[buf[0]], i64], 16384];
                if[got != 0 - errno::EINTR] {
                    break;
                };
            };
            if[got <= 0] {
                return 0 - 1;
            };
            match out.append[view[bitcast[addr[buf[0]], ptr[u8]], got] as str] {
                Ok[n] => {},
                Err[e] => { return 0 - 1; },
            };
            return got;
        };
    }

    op close[self: Pty] {
        if[self.fd >= 0] {
            calls::sys_close[self.fd];
            set self.fd = 0 - 1;
        };
    }
}

// a new pseudo-terminal: its master, unlocked, with the slave ready to open
func open[] return[Pty!errors::CoreError] {
    @unsafe {
        mut path: array[u8, 10] = [47, 100, 101, 118, 47, 112, 116, 109, 120, 0]; // "/dev/ptmx"
        expr fd                 = posix::open[bitcast[addr[path[0]], i64], O_RDWR_NOCTTY_CLOEXEC, 0];
        if[fd < 0] {
            return Err[errors::from_errno[0 - fd]];
        };
        mut v: array[i32, 1];
        set v[0] = 0;
        mut r    = calls::sys_ioctl[fd, TIOCSPTLCK, bitcast[addr[v[0]], i64]];
        if[r == 0] {
            set r = calls::sys_ioctl[fd, TIOCGPTN, bitcast[addr[v[0]], i64]];
        };
        if[r != 0] {
            calls::sys_close[fd];
            return Err[errors::from_errno[0 - r]];
        };
        return Ok[Pty[fd = fd, num = v[0] as i64]];
    };
}
