/*
 * std/io/hold — hold a program's own output while a full-screen view (a
 * transcript reader, a picker on the alternate screen) owns the terminal,
 * then write it out where it would have gone.
 *
 *   mut h = hold::hold_new[];
 *   expr hp = addr[h];
 *   if[hp.begin[]] {
 *       // stdout and stderr now go to a memory file; draw the view on
 *       // hp.tty_fd[], the terminal they had
 *       ...
 *       hp.end[];          // the held bytes reach the terminal, in order
 *   };
 *
 * A single-threaded program that keeps working while the view is up (a
 * stream that goes on arriving) keeps writing as usual; nothing it writes
 * lands on the view, and the primary screen it drew on, which the alternate
 * screen preserves, gets every byte afterwards, so relative cursor moves
 * still add up. Children started while held write into the hold too, since
 * they inherit descriptors 1 and 2.
 */

mode[functional];

use[std::platform::syscall::calls];

const MFD_CLOEXEC: i64 = 1;
const CHUNK: i64       = 65536;

store hold {
    mut active: bool;
    mut file:   i64; // the memory file, or -1
    mut out:    i64; // descriptors 1 and 2 as they were
    mut err:    i64;

    // Point descriptors 1 and 2 at a memory file. False (nothing changed)
    // when the kernel has no memfd or a descriptor could not be saved.
    op begin[self: noescape ptr[hold]] return[bool] {
        return hold_begin[self];
    }

    // the terminal stderr had: where the view draws
    op tty_fd[self: noescape ptr[hold]] return[i64] {
        if[self.active] { return self.err; };
        return 2;
    }

    // bytes held so far
    op held[self: noescape ptr[hold]] return[i64] {
        if[!self.active] { return 0; };
        return calls::sys_lseek[self.file, 0, 1];
    }

    // Put 1 and 2 back and write the held bytes to the terminal stderr had
    // (stdout and stderr shared it while held, so one stream keeps the order).
    op end[self: noescape ptr[hold]] {
        hold_end[self];
    }
}

func hold_new[] return[hold] {
    return hold[active = false, file = 0 - 1, out = 0 - 1, err = 0 - 1];
}

private func hold_begin[h: noescape ptr[hold]] return[bool] {
    @unsafe {
        if[h.active] { return true; };
        mut name: array[u8, 8] = [116, 101, 114, 109, 45, 104, 0, 0]; // "term-h"
        expr f                 = calls::sys_memfd_create[bitcast[addr[name[0]], i64], MFD_CLOEXEC];
        if[f < 0] { return false; };
        expr o = calls::sys_dup[1];
        expr e = calls::sys_dup[2];
        if[o < 0 || e < 0] {
            if[o >= 0] { calls::sys_close[o]; };
            if[e >= 0] { calls::sys_close[e]; };
            calls::sys_close[f];
            return false;
        };
        calls::sys_dup3[f, 1, 0];
        calls::sys_dup3[f, 2, 0];
        set h.file   = f;
        set h.out    = o;
        set h.err    = e;
        set h.active = true;
        return true;
    };
}

private func hold_end[h: noescape ptr[hold]] {
    @unsafe {
        if[!h.active] { return; };
        calls::sys_dup3[h.out, 1, 0];
        calls::sys_dup3[h.err, 2, 0];
        calls::sys_close[h.out];
        calls::sys_close[h.err];
        set h.active = false;
        calls::sys_lseek[h.file, 0, 0];
        mut buf: array[u8, 65536];
        expr at = bitcast[addr[buf[0]], i64];
        limit {
            expr n = calls::sys_read[h.file, at, CHUNK];
            if[n <= 0] { break; };
            mut done: i64 = 0;
            limit[done < n] {
                expr w = calls::sys_write[2, at + done, n - done];
                if[w <= 0] { break; };
                set done += w;
            };
        };
        calls::sys_close[h.file];
        set h.file = 0 - 1;
    };
}
