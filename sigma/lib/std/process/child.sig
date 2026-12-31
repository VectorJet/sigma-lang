/*
 * std/process/child — a running command with its three streams in this
 * program's hands: send it input, read what it prints as it arrives, give it
 * a deadline, stop it and everything it started. A shell tool, or a server
 * spoken to over stdio (MCP, LSP).
 *
 *   mut c = cmd::new[];
 *   c.arg["grep"]; c.arg["-n"]; c.arg["TODO"];
 *   match child::start[c] {
 *       Ok[made] => {
 *           mut ch = made;
 *           expr p = addr[ch];
 *           p.communicate[input, 5000];     // p.out[], p.err[], p.code[]
 *           p.close[];
 *       },
 *       Err[e] => ...
 *   };
 *
 * For a child that stays running, send[] and pump[] in a loop, or watch
 * out_fd[] and err_fd[] in an event loop and pump[0] when one is readable.
 * The child leads its own process group, so it has no controlling terminal.
 */

mode[functional];

use[std::alloc::heap];
use[std::collections::text];
use[std::io::terminal];
use[std::platform::syscall::calls];
use[std::platform::syscall::errno];
use[std::process::cmd];
use[std::time::clock];

const O_CLOEXEC: i64   = 524288;
const AF_UNIX: i64     = 1;
const SOCK_STREAM: i64 = 1;
const SEND_FLAGS: i64  = 16448; // MSG_NOSIGNAL | MSG_DONTWAIT
const SIGKILL: i64     = 9;
const SIGTERM: i64     = 15;
const STREAM_MAX: i64  = 16777216; // bytes kept of each stream
const GRACE_MS: i64    = 100;      // for output still coming after the exit

store Child {
    mut pid:     i64;
    mut in_fd:   i64; // -1 once closed
    mut out_end: i64;
    mut err_end: i64;
    mut stdout:  text::builder;
    mut stderr:  text::builder;
    mut status:  i64;  // the exit code, or 128 + the signal; -1 while running
    mut late:    bool; // communicate ran out of time and killed it
    mut cut:     bool; // a stream passed STREAM_MAX and the rest was dropped

    // what it has printed so far (since the last clear[])
    op out[self: noescape ptr[Child]] return[str] { return self.stdout.as_str[]; }
    op err[self: noescape ptr[Child]] return[str] { return self.stderr.as_str[]; }

    // forget the output already seen
    op clear[self: noescape ptr[Child]] {
        release[self];
        set self.stdout = text::builder_new[heap::default_allocator[]];
        set self.stderr = text::builder_new[heap::default_allocator[]];
    }

    // the descriptors to watch (-1 once a stream has ended)
    op out_fd[self: noescape ptr[Child]] return[i64] { return self.out_end; }
    op err_fd[self: noescape ptr[Child]] return[i64] { return self.err_end; }

    op timed_out[self: noescape ptr[Child]] return[bool] { return self.late; }
    op truncated[self: noescape ptr[Child]] return[bool] { return self.cut; }

    // the exit code, 128 + the signal that ended it, or -1 while it runs
    op code[self: noescape ptr[Child]] return[i64] {
        reap[self];
        return self.status;
    }

    op running[self: noescape ptr[Child]] return[bool] {
        reap[self];
        return self.status < 0;
    }

    // Reads whatever the child has printed, waiting up to timeout_ms (-1:
    // until something arrives) when nothing is there yet. False once both
    // streams have ended.
    op pump[self: noescape ptr[Child], timeout_ms: i64] return[bool] {
        return pump_child[self, timeout_ms];
    }

    // Writes all of s to the child's stdin, reading its output meanwhile so
    // neither side blocks the other. False when the child stopped reading.
    op send[self: noescape ptr[Child], s: str] return[bool] {
        return send_child[self, s];
    }

    // end of input for the child
    op close_input[self: noescape ptr[Child]] {
        close_fd[self.in_fd];
        set self.in_fd = 0 - 1;
    }

    // Waits up to timeout_ms (-1: forever) for the exit, collecting output;
    // whether it has ended.
    op finish[self: noescape ptr[Child], timeout_ms: i64] return[bool] {
        return finish_child[self, timeout_ms];
    }

    // Sends input, closes stdin and waits; past timeout_ms (-1: none) the
    // child and its group are killed and timed_out[] is true.
    op communicate[self: noescape ptr[Child], input: str, timeout_ms: i64] {
        if[input.len > 0] {
            send_child[self, input];
        };
        self.close_input[];
        if[!finish_child[self, timeout_ms]] {
            set self.late = true;
            self.kill[];
            finish_child[self, 0 - 1];
        };
    }

    // ask its process group to end (SIGTERM), or end it (SIGKILL)
    op terminate[self: noescape ptr[Child]] {
        stop[self, SIGTERM];
    }

    op kill[self: noescape ptr[Child]] {
        stop[self, SIGKILL];
    }

    // kill it if it still runs, reap it, and free everything
    op close[self: noescape ptr[Child]] {
        if[self.pid > 0 && self.running[]] {
            self.kill[];
            finish_child[self, 0 - 1];
        };
        self.close_input[];
        close_fd[self.out_end];
        close_fd[self.err_end];
        set self.out_end = 0 - 1;
        set self.err_end = 0 - 1;
        release[self];
        set self.pid = 0;
    }
}

