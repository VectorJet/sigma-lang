/*
 * std/process/cmd — run other programs (libsig process), after nob.h's
 * Nob_Cmd and Rust's std::process::Command.
 *
 * A Cmd is a growing list of arguments plus where the child's standard
 * streams go. Running it forks, redirects and execs (searching PATH when
 * argument 0 has no '/'), and each run echoes the command to stderr as
 * nob does ("[CMD] cc -o main main.c"):
 *
 *   mut c = cmd::new[];
 *   c.arg["cc"];  c.arg["-o"];  c.arg["main"];  c.arg["main.c"];
 *   match c.run[] { Ok[_] => { }, Err[e] => { ... } };   // waits; resets c
 *
 *   c.arg["ls"];  c.stdout["out.txt"];
 *   expr code = c.status[]?;           // the exit code; nonzero is not an error
 *   expr text = c.output[]?;           // stdout in memory; c.exit_code[] after
 *   expr pid = c.spawn[]?;             // asynchronous; proc::wait[pid] later
 *   c.cwd["sub"];                      // the child runs in sub/
 *
 * The arguments are views: the strings must live until the command runs
 * (as in nob). run and status reset the arguments and redirects afterwards so
 * the same Cmd builds the next command; spawn does not reset (c.reset[]).
 *
 * A failure to start (no such program, no permission) is reported by the
 * parent, not as exit code 127: the child sends its errno back through a
 * close-on-exec pipe before it exits.
 */

mode[functional];

use[std::core::strings];
use[std::core::bytes];
use[std::alloc::heap];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::collections::text];
use[std::process::env];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::platform::syscall::errno];
use[std::io::concurrency];
use[std::zork];

errset ProcError {
    NotFound;         // no such program (on PATH)
    PermissionDenied; // found, but not executable
    SpawnFailed;      // fork, pipe or exec failed otherwise
    OpenFailed;       // a redirect file could not be opened
    OutOfMemory;
    Failed;           // the child exited with a nonzero code (run, wait)
    Signaled;         // the child was killed by a signal
    Empty;            // the command has no arguments
    Canceled;         // the waiting unit was asked to cancel (wait_on)
}

const O_RDONLY: i64              = 0;
const O_WRONLY_CREAT_TRUNC: i64  = 577;
const O_WRONLY_CREAT_APPEND: i64 = 1089;
const O_CLOEXEC: i64             = 524288;
const PTR: i64                   = 8; // argv/envp slot size (64-bit targets)

mut G_echo: bool = true;

// turn the "[CMD] ..." echo on or off for every command
func set_echo[on: bool] {
    set G_echo = on;
}

func echo_enabled[] return[bool] {
    return G_echo;
}

const CMD_MERGE_ERR: i64   = 1;
const CMD_NEW_SESSION: i64 = 2;
const CMD_CTTY: i64        = 4;
const TIOCSCTTY: i64       = 21518;

