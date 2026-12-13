/*
 * std/sync/semaphore — a counting semaphore (libsig sync), on a futex word.
 * acquire takes one permit, sleeping while there are none; release adds
 * permits and wakes that many sleepers. Not fair.
 *
 *   mut sem = semaphore_new[3];          // three permits
 *   sem.acquire[];  ...;  sem.release[1];
 *
 * Share by address, as with mutex (see its header).
 */

mode[functional];

use[std::sync::atomic];

store semaphore {
    mut permits: atomic::atomic_u32;

    isolated op acquire[self: noescape ptr[semaphore]] {
        acquire_word[self];
    }

    isolated op try_acquire[self: noescape ptr[semaphore]] return[bool] {
        return try_acquire_word[self];
    }

    isolated op release[self: noescape ptr[semaphore], n: i64] {
        release_word[self, n];
    }

    // permits available right now (a snapshot)
    isolated op available[self: noescape ptr[semaphore]] return[i64] {
        expr pp = addr[self.permits];
        return pp.load[];
    }
}

isolated func semaphore_new[n: i64] return[semaphore] {
    return semaphore[permits = atomic::atomic_u32_new[n]];
}

isolated func acquire_word[s: noescape ptr[semaphore]] {
    expr pp = addr[s.permits];
    limit {
        expr v = pp.load[];
        if[v > 0] {
            if[pp.cas[v, v - 1] == v] {
                return;
            };
        } else {
            pp.wait[0];
        };
    };
}

isolated func try_acquire_word[s: noescape ptr[semaphore]] return[bool] {
    expr pp = addr[s.permits];
    limit {
        expr v = pp.load[];
        if[v == 0] {
            return false;
        };
        if[pp.cas[v, v - 1] == v] {
            return true;
        };
    };
    return false;
}

isolated func release_word[s: noescape ptr[semaphore], n: i64] {
    expr pp = addr[s.permits];
    pp.fetch_add[n];
    pp.wake_n[n];
}

// ---- address forms: a semaphore shared across threads as an integer address ---------------------------------

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func acquire_at[a: i64] { acquire_word[bitcast[a, ptr[semaphore]]]; }
// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func release_at[a: i64, n: i64] { release_word[bitcast[a, ptr[semaphore]], n]; }
