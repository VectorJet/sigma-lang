/*
 * std/sync/atomic — atomic memory operations and parking (libsig sync).
 *
 * Everything works on the address of a naturally aligned 32- or 64-bit word
 * (i64 addresses, as elsewhere in libsig), so it can cross threads as a
 * plain captured integer. The hardware operations are
 * std/platform/atomic/ops (native per architecture, explicit orderings);
 * this module uses them at sequentially consistent ordering, adds parking
 * and the typed cells. Use ops directly for weaker orderings.
 *
 * All functions are `isolated`, so spawned closures (std/thread) may call
 * them. wait32 / wake park and unpark on a 32-bit word
 * (std/platform/concurrency/interface), the blocking primitive behind
 * mutex, rwlock, semaphore and channel.
 */

mode[functional];

use[std::platform::atomic::ops];
use[std::platform::concurrency::interface];

// The hardware operations are platform::atomic::ops (lock-prefixed on amd64,
// ldaxr/stlxr loops on arm64, amo* / lr-sc on rv64). Here they are used at
// sequentially consistent ordering.
isolated func fence[] {
    ops::fence_seqcst[];
}

// ---- loads, stores, compare-exchange: the value that was there ---------------------------------------

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func load32[a: i64] return[i64] {
    return ops::load32_seqcst[a];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func load64[a: i64] return[i64] {
    return ops::load64_seqcst[a];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func store32[a: i64, v: i64] {
    ops::store32_seqcst[a, v];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func store64[a: i64, v: i64] {
    ops::store64_seqcst[a, v];
}

// store d if the word holds e; the value that was there
// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func cas32[a: i64, e: i64, d: i64] return[i64] {
    return ops::cas32_seqcst[a, e, d];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func cas64[a: i64, e: i64, d: i64] return[i64] {
    return ops::cas64_seqcst[a, e, d];
}

// ---- read-modify-write (the old value is returned) ---------------------------------------------------

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func exchange32[a: i64, v: i64] return[i64] {
    return ops::xchg32_seqcst[a, v];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func exchange64[a: i64, v: i64] return[i64] {
    return ops::xchg64_seqcst[a, v];
}

// 32-bit arithmetic wraps modulo 2^32
// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func fetch_add32[a: i64, n: i64] return[i64] {
    return ops::fetch_add32_seqcst[a, n];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
private isolated @unsafe func fetch_sub32[a: i64, n: i64] return[i64] {
    return ops::fetch_add32_seqcst[a, 0 - n];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func fetch_add64[a: i64, n: i64] return[i64] {
    return ops::fetch_add64_seqcst[a, n];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func fetch_sub64[a: i64, n: i64] return[i64] {
    return ops::fetch_add64_seqcst[a, 0 - n];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func fetch_and64[a: i64, m: i64] return[i64] {
    return ops::fetch_and64_seqcst[a, m];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func fetch_or64[a: i64, m: i64] return[i64] {
    return ops::fetch_or64_seqcst[a, m];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func fetch_xor64[a: i64, m: i64] return[i64] {
    return ops::fetch_xor64_seqcst[a, m];
}

// no instruction for these on amd64 / arm64 (without LSE): a compare-exchange loop
// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func fetch_max64[a: i64, v: i64] return[i64] {
    limit {
        expr cur = load64[a];
        if[cur >= v] {
            return cur;
        };
        if[cas64[a, cur, v] == cur] {
            return cur;
        };
    };
    return 0;
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func fetch_min64[a: i64, v: i64] return[i64] {
    limit {
        expr cur = load64[a];
        if[cur <= v] {
            return cur;
        };
        if[cas64[a, cur, v] == cur] {
            return cur;
        };
    };
    return 0;
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func compare_exchange64[a: i64, e: i64, d: i64] return[bool] {
    return cas64[a, e, d] == e;
}

// ---- parking ----------------------------------------------------------------------------------------------

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func wait32[a: i64, v: i64] {
    interface::park[a, v];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
private isolated @unsafe func wake[a: i64, n: i64] {
    interface::unpark[a, n];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
private isolated @unsafe func wake_all[a: i64] {
    interface::unpark[a, 2147483647];
}

// ---- a spin hint ------------------------------------------------------------------------------------------------

// give other threads a chance while polling
isolated func yield_now[] {
    interface::yield_now[];
}

// ---- typed atomic cells -----------------------------------------------------------------------------------------

// A 64-bit atomic integer. The cell lives wherever the store does; share it
// between threads by capturing its address (bitcast[addr[cell], i64]).
store[sync] atomic_i64 {
    private mut v: i64;

    isolated op get[self: noescape ptr[atomic_i64]] return[i64] {
        @unsafe {
            return load64[bitcast[self, i64]];
        };
    }

    isolated op set_to[self: noescape ptr[atomic_i64], n: i64] {
        @unsafe {
            store64[bitcast[self, i64], n];
        };
    }

    isolated op add[self: noescape ptr[atomic_i64], n: i64] return[i64] {
        @unsafe {
            return fetch_add64[bitcast[self, i64], n];
        };
    }

    isolated op sub[self: noescape ptr[atomic_i64], n: i64] return[i64] {
        @unsafe {
            return fetch_sub64[bitcast[self, i64], n];
        };
    }

    isolated op swap_with[self: noescape ptr[atomic_i64], n: i64] return[i64] {
        @unsafe {
            return exchange64[bitcast[self, i64], n];
        };
    }

    isolated op compare_exchange[self: noescape ptr[atomic_i64], e: i64, d: i64] return[bool] {
        @unsafe {
            return compare_exchange64[bitcast[self, i64], e, d];
        };
    }
}

func atomic_i64_new[n: i64] return[atomic_i64] {
    return atomic_i64[v = n];
}

// A 32-bit atomic word: the unit the locks and parking are built from.
// Its operations take the cell by typed pointer, so no integer address is
// involved; they return the previous value unless noted.
store[sync] atomic_u32 {
    private mut v: i32;

    isolated op load[self: noescape ptr[atomic_u32]] return[i64] {
        @unsafe {
            return load32[bitcast[self, i64]];
        };
    }
    isolated op store_to[self: noescape ptr[atomic_u32], n: i64] {
        @unsafe {
            store32[bitcast[self, i64], n];
        };
    }
    // compare-and-swap: the value that was there (== e on success)
    isolated op cas[self: noescape ptr[atomic_u32], e: i64, d: i64] return[i64] {
        @unsafe {
            return cas32[bitcast[self, i64], e, d];
        };
    }
    isolated op exchange[self: noescape ptr[atomic_u32], n: i64] return[i64] {
        @unsafe {
            return exchange32[bitcast[self, i64], n];
        };
    }
    isolated op fetch_add[self: noescape ptr[atomic_u32], n: i64] return[i64] {
        @unsafe {
            return fetch_add32[bitcast[self, i64], n];
        };
    }
    isolated op fetch_sub[self: noescape ptr[atomic_u32], n: i64] return[i64] {
        @unsafe {
            return fetch_sub32[bitcast[self, i64], n];
        };
    }
    // sleep while the word equals expected (park); wakeups can be spurious
    isolated op wait[self: noescape ptr[atomic_u32], expected: i64] {
        @unsafe {
            wait32[bitcast[self, i64], expected];
        };
    }
    isolated op wake_n[self: noescape ptr[atomic_u32], n: i64] {
        @unsafe {
            wake[bitcast[self, i64], n];
        };
    }
    isolated op wake_every[self: noescape ptr[atomic_u32]] {
        @unsafe {
            wake_all[bitcast[self, i64]];
        };
    }
}

isolated func atomic_u32_new[n: i64] return[atomic_u32] {
    return atomic_u32[v = n as i32];
}

// An atomic flag (0 / 1)
store[sync] atomic_bool {
    private mut v: i64;

    isolated op get[self: noescape ptr[atomic_bool]] return[bool] {
        @unsafe {
            return load64[bitcast[self, i64]] != 0;
        };
    }

    isolated op set_to[self: noescape ptr[atomic_bool], b: bool] {
        @unsafe {
            if[b] {
                store64[bitcast[self, i64], 1];
            } else {
                store64[bitcast[self, i64], 0];
            };
        };
    }

    // set the flag; the previous value (a test-and-set)
    isolated op set_and_get[self: noescape ptr[atomic_bool]] return[bool] {
        @unsafe {
            return exchange64[bitcast[self, i64], 1] != 0;
        };
    }
}

func atomic_bool_new[b: bool] return[atomic_bool] {
    if[b] {
        return atomic_bool[v = 1];
    };
    return atomic_bool[v = 0];
}
