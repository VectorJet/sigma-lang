/*
 * std/sync/mutex — a mutex and a condition variable (libsig sync), on
 * futexes. The mutex is the classic three-state futex lock (Drepper,
 * "Futexes Are Tricky", mutex2): 0 unlocked, 1 locked, 2 locked with
 * possible waiters, so an uncontended lock/unlock never enters the kernel.
 * Not recursive; not fair.
 *
 * Both are plain 32-bit words that live wherever the store does. To use one
 * from several threads, share its address (a captured i64) and cast it back:
 *
 *   mut mu = mutex::mutex_new[];
 *   expr ma = bitcast[addr[mu], i64];
 *   spawn closure[value[ma]][] { mutex::lock_at[ma]; ...; mutex::unlock_at[ma]; }
 *
 * The *_at functions take the address, the ops take the store; they are the
 * same code. Everything is `isolated`, so spawned closures may call it.
 */

mode[functional];

use[std::sync::atomic];

// ---- mutex -------------------------------------------------------------------------------------

store mutex {
    mut state: atomic::atomic_u32;

    isolated op lock[self: noescape ptr[mutex]] {
        lock_word[addr[self.state]];
    }

    isolated op unlock[self: noescape ptr[mutex]] {
        unlock_word[addr[self.state]];
    }

    isolated op try_lock[self: noescape ptr[mutex]] return[bool] {
        return try_lock_word[addr[self.state]];
    }
}

isolated func mutex_new[] return[mutex] {
    return mutex[state = atomic::atomic_u32_new[0]];
}

// The lock word: 0 free, 1 locked, 2 locked with waiters (Drepper's mutex).
isolated func lock_word[w: noescape ptr[atomic::atomic_u32]] {
    mut c = w.cas[0, 1];
    if[c != 0] {
        if[c != 2] {
            set c = w.exchange[2];
        };
        limit[c != 0] {
            w.wait[2];
            set c = w.exchange[2];
        };
    };
}

isolated func unlock_word[w: noescape ptr[atomic::atomic_u32]] {
    if[w.fetch_sub[1] != 1] {
        w.store_to[0];
        w.wake_n[1];
    };
}

isolated func try_lock_word[w: noescape ptr[atomic::atomic_u32]] return[bool] {
    return w.cas[0, 1] == 0;
}

// ---- condition variable ------------------------------------------------------------------------------

// A sequence word: signal bumps it and wakes sleepers; wait sleeps until it
// changes. Wakeups can be spurious, so always wait in a loop on a condition
// guarded by the mutex.
store condvar {
    mut seq: atomic::atomic_u32;

    // release the mutex, sleep, take it again
    isolated op wait[self: noescape ptr[condvar], m: noescape ptr[mutex]] {
        cond_wait[addr[self.seq], addr[m.state]];
    }

    isolated op signal[self: noescape ptr[condvar]] {
        signal_word[addr[self.seq]];
    }

    isolated op broadcast[self: noescape ptr[condvar]] {
        broadcast_word[addr[self.seq]];
    }
}

isolated func condvar_new[] return[condvar] {
    return condvar[seq = atomic::atomic_u32_new[0]];
}

isolated func cond_wait[c: noescape ptr[atomic::atomic_u32], m: noescape ptr[atomic::atomic_u32]] {
    expr s = c.load[];
    unlock_word[m];
    c.wait[s];
    lock_word[m];
}

isolated func signal_word[c: noescape ptr[atomic::atomic_u32]] {
    c.fetch_add[1];
    c.wake_n[1];
}

isolated func broadcast_word[c: noescape ptr[atomic::atomic_u32]] {
    c.fetch_add[1];
    c.wake_every[];
}

/*
 * ---- address forms ---------------------------------------------------------------------------------------
 *
 * For locks shared across threads as a captured integer address (the typed
 * handles in std/sync/shared do this): the same operations on a word at an
 * address.
 */

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func lock_at[a: i64] {
    lock_word[bitcast[a, ptr[atomic::atomic_u32]]];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func unlock_at[a: i64] {
    unlock_word[bitcast[a, ptr[atomic::atomic_u32]]];
}

// unsafe: shared-memory primitive: lifetime and data-race freedom are the caller's
internal isolated @unsafe func signal_at[c: i64] {
    signal_word[bitcast[c, ptr[atomic::atomic_u32]]];
}
