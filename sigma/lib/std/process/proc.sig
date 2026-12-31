/*
 * std/process/proc — many children at once (libsig process), after nob.h's
 * Nob_Procs and nob_cmd_run(..., .async = &procs, .max_procs = n).
 *
 * A Procs is a pool of running children with a limit (0 = the number of
 * CPUs this process may run on). run starts a command, first waiting for a
 * slot when the pool is full; wait_all waits for every child and reports
 * whether all of them exited 0:
 *
 *   mut ps = proc::procs_new[0];
 *   over[i = 0 until n] {
 *       c.arg["cc"]; c.arg["-c"]; c.arg[srcs[i]]; ...
 *       ps.run[c]?;                     // resets c, as cmd.run does
 *   };
 *   ps.wait_all[]?;                     // Err[Failed] when any child failed
 *
 * A slot is freed by whichever child ends first (waitid with WNOWAIT peeks
 * at the next finished child; only pool members are reaped, so other
 * children of the program are left alone).
 */

mode[functional];

use[std::alloc::heap];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::process::cmd];
use[std::platform::syscall::calls];
use[std::platform::syscall::errno];

const P_ALL: i64   = 0;
const WEXITED: i64 = 4;
const WNOWAIT: i64 = 16777216;

// how many CPUs this process may run on (sched_getaffinity), at least 1
/*
 * keep this process, and every program it starts from now on, to n of the
 * CPUs it may use (sched_setaffinity, which children inherit). A job count
 * handed down a tree of tools multiplies; a CPU set cannot. Nothing
 * changes when n < 1 or it may already use no more than n.
 */
func limit_cpus[n: i64] {
    mut mask: array[u64, 16];
    mut r: i64 = 0;
    @unsafe {
        set r = calls::sys_sched_getaffinity[0, 128, bitcast[addr[mask[0]], i64]];
    };
    if[n < 1 || r <= 0 || nprocs[] <= n] {
        return;
    };
    mut left: i64 = n;
    limit[w = 0][w < 16][w += 1] {
        mut x    = mask[w];
        mut keep = 0 as u64;
        limit[x != 0 as u64 && left > 0] {
            expr rest = x & (x - 1 as u64);
            set keep  = keep | (x - rest);
            set x     = rest;
            set left -= 1;
        };
        set mask[w] = keep;
    };
    @unsafe {
        calls::sys_sched_setaffinity[0, 128, bitcast[addr[mask[0]], i64]];
    };
}

func nprocs[] return[i64] {
    mut mask: array[u64, 16];
    mut r: i64 = 0;
    @unsafe {
        set r = calls::sys_sched_getaffinity[0, 128, bitcast[addr[mask[0]], i64]];
    };
    if[r <= 0] {
        return 1;
    };
    mut n: i64 = 0;
    mut w: i64 = 0;
    limit[w < 16 && w * 8 < r][w += 1] {
        mut x = mask[w];
        limit[x != 0 as u64] {
            set x = x & (x - 1 as u64);
            set n += 1;
        };
    };
    if[n < 1] {
        return 1;
    };
    return n;
}

store Procs {
    mut pids:     vector[i64];
    mut max:      i64;
    mut failed:   i64; // children that failed since the last wait_all
    mut ended:    i64; // children that have ended, in all
    mut crashed:  i64; // of them, those a signal killed, in all
    mut last_err: cmd::ProcError;

    // how many children have ended since the pool was made (a progress count)
    op finished[self: Procs] return[i64] {
        return self.ended;
    }

    // how many children a signal has killed since the pool was made
    op signaled[self: Procs] return[i64] {
        return self.crashed;
    }

    op count[self: Procs] return[i64] {
        return self.pids.count[];
    }

    // record how child i ended and drop it from the pool
    op settle[self: Procs, i: i64] {
        expr pid = self.pids.swap_remove[i];
        set self.ended += 1;
        match cmd::wait[pid] {
            Ok[x] => {},
            Err[e] => {
                set self.failed += 1;
                set self.last_err = e;
                match e {
                    cmd::ProcError.Signaled => { set self.crashed += 1; },
                    _ => {},
                };
            },
        };
    }

    // wait until one child has ended (the first to finish)
    op wait_one[self: Procs] {
        if[self.pids.count[] == 0] {
            return;
        };
        // siginfo_t: si_pid is the int at byte 16
        mut si: array[i64, 16];
        mut r: i64 = 0;
        limit {
            set si[2] = 0;
            @unsafe {
                set r = calls::sys_waitid[P_ALL, 0, bitcast[addr[si[0]], i64], WEXITED | WNOWAIT, 0];
            };
            if[r != 0 - errno::EINTR] {
                break;
            };
        };
        if[r == 0] {
            expr pid = si[2] & 4294967295;
            over[i = 0 until self.pids.count[]] {
                if[self.pids.get[i as i64] == pid] {
                    self.settle[i as i64];
                    return;
                };
            };
        };
        // the finished child is not ours (or waitid failed): wait for our oldest
        self.settle[0];
    }

    // start c in the pool, waiting for a free slot first; resets c
    op run[self: Procs, c: cmd::Cmd] return[i64!cmd::ProcError] {
        limit[self.pids.count[] >= self.max] {
            self.wait_one[];
        };
        expr r = c.spawn[];
        c.reset[];
        match r {
            Ok[pid] => {
                match self.pids.push[pid] {
                    Ok[n] => {},
                    Err[e] => {
                        cmd::wait[pid];
                        return Err[cmd::ProcError.OutOfMemory];
                    },
                };
                return Ok[pid];
            },
            Err[e] => { return Err[e]; },
        };
    }

    // wait for every child; Ok when all of them (since the last wait_all)
    // exited 0, else the last failure's error (nob_procs_wait)
    op wait_all[self: Procs] return[i64!cmd::ProcError] {
        limit[self.pids.count[] > 0] {
            self.wait_one[];
        };
        expr f          = self.failed;
        set self.failed = 0;
        if[f > 0] {
            return Err[self.last_err];
        };
        return Ok[0];
    }

    // how many children failed since the last wait_all
    op failures[self: Procs] return[i64] {
        return self.failed;
    }

    op deinit[self: Procs] {
        self.pids.deinit[];
    }
}

// a pool of at most max children (0: one per CPU)
func procs_new[max: i64] return[Procs] {
    mut m = max;
    if[m <= 0] {
        set m = nprocs[];
    };
    return Procs[
        pids = vector_new[i64][heap::default_allocator[]],
        max = m,
        failed = 0,
        crashed = 0,
        ended = 0,
        last_err = cmd::ProcError.Failed,
    ];
}
