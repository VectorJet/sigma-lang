/*
 * std/sync/shared — memory shared between threads, safely (book 5.13).
 *
 * A handle owns one reference to a counted block of shared memory. The
 * block's address is a private field, so a handle can only come from the
 * constructor or from `clone`; handles are `own`, so a thread gets its own
 * reference by `move` into the spawned closure, and the last `drop` frees the
 * block. The shared data is reachable only through atomic operations (Counter)
 * or mutex-guarded operations (Shared[T], Chan[T]; T must be sendable, S021), so there is no race to reason about and
 * no way to touch the block after it is freed (use after drop is S017).
 *
 *   mut n = shared::counter_new[]?;
 *   expr mine = n.clone[];
 *   expr t = thread::spawn[closure[move[mine]][] { mine.add[1]; mine.drop[]; }];
 *   thread::join[t];
 *   n.get[];  n.drop[];
 *
 * Blocks come from the page allocator (one page each), so the module needs no
 * global state and every operation is `isolated`.
 */

mode[functional];

use[std::alloc::page];
use[std::sync::atomic];
use[std::sync::channel];
use[std::sync::mutex];
use[channel_new from std::sync::channel];

errset SharedError {
    OutOfMemory;
    Closed;
}

const BLOCK: i64   = 4096;
const CH_OFF: i64  = 64; // the channel[T] inside a Chan block
const VAL_OFF: i64 = 8;  // the value inside a Counter block

// ---- Counter: a shared atomic i64 ---------------------------------------------------------------------------

store Counter {
    private blk: i64;

    isolated op add[self: Counter, n: i64] return[i64] {
        @unsafe {
            return atomic::fetch_add64[self.blk + VAL_OFF, n];
        };
    }
    isolated op get[self: Counter] return[i64] {
        @unsafe {
            return atomic::load64[self.blk + VAL_OFF];
        };
    }
    isolated op set_to[self: Counter, n: i64] {
        @unsafe {
            atomic::store64[self.blk + VAL_OFF, n];
        };
    }
    isolated op compare_exchange[self: Counter, expected: i64, desired: i64] return[bool] {
        @unsafe {
            return atomic::compare_exchange64[self.blk + VAL_OFF, expected, desired];
        };
    }
    // another owned reference to the same counter
    isolated op clone[self: Counter] return[own Counter] {
        @unsafe {
            atomic::fetch_add64[self.blk, 1];
        };
        return Counter[blk = self.blk];
    }
    // give up this reference; the last one frees the block
    isolated op drop[self: own Counter] {
        @unsafe {
            if[atomic::fetch_sub64[self.blk, 1] == 1] {
                page::page_allocator[].free_addr[self.blk, BLOCK, 16];
            };
        };
    }
}

isolated func counter_new[start: i64] return[own Counter!SharedError] {
    @unsafe {
        match page::page_allocator[].alloc_addr[BLOCK, 16] {
            Ok[p] => {
                atomic::store64[p, 1];
                atomic::store64[p + VAL_OFF, start];
                return Ok[Counter[blk = p]];
            },
            Err[e] => {
                return Err[SharedError.OutOfMemory];
            },
        };
    };
}

// ---- Chan[T]: a bounded blocking queue between threads -------------------------------------------------------

store Chan[T] {
    private blk: i64;

    // false when the channel is closed
    isolated op send[self: Chan[T], v: T] return[bool] {
        @unsafe {
            expr cp = bitcast[self.blk + CH_OFF, ptr[channel::channel[T]]];
            return cp.send[v];
        };
    }
    // blocks for a value; Closed once the channel is closed and drained
    isolated op recv[self: Chan[T]] return[T!SharedError] {
        @unsafe {
            expr cp = bitcast[self.blk + CH_OFF, ptr[channel::channel[T]]];
            mut got: array[T, 1];
            if[cp.recv_into[bitcast[addr[got[0]], i64]]] {
                return Ok[got[0]];
            };
            return Err[SharedError.Closed];
        };
    }
    isolated op close[self: Chan[T]] {
        @unsafe {
            expr cp = bitcast[self.blk + CH_OFF, ptr[channel::channel[T]]];
            cp.close[];
        };
    }
    isolated op clone[self: Chan[T]] return[own Chan[T]] {
        @unsafe {
            atomic::fetch_add64[self.blk, 1];
        };
        return Chan[T][blk = self.blk];
    }
    isolated op drop[self: own Chan[T]] {
        @unsafe {
            if[atomic::fetch_sub64[self.blk, 1] == 1] {
                expr cp = bitcast[self.blk + CH_OFF, ptr[channel::channel[T]]];
                cp.deinit[];
                page::page_allocator[].free_addr[self.blk, BLOCK, 16];
            };
        };
    }
}