store Cmd {
    mut args:       vector[str];
    mut in_path:    str; // "" = inherit
    mut out_path:   str;
    mut out_append: bool;
    mut err_path:   str;
    mut err_append: bool;
    mut dir:        str; // "" = the parent's working directory
    mut code:       i64; // the exit code of the last status/run/output, -1 if none
    mut flags:      i64; // CMD_MERGE_ERR, CMD_NEW_SESSION, CMD_CTTY
    mut env_put:    str; // "NAME=VALUE" lines for the child's environment ("" = inherit)

    // append one argument
    op arg[self: Cmd, s: str] {
        match self.args.push[s] {
            Ok[n] => {},
            Err[e] => { panic["cmd.arg: out of memory"]; },
        };
    }

    // append every argument of xs
    op args_from[self: Cmd, xs: noescape slice[str]] {
        over[i = 0 until xs.len] {
            self.arg[xs[i]];
        };
    }

    // append another command's arguments (nob_cmd_extend)
    op extend[self: Cmd, other: Cmd] {
        over[i = 0 until other.args.count[]] {
            self.arg[other.args.get[i]];
        };
    }

    op count[self: Cmd] return[i64] {
        return self.args.count[];
    }

    op get[self: Cmd, i: i64] return[str] {
        return self.args.get[i];
    }

    // redirect the child's stdin from a file
    op stdin[self: Cmd, path: str] { set self.in_path = path; }
    // redirect the child's stdout to a file (created or truncated)
    op stdout[self: Cmd, path: str] { set self.out_path = path; set self.out_append = false; }
    // redirect stdout to a file without truncating it
    op stdout_append[self: Cmd, path: str] { set self.out_path = path; set self.out_append = true; }
    // redirect the child's stderr to a file (created or truncated)
    op stderr[self: Cmd, path: str] { set self.err_path = path; set self.err_append = false; }
    // redirect stderr to a file without truncating it
    op stderr_append[self: Cmd, path: str] { set self.err_path = path; set self.err_append = true; }
    // run the child in this directory (a relative program path is then
    // looked up from there, as with cd dir && prog)
    op cwd[self: Cmd, path: str] { set self.dir = path; }

    // the child's stderr goes where its stdout goes (2>&1), after any
    // stdout redirect or capture
    op stderr_to_stdout[self: Cmd] { set self.flags = self.flags | CMD_MERGE_ERR; }

    // the child leads a new session and process group (setsid): a signal
    // sent to -pid reaches everything it starts
    op new_session[self: Cmd] { set self.flags = self.flags | CMD_NEW_SESSION; }

    // run the child on a terminal (a pty's slave, std::process::pty): its
    // three standard streams, in a new session with that terminal as its
    // controlling one, so it gets SIGWINCH and job control signals
    op terminal[self: Cmd, path: str] {
        set self.in_path  = path;
        set self.out_path = path;
        set self.err_path = path;
        set self.flags    = self.flags | CMD_NEW_SESSION | CMD_CTTY;
    }

    // drop the arguments and redirects, keep the memory
    op reset[self: Cmd] {
        self.args.clear[];
        set self.in_path    = "";
        set self.out_path   = "";
        set self.out_append = false;
        set self.err_path   = "";
        set self.err_append = false;
        set self.dir        = "";
        set self.flags      = 0;
    }

    op deinit[self: Cmd] {
        self.args.deinit[];
    }

    // the command as a shell would read it, quoted where needed (nob_cmd_render)
    op render[self: Cmd] return[own str!heap::AllocError] {
        mut b = text::builder_new[heap::default_allocator[]];
        over[i = 0 until self.args.count[]] {
            if[i > 0] {
                b.append[" "]?;
            };
            render_arg[b, self.args.get[i]]?;
        };
        expr out = b.to_owned[];
        b.release[];
        return out;
    }

    // start the command; the child's pid. The Cmd is left as it is.
    op spawn[self: Cmd] return[i64!ProcError] {
        return spawn_cmd[self];
    }

    // run to the end; the exit code (any code is Ok; signals and start
    // failures are errors). Resets the Cmd.
    op status[self: Cmd] return[i64!ProcError] {
        expr r = self.status_keep[];
        self.reset[];
        return r;
    }

    // status[] without the reset, so a failure can still name the command
    private op status_keep[self: Cmd] return[i64!ProcError] {
        mut tries: i64 = 0;
        limit {
            expr r = spawn_cmd[self];
            match r {
                Ok[pid] => {
                    expr w = wait_code[pid];
                    if[oom_lost[tries]] {
                        set tries += 1;
                        continue;
                    };
                    set self.code = 0 - 1;
                    match w {
                        Ok[c] => { set self.code = c; },
                        Err[e] => { attach_failure[self, e, 0 - 1]; },
                    };
                    return w;
                },
                Err[e] => {
                    set self.code = 0 - 1;
                    attach_failure[self, e, 0 - 1];
                    return Err[e];
                },
            };
        };
        return Err[ProcError.SpawnFailed];
    }

    // run to the end with stdout read into memory (a stdout redirect is
    // ignored); the text, owned by the caller (text::free). Ok only for exit
    // code 0, like run; exit_code[] has the code either way. Resets the Cmd.
    op output[self: Cmd] return[own str!ProcError] {
        expr r        = capture_stdout[self, false];
        set self.code = G_out_code;
        match r {
            Ok[t] => {},
            Err[e] => { attach_failure[self, e, G_out_code]; },
        };
        self.reset[];
        return r;
    }

    // output[], but the text whatever the exit code (exit_code[] has it)
    op output_any[self: Cmd] return[own str!ProcError] {
        expr r        = capture_stdout[self, true];
        set self.code = G_out_code;
        match r {
            Ok[t] => {},
            Err[e] => { attach_failure[self, e, G_out_code]; },
        };
        self.reset[];
        return r;
    }

    // the exit code of the last status[], run[] or output[] (-1: none, or
    // it did not start, or a signal ended it)
    op exit_code[self: Cmd] return[i64] {
        return self.code;
    }

    // run to the end; Ok only for exit code 0 (nob_cmd_run). Resets the Cmd.
    op run[self: Cmd] return[i64!ProcError] {
        expr r = self.status_keep[];
        match r {
            Ok[code] => {
                if[code != 0] {
                    attach_failure[self, ProcError.Failed, code];
                    self.reset[];
                    return Err[ProcError.Failed];
                };
            },
            Err[e] => {
                self.reset[];
                return Err[e];
            },
        };
        self.reset[];
        return Ok[0];
    }
}

// capture_stdout's exit code, copied into the Cmd by output[]
mut G_out_code: i64 = 0 - 1;

// spawn c with stdout into a pipe, read it all, wait (again when the OOM
// killer took it under a CI memory limit, oom_lost)
private func capture_stdout[c: Cmd, any_code: bool] return[own str!ProcError] {
    mut tries: i64 = 0;
    limit {
        expr r = capture_stdout_once[c, any_code];
        if[!oom_lost[tries]] {
            return r;
        };
        match r {
            Ok[t] => { text::free[t]; },
            Err[e] => {},
        };
        set tries += 1;
    };
    return Err[ProcError.SpawnFailed];
}

