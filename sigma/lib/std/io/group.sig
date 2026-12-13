/*
 * std/io/group — a set of units launched together (libsig io), after Zig
 * 0.16's Io.Group: launch any number of units into a group, then wait for
 * all of them or cancel all of them. Their results are dropped; a unit
 * reports through shared state or a channel (io/sync).
 *
 *   mut g = io::group_new[];
 *   over[i = 0 until 8] { io::group_async[i64][addr[g], rt, closure[...][] return[i64] { ... }]; };
 *   addr[g].wait[rt];          // or addr[g].cancel[rt]
 *   addr[g].deinit[];
 *
 * wait and cancel leave the group empty and ready for more units; deinit
 * frees its list (wait or cancel first: an unawaited unit keeps its frame).
 */

mode[functional];

use[std::platform::concurrency::interface];
use[std::io::concurrency];

store group {
    private mut frames: i64; // a block of frame addresses (stack_alloc'd)
    private mut len:    i64;
    private mut cap:    i64;

    // wait for every unit of the group to finish
    isolated op wait[self: noescape ptr[group], rt: noescape concurrency::runtime] {
        @unsafe {
            over[i = 0 until self.len] {
                concurrency::finish_frame[rt, deref[bitcast[self.frames + i * 8, rawptr], i64]];
            };
            set self.len = 0;
        };
    }

    // ask every unit of the group to cancel, then wait for them all
    isolated op cancel[self: noescape ptr[group], rt: noescape concurrency::runtime] {
        @unsafe {
            over[i = 0 until self.len] {
                rt.request_cancel[deref[bitcast[self.frames + i * 8, rawptr], i64]];
            };
        };
        self.wait[rt];
    }

    // how many units are still to be waited for
    isolated op pending[self: noescape ptr[group]] return[i64] {
        return self.len;
    }

    // record a launched frame (frames <= 0 need no waiting); false when the
    // list cannot grow
    isolated op add[self: noescape ptr[group], fr: i64] return[bool] {
        if[fr <= 0] {
            return true;
        };
        @unsafe {
            if[self.len == self.cap] {
                mut ncap: i64 = 512;
                if[self.cap > 0] {
                    set ncap = self.cap * 2;
                };
                expr nb = interface::stack_alloc[ncap * 8];
                if[interface::failed[nb]] {
                    return false;
                };
                over[i = 0 until self.len] {
                    set deref[
                        bitcast[nb + i * 8, rawptr],
                        i64,
                    ] = deref[bitcast[self.frames + i * 8, rawptr], i64];
                };
                if[self.cap > 0] {
                    interface::stack_release[self.frames, self.cap * 8];
                };
                set self.frames = nb;
                set self.cap    = ncap;
            };
            set deref[bitcast[self.frames + self.len * 8, rawptr], i64] = fr;
            set self.len += 1;
            return true;
        };
    }

    // free the list (wait or cancel first)
    isolated op deinit[self: noescape ptr[group]] {
        @unsafe {
            if[self.cap > 0] {
                interface::stack_release[self.frames, self.cap * 8];
            };
            set self.frames = 0;
            set self.cap    = 0;
            set self.len    = 0;
        };
    }
}

isolated func group_new[] return[group] {
    return group[frames = 0, len = 0, cap = 0];
}

// launch f into the group g (concurrently when the runtime can, else inline
// now, as concurrency::async)
isolated func group_async[T][
    g: noescape ptr[group],
    rt: noescape concurrency::runtime,
    f: isolated closure[] return[T],
] {
    expr fu = concurrency::async[T][rt, f];
    expr fr = concurrency::frame_of[T][fu];
    if[!g.add[fr]] {
        // nowhere to record it: wait for it now rather than lose it
        concurrency::finish_frame[rt, fr];
    };
}

// launch f into g concurrently with the caller, or fail with Unavailable
isolated func group_concurrent[T][
    g: noescape ptr[group],
    rt: noescape concurrency::runtime,
    f: isolated closure[] return[T],
] return[bool!concurrency::ConcurrencyError] {
    expr fu = concurrency::concurrent[T][rt, f]?;
    expr fr = concurrency::frame_of[T][fu];
    if[!g.add[fr]] {
        concurrency::finish_frame[rt, fr];
    };
    return Ok[true];
}