private func release[c: noescape ptr[Child]] {
    mut out = c.stdout;
    mut err = c.stderr;
    out.release[];
    err.release[];
    set c.stdout = out;
    set c.stderr = err;
}

private func close_fd[fd: i64] {
    if[fd >= 0] {
        calls::sys_close[fd];
    };
}

private func stop[c: noescape ptr[Child], sig: i64] {
    reap[c];
    // once reaped the pid may name someone else
    if[c.pid > 0 && c.status < 0] {
        calls::sys_kill[0 - c.pid, sig];
        calls::sys_kill[c.pid, sig];
    };
}

private func reap[c: noescape ptr[Child]] {
    if[c.status >= 0 || c.pid <= 0] {
        return;
    };
    mut st: array[i32, 2];
    mut r: i64 = 0;
    @unsafe {
        set r = calls::sys_wait4[c.pid, bitcast[addr[st[0]], i64], 1, 0];
    };
    if[r == c.pid] {
        expr raw = st[0] as i64 & 65535;
        if[(raw & 127) != 0] {
            set c.status = 128 + (raw & 127);
        } else {
            set c.status = (raw >> 8) & 255;
        };
    } elif[r < 0 && r != 0 - errno::EINTR] {
        set c.status = 255; // already reaped by someone else
    };
}

private func pump_child[c: noescape ptr[Child], timeout_ms: i64] return[bool] {
    mut words: array[i64, 2];
    set words[0] = terminal::poll_word[c.out_end];
    set words[1] = terminal::poll_word[c.err_end];
    if[c.out_end < 0 && c.err_end < 0] {
        return false;
    };
    if[terminal::wait_many[words[..], 2, timeout_ms] > 0] {
        if[terminal::poll_ready[words[0]] && !take[c, c.out_end, addr[c.stdout]]] {
            close_fd[c.out_end];
            set c.out_end = 0 - 1;
        };
        if[terminal::poll_ready[words[1]] && !take[c, c.err_end, addr[c.stderr]]] {
            close_fd[c.err_end];
            set c.err_end = 0 - 1;
        };
    };
    return c.out_end >= 0 || c.err_end >= 0;
}

// one read from fd into b; false at the end of the stream
private func take[c: noescape ptr[Child], fd: i64, b: noescape ptr[text::builder]] return[bool] {
    mut buf: array[u8, 4096];
    mut n: i64 = 0;
    @unsafe {
        set n = calls::sys_read[fd, bitcast[addr[buf[0]], i64], 4096];
    };
    if[n == 0 - errno::EINTR || n == 0 - errno::EAGAIN] {
        return true;
    };
    if[n <= 0] {
        return false;
    };
    if[b.len >= STREAM_MAX] {
        set c.cut = true;
        return true;
    };
    @unsafe {
        mut into = deref[b];
        match into.append[view[bitcast[addr[buf[0]], ptr[u8]], n] as str] {
            Ok[k] => {},
            Err[e] => { set c.cut = true; },
        };
        set deref[b] = into;
    };
    return true;
}