private func capture_stdout_once[c: Cmd, any_code: bool] return[own str!ProcError] {
    set G_out_code = 0 - 1;
    set G_last_st  = 0;
    mut p: array[i32, 2];
    mut r: i64 = 0;
    @unsafe {
        set r = calls::sys_pipe2[bitcast[addr[p[0]], i64], O_CLOEXEC];
    };
    if[r < 0] {
        return Err[ProcError.SpawnFailed];
    };
    expr rd      = p[0] as i64;
    expr wr      = p[1] as i64;
    expr spawned = spawn_io[c, 0 - 1, wr];
    close_fd[wr];
    mut pid: i64 = 0;
    match spawned {
        Ok[x] => { set pid = x; },
        Err[e] => {
            close_fd[rd];
            return Err[e];
        },
    };
    mut b = text::builder_new[heap::default_allocator[]];
    mut buf: array[u8, 4096];
    mut oom: bool = false;
    limit {
        mut n: i64 = 0;
        @unsafe {
            set n = calls::sys_read[rd, bitcast[addr[buf[0]], i64], 4096];
        };
        if[n == 0 - errno::EINTR] {
            continue;
        };
        if[n <= 0] {
            break;
        };
        @unsafe {
            match b.append[view[bitcast[addr[buf[0]], ptr[u8]], n] as str] {
                Ok[k] => {},
                Err[e] => { set oom = true; },
            };
        };
    };
    close_fd[rd];
    expr waited = wait_code[pid];
    if[oom] {
        b.release[];
        return Err[ProcError.OutOfMemory];
    };
    match waited {
        Ok[code] => {
            set G_out_code = code;
            if[code != 0 && !any_code] {
                b.release[];
                return Err[ProcError.Failed];
            };
        },
        Err[e] => {
            b.release[];
            return Err[e];
        },
    };
    expr out = b.to_owned[];
    b.release[];
    match out {
        Ok[s] => { return Ok[s]; },
        Err[e] => { return Err[ProcError.OutOfMemory]; },
    };
}

// an empty command whose child environment is this program's, with the
// "NAME=VALUE" lines of env_put (one per line) replacing the variables they
// name; a name the environment lacks is not added
func new_with[env_put: str] return[Cmd] {
    mut c         = new[];
    set c.env_put = env_put;
    return c;
}

// the length of a variable's name in NAME=VALUE text: up to its first '='
// (the whole text when there is none)
private func name_len[s: str] return[u64] {
    mut i: u64 = 0;
    limit[i < s.len && s[i] != 61][i += 1] {};
    return i;
}

// the length of the line that starts at at (up to a newline or the end)
private func line_len[lines: str, at: u64] return[u64] {
    mut e: u64 = at;
    limit[e < lines.len && lines[e] != 10][e += 1] {};
    return e - at;
}

// the start of the last line of lines (NAME=VALUE, one per line) that names
// nm; -1 when none
private func line_for[lines: str, nm: str] return[i64] {
    mut best: i64 = 0 - 1;
    mut at: u64   = 0;
    limit[at < lines.len] {
        expr len = line_len[lines, at];
        expr k   = name_len[lines[at until at + len] as str];
        if[k == nm.len && strings::equal[lines[at until at + k] as str, nm]] {
            set best = at as i64;
        };
        set at = at + len + 1;
    };
    return best;
}

// is there a variable named nm in this program's environment?
private func env_has[nm: str] return[bool] {
    expr n     = env::count[];
    mut i: i64 = 0;
    limit[i < n][i += 1] {
        expr e = env::entry[i];
        expr k = name_len[e];
        if[k == nm.len && strings::equal[e[0 until k] as str, nm]] {
            return true;
        };
    };
    return false;
}

// is the env_put line at `at` one the child gets in addition (the last line
// for its name, and a name this program's environment does not have)?
private func put_added[lines: str, at: u64] return[bool] {
    expr len = line_len[lines, at];
    if[len == 0] {
        return false;
    };
    expr nm = lines[at until at + name_len[lines[at until at + len] as str]] as str;
    return line_for[lines, nm] == at as i64 && !env_has[nm];
}

/*
 * the environment a child execs with: this program's, with the c.env_put
 * lines in place of the variables they name, and those it does not have
 * added after them. A new block is built here, before the fork (the child
 * does not allocate); -1 when it cannot be allocated.
 */
