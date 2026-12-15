/*
 * std/process/chain — pipelines (libsig process), after nob.h's
 * nob_chain_begin / nob_chain_cmd / nob_chain_end: a | b | c without a shell.
 *
 *   mut ch = chain::begin[];        // or begin_from["in.txt"]
 *   c.arg["cat"];  c.arg["log.txt"];   ch.cmd[c]?;
 *   c.arg["grep"]; c.arg["error"];     ch.cmd[c]?;
 *   c.arg["wc"];   c.arg["-l"];        ch.cmd[c]?;
 *   ch.end[]?;                           // or end_to["count.txt"]
 *
 * Each stage starts as soon as it is added, its stdin the previous stage's
 * stdout. The last stage is held back until end, which gives it the chain's
 * output (inherited, or a file) and waits for every stage. end is Ok only
 * when every stage exited 0 (bash's pipefail).
 */

mode[functional];

use[std::alloc::heap];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::process::cmd];
use[std::platform::syscall::calls];

const O_CLOEXEC: i64 = 524288;

store Chain {
    mut pending:     cmd::Cmd; // the stage not started yet
    mut has_pending: bool;
    mut prev_rd:     i64;      // read end feeding the next stage (-1: none yet)
    mut pids:        vector[i64];
    mut in_path:     str;      // the first stage's stdin ("" = inherit)
    mut err:         i64;      // 0, or 1 + the ProcError of a failed start
    mut first_err:   cmd::ProcError;
    mut failed_name: str;      // argv[0] for the first stage that failed to start
    mut last_status: i64;      // shell status when a stage ran but exited nonzero

    // start the pending stage with its stdout into a new pipe
    op flush[self: Chain] {
        if[!self.has_pending] {
            return;
        };
        mut p: array[i32, 2];
        mut r: i64 = 0;
        @unsafe {
            set r = calls::sys_pipe2[bitcast[addr[p[0]], i64], O_CLOEXEC];
        };
        if[r < 0] {
            self.fail[cmd::ProcError.SpawnFailed];
            return;
        };
        self.start[p[1] as i64];
        calls::sys_close[p[1] as i64];
        if[self.prev_rd >= 0] {
            calls::sys_close[self.prev_rd];
        };
        set self.prev_rd = p[0] as i64;
    }

    op fail[self: Chain, e: cmd::ProcError] {
        if[self.err == 0] {
            set self.err       = 1;
            set self.first_err = e;
        };
    }

    // start the pending stage writing to out_fd (-1: its own stdout)
    op start[self: Chain, out_fd: i64] {
        if[self.prev_rd < 0 && self.in_path.len > 0] {
            self.pending.stdin[self.in_path];
        };
        match cmd::spawn_io[self.pending, self.prev_rd, out_fd] {
            Ok[pid] => {
                match self.pids.push[pid] {
                    Ok[n] => {},
                    Err[e] => { self.fail[cmd::ProcError.OutOfMemory]; },
                };
            },
            Err[e] => {
                if[self.err == 0 && self.pending.count[] > 0] {
                    set self.failed_name = self.pending.get[0];
                };
                self.fail[e];
            },
        };
        self.pending.reset[];
        set self.has_pending = false;
    }

    // add a stage: c's arguments and stderr redirect are copied; c is reset
    op cmd[self: Chain, c: cmd::Cmd] return[i64!cmd::ProcError] {
        self.flush[];
        self.pending.extend[c];
        set self.pending.env_put = c.env_put;
        if[(c.flags & cmd::CMD_MERGE_ERR) != 0] {
            self.pending.stderr_to_stdout[];
        };
        if[c.err_path.len > 0] {
            if[c.err_append] { self.pending.stderr_append[c.err_path]; }
            else { self.pending.stderr[c.err_path]; };
        };
        set self.has_pending = true;
        c.reset[];
        if[self.err != 0] {
            return Err[self.first_err];
        };
        return Ok[0];
    }

    // run the last stage to the inherited stdout and wait for every stage
    op end[self: Chain] return[i64!cmd::ProcError] {
        return self.end_to[""];
    }

    // run the last stage with its stdout to path ("" = inherit) and wait
    op end_to[self: Chain, path: str] return[i64!cmd::ProcError] {
        if[self.has_pending] {
            if[path.len > 0] {
                self.pending.stdout[path];
            };
            self.start[0 - 1];
        };
        if[self.prev_rd >= 0] {
            calls::sys_close[self.prev_rd];
            set self.prev_rd = 0 - 1;
        };
        mut failed: bool         = false;
        mut last: cmd::ProcError = cmd::ProcError.Failed;
        set self.last_status     = 0;
        over[i = 0 until self.pids.count[]] {
            match cmd::wait[self.pids.get[i as i64]] {
                Ok[x] => {},
                Err[e] => {
                    set failed = true;
                    set last   = e;
                    if[e == cmd::ProcError.Failed || e == cmd::ProcError.Signaled] {
                        set self.last_status = cmd::last_exit_code[];
                    };
                },
            };
        };
        self.pids.clear[];
        expr start_err = self.err;
        set self.err   = 0;
        if[start_err != 0] {
            return Err[self.first_err];
        };
        if[failed] {
            return Err[last];
        };
        return Ok[0];
    }

    // run the last stage with stdout appended to path, then wait for every stage
    op end_append_to[self: Chain, path: str] return[i64!cmd::ProcError] {
        if[self.has_pending] {
            if[path.len > 0] { self.pending.stdout_append[path]; };
            self.start[0 - 1];
        };
        if[self.prev_rd >= 0] {
            calls::sys_close[self.prev_rd];
            set self.prev_rd = 0 - 1;
        };
        mut failed: bool         = false;
        mut last: cmd::ProcError = cmd::ProcError.Failed;
        set self.last_status     = 0;
        over[i = 0 until self.pids.count[]] {
            match cmd::wait[self.pids.get[i as i64]] {
                Ok[x] => {},
                Err[e] => {
                    set failed = true;
                    set last   = e;
                    if[e == cmd::ProcError.Failed || e == cmd::ProcError.Signaled] {
                        set self.last_status = cmd::last_exit_code[];
                    };
                },
            };
        };
        self.pids.clear[];
        expr start_err = self.err;
        set self.err   = 0;
        if[start_err != 0] { return Err[self.first_err]; };
        if[failed] { return Err[last]; };
        return Ok[0];
    }

    op failure_name[self: Chain] return[str] {
        return self.failed_name;
    }

    op failure_status[self: Chain] return[i64] {
        return self.last_status;
    }

    op deinit[self: Chain] {
        self.pending.deinit[];
        self.pids.deinit[];
    }
}

// a chain whose first stage reads the inherited stdin
func begin[] return[Chain] {
    return begin_from[""];
}

// a chain whose first stage reads the file at path
func begin_from[path: str] return[Chain] {
    return Chain[
        pending = cmd::new[],
        has_pending = false,
        prev_rd = 0 - 1,
        pids = vector_new[i64][heap::default_allocator[]],
        in_path = path,
        err = 0,
        first_err = cmd::ProcError.Failed,
        failed_name = "",
        last_status = 0,
    ];
}
