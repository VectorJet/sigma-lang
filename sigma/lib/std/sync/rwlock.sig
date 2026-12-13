/*
 * std/sync/rwlock — a reader-writer lock (libsig sync), on futexes. Any
 * number of readers or one writer. Writers are preferred: once a writer is
 * waiting, new readers queue behind it, so a steady stream of readers cannot
 * starve writers. Not recursive.
 *
 *   state    0 free, n > 0 readers, WRITER (all ones) a writer inside
 *   waiting  writers blocked in write_lock
 *   seq      bumped on every release that could let someone in; waiters
 *            sleep on it, so a release between "check" and "sleep" is seen
 *
 * Share by address, as with mutex (see its header).
 */

mode[functional];

use[std::sync::atomic];

const WRITER: i64 = 4294967295;

store rwlock {
    mut state:   atomic::atomic_u32; // reader count, or WRITER
    mut waiting: atomic::atomic_u32; // writers waiting (readers yield to them)
    mut seq:     atomic::atomic_u32; // bumped on release; sleepers wait on it

    isolated op read_lock[self: noescape ptr[rwlock]] {
        read_lock_word[self];
    }

    isolated op read_unlock[self: noescape ptr[rwlock]] {
        read_unlock_word[self];
    }

    isolated op try_read_lock[self: noescape ptr[rwlock]] return[bool] {
        return try_read_lock_word[self];
    }

    isolated op write_lock[self: noescape ptr[rwlock]] {
        write_lock_word[self];
    }

    isolated op write_unlock[self: noescape ptr[rwlock]] {
        write_unlock_word[self];
    }

    isolated op try_write_lock[self: noescape ptr[rwlock]] return[bool] {
        return try_write_lock_word[self];
    }
}

isolated func rwlock_new[] return[rwlock] {
    return rwlock[
        state = atomic::atomic_u32_new[0],
        waiting = atomic::atomic_u32_new[0],
        seq = atomic::atomic_u32_new[0],
    ];
}

isolated func release_signal[l: noescape ptr[rwlock]] {
    expr sq = addr[l.seq];
    sq.fetch_add[1];
    sq.wake_every[];
}

isolated func read_lock_word[l: noescape ptr[rwlock]] {
    expr st  = addr[l.state];
    expr wt  = addr[l.waiting];
    expr sqp = addr[l.seq];
    limit {
        expr sq = sqp.load[];
        expr s  = st.load[];
        if[s != WRITER && wt.load[] == 0] {
            if[st.cas[s, s + 1] == s] {
                return;
            };
        } else {
            sqp.wait[sq];
        };
    };
}

isolated func try_read_lock_word[l: noescape ptr[rwlock]] return[bool] {
    expr st = addr[l.state];
    expr wt = addr[l.waiting];
    expr s  = st.load[];
    if[s == WRITER || wt.load[] != 0] {
        return false;
    };
    return st.cas[s, s + 1] == s;
}

isolated func read_unlock_word[l: noescape ptr[rwlock]] {
    expr st = addr[l.state];
    if[st.fetch_sub[1] == 1] {
        release_signal[l];
    };
}

isolated func write_lock_word[l: noescape ptr[rwlock]] {
    expr st  = addr[l.state];
    expr wt  = addr[l.waiting];
    expr sqp = addr[l.seq];
    wt.fetch_add[1];
    limit {
        expr sq = sqp.load[];
        if[st.cas[0, WRITER] == 0] {
            break;
        };
        sqp.wait[sq];
    };
    wt.fetch_sub[1];
}

isolated func try_write_lock_word[l: noescape ptr[rwlock]] return[bool] {
    expr st = addr[l.state];
    return st.cas[0, WRITER] == 0;
}

isolated func write_unlock_word[l: noescape ptr[rwlock]] {
    expr st = addr[l.state];
    st.store_to[0];
    release_signal[l];
}

// ---- address forms: a lock shared across threads as an integer address ------------------------------------

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func read_lock_at[a: i64] { read_lock_word[bitcast[a, ptr[rwlock]]]; }
// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func read_unlock_at[a: i64] { read_unlock_word[bitcast[a, ptr[rwlock]]]; }
// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func write_lock_at[a: i64] { write_lock_word[bitcast[a, ptr[rwlock]]]; }
// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func write_unlock_at[a: i64] { write_unlock_word[bitcast[a, ptr[rwlock]]]; }