// unsafe: writes the envp block through raw pointers it allocates itself
private @unsafe func child_envp[c: Cmd] return[i64] {
    if[c.env_put.len == 0] {
        return env::block_addr[];
    };
    expr n         = env::count[];
    mut extra: i64 = 0; // the added variables
    mut at: u64    = 0;
    limit[at < c.env_put.len] {
        expr len = line_len[c.env_put, at];
        if[put_added[c.env_put, at]] {
            set extra += 1;
        };
        set at = at + len + 1;
    };
    mut total: i64 = (n + extra + 1) * PTR;
    mut i: i64     = 0;
    limit[i < n][i += 1] {
        expr e  = env::entry[i];
        expr ov = line_for[c.env_put, e[0 until name_len[e]] as str];
        if[ov >= 0] {
            set total += line_len[c.env_put, ov as u64] as i64 + 1;
        } else {
            set total += e.len as i64 + 1;
        };
    };
    set at = 0;
    limit[at < c.env_put.len] {
        expr len = line_len[c.env_put, at];
        if[put_added[c.env_put, at]] {
            set total += len as i64 + 1;
        };
        set at = at + len + 1;
    };
    match heap::malloc[total] {
        Ok[p] => {
            expr blk = bitcast[p, i64];
            mut to   = blk + (n + extra + 1) * PTR;
            set i    = 0;
            limit[i < n][i += 1] {
                expr e       = env::entry[i];
                expr ov      = line_for[c.env_put, e[0 until name_len[e]] as str];
                mut src: i64 = bitcast[e.data, i64];
                mut len: i64 = e.len as i64;
                if[ov >= 0] {
                    set src = bitcast[c.env_put.data, i64] + ov;
                    set len = line_len[c.env_put, ov as u64] as i64;
                };
                set deref[bitcast[blk + i * PTR, rawptr], i64] = to;
                bytes::copy[to, src, len];
                set deref[bitcast[to + len, rawptr], u8] = 0 as u8;
                set to                                   = to + len + 1;
            };
            set at = 0;
            limit[at < c.env_put.len] {
                expr len = line_len[c.env_put, at];
                if[put_added[c.env_put, at]] {
                    set deref[bitcast[blk + i * PTR, rawptr], i64] = to;
                    bytes::copy[to, bitcast[c.env_put.data, i64] + at as i64, len as i64];
                    set deref[bitcast[to + len as i64, rawptr], u8] = 0 as u8;
                    set to                                          = to + len as i64 + 1;
                    set i += 1;
                };
                set at = at + len + 1;
            };
            set deref[bitcast[blk + i * PTR, rawptr], i64] = 0;
            return blk;
        },
        Err[e] => { return 0 - 1; },
    };
}

// an empty command over the process heap
func new[] return[Cmd] {
    return Cmd[
        args = vector_new[str][heap::default_allocator[]],
        in_path = "",
        out_path = "",
        out_append = false,
        err_path = "",
        err_append = false,
        dir = "",
        code = 0 - 1,
        flags = 0,
        env_put = "",
    ];
}

// ---- rendering --------------------------------------------------------------

private func plain_byte[c: u8] return[bool] {
    expr v = c as i64;
    if[v >= 97 && v <= 122] { return true; }; // a-z
    if[v >= 65 && v <= 90] { return true; };  // A-Z
    if[v >= 48 && v <= 57] { return true; };  // 0-9
    // - . / _ = : , + @ %
    return v == 45 || v == 46 || v == 47 || v == 95 || v == 61 || v == 58
        || v == 44 || v == 43 || v == 64 || v == 37;
}

// s, single-quoted when it has anything a shell would interpret
private func render_arg[b: inout text::builder, s: str] return[i64!heap::AllocError] {
    mut plain: bool = s.len > 0;
    over[i = 0 until s.len] {
        if[!plain_byte[s[i]]] {
            set plain = false;
        };
    };
    if[plain] {
        return b.append[s];
    };
    b.append["'"]?;
    mut start: i64 = 0;
    over[i = 0 until s.len] {
        if[s[i] as i64 == 39] {
            b.append[s[start until i]]?;
            b.append["'\\''"]?;
            set start = i as i64 + 1;
        };
    };
    b.append[s[start until s.len]]?;
    return b.append["'"];
}

// s to stderr, unbuffered (the echo must come before the child's output)
func write_err[s: str] {
    @unsafe {
        calls::sys_write[2, bitcast[s.data, i64], s.len as i64];
    };
}

private func echo_cmd[c: Cmd] {
    if[!G_echo] {
        return;
    };
    match c.render[] {
        Ok[s] => {
            write_err["[CMD] "];
            write_err[s];
            write_err["\n"];
            text::free[s];
        },
        Err[e] => {},
    };
}

// Zork rows for the error c is about to return (book 23.7.3): the command
// line, the exit code, and what a variant means, so a report that reaches
// main says more than "ProcError.Failed"
private func attach_failure[c: Cmd, e: ProcError, code: i64] {
    match c.render[] {
        Ok[s] => {
            mut b = text::builder_new[heap::default_allocator[]];
            expr head = match e {
                ProcError.Failed => "this command failed: ",
                ProcError.Signaled => "this command was killed by a signal: ",
                _ => "while running: ",
            };
            match b.append[head] { Ok[k] => {}, Err[x] => {}, };
            match b.append[s] { Ok[k] => {}, Err[x] => {}, };
            if[code > 0] {
                mut d: array[u8, 24];
                mut n: i64 = 0;
                mut v: i64 = code;
                limit[v > 0 && n < 24] {
                    set d[23 - n] = (48 + v % 10) as u8;
                    set v         = v / 10;
                    set n += 1;
                };
                match b.append[" (exit code "] { Ok[k] => {}, Err[x] => {}, };
                match b.append[d[(24 - n) as u64 until 24] as str] { Ok[k] => {}, Err[x] => {}, };
                match b.append[")"] { Ok[k] => {}, Err[x] => {}, };
            };
            match b.to_owned[] {
                Ok[t] => {
                    zork::attach_note[t];
                    text::free[t];
                },
                Err[x] => {},
            };
            b.release[];
            text::free[s];
        },
        Err[x] => {},
    };
    match e {
        ProcError.Failed => { zork::attach_fix["Read the command's own output above; it says why it failed."]; },
        ProcError.NotFound => { zork::attach_fix["Check the program's name and that it is on PATH."]; },
        ProcError.PermissionDenied => { zork::attach_fix["The program was found but is not executable: chmod +x it."]; },
        ProcError.OpenFailed => { zork::attach_fix["A stdin/stdout/stderr redirect file could not be opened."]; },
        _ => {},
    };
}