private func send_child[c: noescape ptr[Child], s: str] return[bool] {
    mut at: i64 = 0;
    expr n      = s.len as i64;
    limit[at < n] {
        if[c.in_fd < 0] {
            return false;
        };
        mut w: i64 = 0;
        @unsafe {
            set w = calls::sys_sendto[c.in_fd, bitcast[s.data, i64] + at, n - at, SEND_FLAGS, 0, 0];
        };
        if[w > 0] {
            set at += w;
        } elif[w == 0 - errno::EAGAIN] {
            pump_child[c, 5];
            if[c.out_end < 0 && c.err_end < 0] {
                terminal::wait_readable[0 - 1, 0 - 1, 5];
            };
        } elif[w != 0 - errno::EINTR] {
            return false;
        };
    };
    return true;
}

private func finish_child[c: noescape ptr[Child], timeout_ms: i64] return[bool] {
    expr start = clock::nanos[];
    limit {
        reap[c];
        if[c.status >= 0] {
            break;
        };
        mut wait: i64 = 10;
        if[timeout_ms >= 0] {
            expr left = timeout_ms - (clock::nanos[] - start) / 1000000;
            if[left <= 0] {
                pump_child[c, 0];
                return false;
            };
            if[left < wait] {
                set wait = left;
            };
        };
        if[!pump_child[c, wait]] {
            terminal::wait_readable[0 - 1, 0 - 1, wait];
        };
    };
    // what is left in the pipes; a grandchild that keeps one open does not
    // hold this up for long
    expr ended = clock::nanos[];
    limit[pump_child[c, 10] && (clock::nanos[] - ended) / 1000000 < GRACE_MS] {};
    return true;
}

// Starts c with pipes on stdin, stdout and stderr (stderr_to_stdout[] still
// merges them), in a process group of its own. The Cmd is left as it is.
func start[c: cmd::Cmd] return[Child!cmd::ProcError] {
    mut own_group = c;
    own_group.new_session[];
    mut inp: array[i32, 2];
    mut outp: array[i32, 2];
    mut errp: array[i32, 2];
    @unsafe {
        if[calls::sys_socketpair[AF_UNIX, SOCK_STREAM | O_CLOEXEC, 0, bitcast[addr[inp[0]], i64]] < 0] {
            return Err[cmd::ProcError.SpawnFailed];
        };
        if[calls::sys_pipe2[bitcast[addr[outp[0]], i64], O_CLOEXEC] < 0] {
            close_fd[inp[0] as i64]; close_fd[inp[1] as i64];
            return Err[cmd::ProcError.SpawnFailed];
        };
        if[calls::sys_pipe2[bitcast[addr[errp[0]], i64], O_CLOEXEC] < 0] {
            close_fd[inp[0] as i64]; close_fd[inp[1] as i64];
            close_fd[outp[0] as i64]; close_fd[outp[1] as i64];
            return Err[cmd::ProcError.SpawnFailed];
        };
    };
    expr spawned = cmd::spawn_fds[own_group, inp[1] as i64, outp[1] as i64, errp[1] as i64];
    close_fd[inp[1] as i64];
    close_fd[outp[1] as i64];
    close_fd[errp[1] as i64];
    match spawned {
        Ok[pid] => {
            return Ok[Child[
                pid = pid,
                in_fd = inp[0] as i64,
                out_end = outp[0] as i64,
                err_end = errp[0] as i64,
                stdout = text::builder_new[heap::default_allocator[]],
                stderr = text::builder_new[heap::default_allocator[]],
                status = 0 - 1,
                late = false,
                cut = false,
            ]];
        },
        Err[e] => {
            close_fd[inp[0] as i64];
            close_fd[outp[0] as i64];
            close_fd[errp[0] as i64];
            return Err[e];
        },
    };
}