// T must be sendable (no addresses): require_sendable rejects str, slices, pointers, ...
isolated func chan_new[T][cap: i64] return[own Chan[T]!SharedError] {
    require_sendable(T);
    @unsafe {
        expr pg = page::page_allocator[];
        match pg.alloc_addr[BLOCK, 16] {
            Ok[p] => {
                match channel_new[T][pg, cap] {
                    Ok[ch] => {
                        atomic::store64[p, 1];
                        set deref[bitcast[p + CH_OFF, ptr[channel::channel[T]]]] = ch;
                        return Ok[Chan[T][blk = p]];
                    },
                    Err[e] => {
                        pg.free_addr[p, BLOCK, 16];
                        return Err[SharedError.OutOfMemory];
                    },
                };
            },
            Err[e] => {
                return Err[SharedError.OutOfMemory];
            },
        };
    };
}

/*
 * ---- Shared[T]: a mutex-guarded value -----------------------------------------------------------------------------
 *
 * Block: refcount at 0, the mutex word at 8, the value at 64. Reads and
 * writes happen with the mutex held; `update` applies an isolated function
 * to the value under the lock.
 */

const MU_OFF: i64 = 8;
const SV_OFF: i64 = 64;

store Shared[T] {
    private blk: i64;

    isolated op get[self: Shared[T]] return[T] {
        @unsafe {
            mutex::lock_at[self.blk + MU_OFF];
            expr v = deref[bitcast[self.blk + SV_OFF, ptr[T]]];
            mutex::unlock_at[self.blk + MU_OFF];
            return v;
        };
    }
    isolated op set_to[self: Shared[T], v: T] {
        @unsafe {
            mutex::lock_at[self.blk + MU_OFF];
            set deref[bitcast[self.blk + SV_OFF, ptr[T]]] = v;
            mutex::unlock_at[self.blk + MU_OFF];
        };
    }
    // value = f[value], atomically with respect to other threads
    isolated op update[self: Shared[T], f: isolated func[T] return[T]] {
        @unsafe {
            mutex::lock_at[self.blk + MU_OFF];
            set deref[bitcast[self.blk + SV_OFF, ptr[T]]] = f[deref[bitcast[self.blk + SV_OFF, ptr[T]]]];
            mutex::unlock_at[self.blk + MU_OFF];
        };
    }
    isolated op clone[self: Shared[T]] return[own Shared[T]] {
        @unsafe {
            atomic::fetch_add64[self.blk, 1];
        };
        return Shared[T][blk = self.blk];
    }
    isolated op drop[self: own Shared[T]] {
        @unsafe {
            if[atomic::fetch_sub64[self.blk, 1] == 1] {
                page::page_allocator[].free_addr[self.blk, BLOCK, 16];
            };
        };
    }
}

isolated func shared_new[T][initial: T] return[own Shared[T]!SharedError] {
    require_sendable(T);
    @unsafe {
        match page::page_allocator[].alloc_addr[BLOCK, 16] {
            Ok[p] => {
                atomic::store64[p, 1];
                set deref[bitcast[p + SV_OFF, ptr[T]]] = initial;
                return Ok[Shared[T][blk = p]];
            },
            Err[e] => {
                return Err[SharedError.OutOfMemory];
            },
        };
    };
}