// ---- spawning ---------------------------------------------------------------

// the name of an error, for messages and tests
func describe[e: ProcError] return[str] {
    match e {
        ProcError.NotFound => { return "NotFound"; },
        ProcError.PermissionDenied => { return "PermissionDenied"; },
        ProcError.SpawnFailed => { return "SpawnFailed"; },
        ProcError.OpenFailed => { return "OpenFailed"; },
        ProcError.OutOfMemory => { return "OutOfMemory"; },
        ProcError.Failed => { return "Failed"; },
        ProcError.Signaled => { return "Signaled"; },
        ProcError.Empty => { return "Empty"; },
        ProcError.Canceled => { return "Canceled"; },
    };
    return "";
}

// the ProcError for a (positive) errno from open or exec
func proc_error[e: i64] return[ProcError] {
    if[e == errno::ENOENT || e == errno::ENOTDIR] { return ProcError.NotFound; };
    if[e == errno::EACCES || e == errno::EPERM] { return ProcError.PermissionDenied; };
    if[e == errno::ENOMEM] { return ProcError.OutOfMemory; };
    return ProcError.SpawnFailed;
}

// s copied to at with a NUL after it; the address after the NUL
private @unsafe func put_cstr[at: i64, s: str] return[i64] {
    bytes::copy[at, bitcast[s.data, i64], s.len as i64];
    set deref[bitcast[at + s.len as i64, rawptr], u8] = 0 as u8;
    return at + s.len as i64 + 1;
}

// one heap block: argv[] (NULL-terminated), then every argument and the
// three redirect paths as C strings. Layout: [argv slots][in][out][err][args]
private @unsafe func exec_block[c: Cmd] return[i64] {
    expr n = c.args.count[];
    mut total: i64 = (n + 1) * PTR + c.in_path.len as i64 + c.out_path.len as i64
    + c.err_path.len as i64 + 3;
    over[i = 0 until n] {
        set total += c.args.get[i].len as i64 + 1;
    };
    match heap::malloc[total] {
        Ok[p] => {
            expr blkat = bitcast[p, i64];
            mut at     = blkat + (n + 1) * PTR;
            set at     = put_cstr[at, c.in_path];
            set at     = put_cstr[at, c.out_path];
            set at     = put_cstr[at, c.err_path];
            over[i = 0 until n] {
                set deref[bitcast[blkat + i * PTR, rawptr], i64] = at;
                set at                                           = put_cstr[at, c.args.get[i]];
            };
            set deref[bitcast[blkat + n * PTR, rawptr], i64] = 0;
            return blkat;
        },
        Err[e] => { return 0; },
    };
}

// the C-string redirect paths inside an exec block
private func in_cstr[c: Cmd, blk: i64] return[i64] {
    return blk + (c.args.count[] + 1) * PTR;
}

private func out_cstr[c: Cmd, blk: i64] return[i64] {
    return in_cstr[c, blk] + c.in_path.len as i64 + 1;
}

private func err_cstr[c: Cmd, blk: i64] return[i64] {
    return out_cstr[c, blk] + c.out_path.len as i64 + 1;
}

private func close_fd[fd: i64] {
    if[fd >= 0] {
        calls::sys_close[fd];
    };
}

// A view over one NUL-terminated entry in envp. Called only in the child-side
// exec search, where allocating or consulting the parent environment is wrong.
private @unsafe func cstr_at[at: i64] return[str] {
    if[at == 0] { return ""; };
    mut n: i64 = 0;
    limit[deref[bitcast[at + n, rawptr], u8] != 0][n += 1] {};
    return view[bitcast[at, ptr[u8]], n] as str;
}

// open the redirect files in the parent, so failures are the parent's;
// fds[0..3] get the descriptors, -1 = inherit. 0 or -errno.
private @unsafe func open_redirects[c: Cmd, blk: i64, fds: i64] return[i64] {
    set deref[bitcast[fds, rawptr], i64]      = 0 - 1;
    set deref[bitcast[fds + 8, rawptr], i64]  = 0 - 1;
    set deref[bitcast[fds + 16, rawptr], i64] = 0 - 1;
    if[c.in_path.len > 0] {
        expr fd = posix::open[in_cstr[c, blk], O_RDONLY | O_CLOEXEC, 0];
        if[fd < 0] { return fd; };
        set deref[bitcast[fds, rawptr], i64] = fd;
    };
    if[c.out_path.len > 0] {
        mut flags = O_WRONLY_CREAT_TRUNC;
        if[c.out_append] { set flags = O_WRONLY_CREAT_APPEND; };
        expr fd = posix::open[out_cstr[c, blk], flags | O_CLOEXEC, 420];
        if[fd < 0] { return fd; };
        set deref[bitcast[fds + 8, rawptr], i64] = fd;
    };
    if[c.err_path.len > 0] {
        mut flags = O_WRONLY_CREAT_TRUNC;
        if[c.err_append] { set flags = O_WRONLY_CREAT_APPEND; };
        expr fd = posix::open[err_cstr[c, blk], flags | O_CLOEXEC, 420];
        if[fd < 0] { return fd; };
        set deref[bitcast[fds + 16, rawptr], i64] = fd;
    };
    return 0;
}

// in the child: execve argv[0] directly when it has a '/', else each PATH
// entry in turn (execvp). Returns only on failure, with the errno to report.
private @unsafe func exec_search[argv: i64, envp: i64, prog: str] return[i64] {
    if[env::get["SIGMA_MEMCG"].len > 0] {
        // under a CI memory limit the command is the OOM killer's first
        // choice: it is retried (oom_lost), the one waiting on it is not
        mut adj: array[
            u8,
            32,
        ] = [
            47,
            112,
            114,
            111,
            99,
            47,
            115,
            101,
            108,
            102,
            47,
            111,
            111,
            109,
            95,
            115,
            99,
            111,
            114,
            101,
            95,
            97,
            100,
            106,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
            0,
        ];
        // one step (250) above the parent's, at most 1000: deeper goes first
        mut v: array[u8, 8];
        mut cur: i64 = 0;
        expr rfd     = calls::sys_openat[0 - 100, bitcast[addr[adj[0]], i64], 0, 0];
        if[rfd >= 0] {
            expr n     = calls::sys_read[rfd, bitcast[addr[v[0]], i64], 7];
            mut i: i64 = 0;
            limit[i < n && v[i] >= 48 && v[i] <= 57][i += 1] {
                set cur = cur * 10 + (v[i] as i64 - 48);
            };
            calls::sys_close[rfd];
        };
        set cur += 250;
        if[cur > 1000] {
            set cur = 1000;
        };
        // decimal without leading zeros (the kernel reads "0250" as octal)
        mut nd: i64 = 0;
        mut d: i64  = 1000;
        limit[d >= 1][d /= 10] {
            if[nd > 0 || cur / d % 10 != 0 || d == 1] {
                set v[nd] = (48 + cur / d % 10) as u8;
                set nd += 1;
            };
        };
        expr fd = calls::sys_openat[0 - 100, bitcast[addr[adj[0]], i64], 1, 0];
        if[fd >= 0] {
            calls::sys_write[fd, bitcast[addr[v[0]], i64], nd];
            calls::sys_close[fd];
        };
    };
    expr arg0 = deref[bitcast[argv, rawptr], i64];
    if[strings::find_byte[prog, 47 as u8] >= 0] {
        return 0 - calls::sys_execve[arg0, argv, envp];
    };
    // Search the environment that is actually going to execve, including a
    // Cmd::new_with PATH override, rather than the parent's original PATH.
    mut path: str  = "";
    mut found_path = false;
    mut ei: i64    = 0;
    if[envp != 0] {
        limit[deref[bitcast[envp + ei * PTR, rawptr], i64] != 0][ei += 1] {
            expr entry = cstr_at[deref[bitcast[envp + ei * PTR, rawptr], i64]];
            if[strings::starts_with[entry, "PATH="]] {
                set path       = entry[5 until entry.len];
                set found_path = true;
                break;
            };
        };
    };
    if[!found_path] { set path = "/usr/local/bin:/bin:/usr/bin"; };
    mut buf: array[u8, 4096];
    expr bufat            = bitcast[addr[buf[0]], i64];
    mut last: i64         = errno::ENOENT;
    mut seen_eacces: bool = false;
    mut start: i64        = 0;
    mut i: i64            = 0;
    limit[i <= path.len as i64][i += 1] {
        if[i == path.len as i64 || path[i] as i64 == 58] {
            mut dir = path[start until i];
            if[dir.len == 0] {
                set dir = ".";
            };
            if[dir.len as i64 + prog.len as i64 + 2 <= 4096] {
                bytes::copy[bufat, bitcast[dir.data, i64], dir.len as i64];
                set deref[bitcast[bufat + dir.len as i64, rawptr], u8] = 47 as u8;
                put_cstr[bufat + dir.len as i64 + 1, prog];
                expr r = 0 - calls::sys_execve[bufat, argv, envp];
                if[r == errno::EACCES] {
                    set seen_eacces = true;
                } elif[r != errno::ENOENT && r != errno::ENOTDIR] {
                    set last = r;
                };
            };
            set start = i + 1;
        };
    };
    if[seen_eacces && last == errno::ENOENT] {
        return errno::EACCES;
    };
    return last;
}

private func spawn_cmd[c: Cmd] return[i64!ProcError] {
    return spawn_io[c, 0 - 1, 0 - 1];
}

// spawn with the child's stdin / stdout taken from in_fd / out_fd when they
// are >= 0 (they win over the Cmd's redirect paths; the caller keeps and
// closes them). Chains are built on this.
func spawn_io[c: Cmd, in_fd: i64, out_fd: i64] return[i64!ProcError] {
    return spawn_fds[c, in_fd, out_fd, 0 - 1];
}

// spawn_io with the child's stderr too (std::process::child pipes all three)
func spawn_fds[c: Cmd, in_fd: i64, out_fd: i64, err_fd: i64] return[i64!ProcError] {
    if[c.args.count[] == 0] {
        return Err[ProcError.Empty];
    };
    echo_cmd[c];
    @unsafe {
        expr blk = exec_block[c];
        if[blk == 0] {
            return Err[ProcError.OutOfMemory];
        };
        mut fds: array[i64, 3];
        expr fdsat = bitcast[addr[fds[0]], i64];
        expr ro    = open_redirects[c, blk, fdsat];
        if[ro < 0] {
            close_fd[fds[0]]; close_fd[fds[1]]; close_fd[fds[2]];
            heap::free[bitcast[blk, voidptr]];
            return Err[ProcError.OpenFailed];
        };
        // the parent closes only what it opened; the overrides are the caller's
        mut opened: array[i64, 3];
        set opened[0] = fds[0]; set opened[1] = fds[1]; set opened[2] = fds[2];
        if[in_fd >= 0] { set fds[0] = in_fd; };
        if[out_fd >= 0] { set fds[1] = out_fd; };
        if[err_fd >= 0] { set fds[2] = err_fd; };
        // the child reports an exec failure through this close-on-exec pipe
        mut ep: array[i32, 2];
        if[calls::sys_pipe2[bitcast[addr[ep[0]], i64], O_CLOEXEC] < 0] {
            close_fd[opened[0]]; close_fd[opened[1]]; close_fd[opened[2]];
            heap::free[bitcast[blk, voidptr]];
            return Err[ProcError.SpawnFailed];
        };
        expr rd = ep[0] as i64;
        expr wr = ep[1] as i64;
        // the working directory as a C string, made before the fork (the
        // child does not allocate)
        mut dirz: i64 = 0;
        if[c.dir.len > 0] {
            match heap::malloc[c.dir.len as i64 + 1] {
                Ok[m] => { set dirz = bitcast[m, i64]; },
                Err[e] => {},
            };
            if[dirz == 0] {
                calls::sys_close[rd];
                calls::sys_close[wr];
                close_fd[opened[0]]; close_fd[opened[1]]; close_fd[opened[2]];
                heap::free[bitcast[blk, voidptr]];
                return Err[ProcError.OutOfMemory];
            };
            put_cstr[dirz, c.dir];
        };
        expr envp = child_envp[c];
        if[envp < 0] {
            calls::sys_close[rd];
            calls::sys_close[wr];
            close_fd[opened[0]]; close_fd[opened[1]]; close_fd[opened[2]];
            heap::free[bitcast[blk, voidptr]];
            if[dirz != 0] {
                heap::free[bitcast[dirz, voidptr]];
            };
            return Err[ProcError.OutOfMemory];
        };
        expr pid = posix::fork[];
        if[pid == 0] {
            // the child: no allocation, no unwinding; exit_group on any failure
            calls::sys_close[rd];
            mut k: i64 = 0;
            limit[k < 3][k += 1] {
                if[fds[k] >= 0] {
                    calls::sys_dup3[fds[k], k, 0];
                };
            };
            if[(c.flags & CMD_MERGE_ERR) != 0] {
                calls::sys_dup3[1, 2, 0];
            };
            if[(c.flags & CMD_NEW_SESSION) != 0] {
                calls::sys_setsid[];
            };
            if[(c.flags & CMD_CTTY) != 0] {
                calls::sys_ioctl[0, TIOCSCTTY, 0];
            };
            mut e: i64 = 0;
            if[dirz != 0] {
                set e = 0 - calls::sys_chdir[dirz];
            };
            if[e <= 0] {
                set e = exec_search[blk, envp, c.args.get[0]];
            };
            calls::sys_write[wr, bitcast[addr[e], i64], 8];
            calls::sys_exit_group[127];
        };
        calls::sys_close[wr];
        close_fd[opened[0]]; close_fd[opened[1]]; close_fd[opened[2]];
        heap::free[bitcast[blk, voidptr]];
        if[c.env_put.len > 0] {
            heap::free[bitcast[envp, voidptr]];
        };
        if[dirz != 0] {
            heap::free[bitcast[dirz, voidptr]];
        };
        if[pid < 0] {
            calls::sys_close[rd];
            return Err[ProcError.SpawnFailed];
        };
        mut child_errno: i64 = 0;
        mut got: i64         = 0;
        limit {
            set got = calls::sys_read[rd, bitcast[addr[child_errno], i64], 8];
            if[got != 0 - errno::EINTR] {
                break;
            };
        };
        calls::sys_close[rd];
        if[got == 8] {
            // exec failed: reap the child, report its errno
            mut st: array[i32, 2];
            calls::sys_wait4[pid, bitcast[addr[st[0]], i64], 0, 0];
            return Err[proc_error[child_errno]];
        };
        return Ok[pid];
    };
}

// ---- waiting ----------------------------------------------------------------

// a raw wait status as an exit code, or Signaled
func decode_status[st: i64] return[i64!ProcError] {
    if[(st & 127) != 0] {
        return Err[ProcError.Signaled];
    };
    return Ok[(st >> 8) & 255];
}

/*
 * Under a CI memory limit (SIGMA_MEMCG, set by tools/compiler-tools/gates.sh)
 * a command the OOM killer took (SIGKILL, or a sigc whose own child it took:
 * exit 137) is run again after a pause, up to 4 times: the memory the jobs
 * share frees as others end. Elsewhere a kill is the command's result.
 */
mut G_last_st: i64 = 0; // the raw wait status wait_code saw last

// The exit status of the process most recently reaped by wait_code. A signal
// is represented using the conventional shell value 128 + signal number.
func last_exit_code[] return[i64] {
    expr signal = G_last_st & 127;
    if[signal != 0] { return 128 + signal; };
    return (G_last_st >> 8) & 255;
}

func oom_lost[tries: i64] return[bool] {
    if[tries >= 4 || env::get["SIGMA_MEMCG"].len == 0] {
        return false;
    };
    expr sig  = G_last_st & 127;
    expr code = (G_last_st >> 8) & 255;
    if[sig != 9 && !(sig == 0 && code == 137)] {
        return false;
    };
    mut ts: array[i64, 2];
    expr ms   = (tries + 1) * 400 + calls::sys_getpid[] % 300;
    set ts[0] = ms / 1000;
    set ts[1] = (ms % 1000) * 1000000;
    @unsafe {
        calls::sys_nanosleep[bitcast[addr[ts[0]], i64], 0];
    };
    return true;
}

// wait for pid to end; its exit code (any code is Ok)
func wait_code[pid: i64] return[i64!ProcError] {
    mut st: array[i32, 2];
    mut r: i64 = 0;
    limit {
        @unsafe {
            set r = calls::sys_wait4[pid, bitcast[addr[st[0]], i64], 0, 0];
        };
        if[r != 0 - errno::EINTR] {
            break;
        };
    };
    if[r < 0] {
        return Err[ProcError.SpawnFailed];
    };
    set G_last_st = st[0] as i64 & 65535;
    return decode_status[st[0] as i64 & 65535];
}

/*
 * wait for pid to end through the runtime rt (colourless I/O): the calling
 * unit waits on a pidfd (a task is suspended, not its thread), or, where
 * pidfd_open is unavailable, polls with WNOHANG between short sleeps through
 * rt. Its exit code; Canceled when the unit is asked to cancel first (the
 * child keeps running and is still to be waited for).
 */
func wait_code_on[rt: noescape concurrency::runtime, pid: i64] return[i64!ProcError] {
    expr pfd = calls::sys_pidfd_open[pid, 0];
    if[pfd >= 0] {
        expr ok = concurrency::wait_readable[rt, pfd];
        calls::sys_close[pfd];
        if[!ok] {
            return Err[ProcError.Canceled];
        };
        return wait_code[pid];
    };
    mut st: array[i32, 2];
    limit {
        mut r: i64 = 0;
        @unsafe {
            set r = calls::sys_wait4[pid, bitcast[addr[st[0]], i64], 1, 0];
        };
        if[r == pid] {
            return decode_status[st[0] as i64 & 65535];
        };
        if[r < 0 && r != 0 - errno::EINTR] {
            return Err[ProcError.SpawnFailed];
        };
        if[rt.cancel_requested[]] {
            return Err[ProcError.Canceled];
        };
        rt.sleep[1000000];
    };
    return Err[ProcError.SpawnFailed];
}

// has pid ended? Its exit code (reaped) when it has, -2 while it runs;
// Signaled when a signal ended it (WNOHANG)
func try_wait[pid: i64] return[i64!ProcError] {
    mut st: array[i32, 2];
    mut r: i64 = 0;
    limit {
        @unsafe {
            set r = calls::sys_wait4[pid, bitcast[addr[st[0]], i64], 1, 0];
        };
        if[r != 0 - errno::EINTR] {
            break;
        };
    };
    if[r == 0] {
        return Ok[0 - 2];
    };
    if[r < 0] {
        return Err[ProcError.SpawnFailed];
    };
    return decode_status[st[0] as i64 & 65535];
}

// send signal sig to pid (a negative pid: that process group); 0 or -errno
func signal[pid: i64, sig: i64] return[i64] {
    return calls::sys_kill[pid, sig];
}

// wait_code_on, Ok only for exit code 0
func wait_on[rt: noescape concurrency::runtime, pid: i64] return[i64!ProcError] {
    expr code = wait_code_on[rt, pid]?;
    if[code != 0] {
        return Err[ProcError.Failed];
    };
    return Ok[0];
}

// wait for pid to end; Ok only for exit code 0 (nob_proc_wait)
func wait[pid: i64] return[i64!ProcError] {
    expr code = wait_code[pid]?;
    if[code != 0] {
        return Err[ProcError.Failed];
    };
    return Ok[0];
}
