// libsig sync: atomic, mutex (+ condvar), rwlock, semaphore, channel, with
// real threads. Shared state crosses threads as captured i64 addresses.
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::thread];
use[std::alloc::page];
use[std::alloc::general];
use[std::sync::atomic];
use[std::sync::mutex];
use[std::sync::rwlock];
use[std::sync::semaphore];
use[channel_new from std::sync::channel];
use[std::sync::channel];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

// ---- workers (isolated: spawned closures may call only these) ----

isolated @unsafe func add_many[ca: i64, n: i64] {
    over[i = 0 until n] { atomic::fetch_add64[ca, 1]; };
}

// a deliberately non-atomic counter, protected only by the mutex
isolated @unsafe func locked_incr[ma: i64, counter: i64, n: i64] {
    over[i = 0 until n] {
        mutex::lock_at[ma];
        set deref[bitcast[counter, rawptr], i64] = deref[bitcast[counter, rawptr], i64] + 1;
        mutex::unlock_at[ma];
    };
}

// words x and x+8 must always be equal outside the write lock
isolated @unsafe func rw_writer[la: i64, data: i64, n: i64] {
    over[i = 0 until n] {
        rwlock::write_lock_at[la];
        set deref[bitcast[data, rawptr], i64] = deref[bitcast[data, rawptr], i64] + 1;
        atomic::yield_now[];
        set deref[bitcast[data + 8, rawptr], i64] = deref[bitcast[data + 8, rawptr], i64] + 1;
        rwlock::write_unlock_at[la];
    };
}

isolated @unsafe func rw_reader[la: i64, data: i64, bad: i64, n: i64] {
    over[i = 0 until n] {
        rwlock::read_lock_at[la];
        if[deref[bitcast[data, rawptr], i64] != deref[bitcast[data + 8, rawptr], i64]] {
            atomic::fetch_add64[bad, 1];
        };
        rwlock::read_unlock_at[la];
    };
}

// holds a permit for a moment, recording how many hold one at once
isolated @unsafe func sem_worker[sa: i64, inside: i64, peak: i64, rounds: i64] {
    over[i = 0 until rounds] {
        semaphore::acquire_at[sa];
        expr now = atomic::fetch_add64[inside, 1] + 1;
        atomic::fetch_max64[peak, now];
        atomic::yield_now[];
        atomic::fetch_sub64[inside, 1];
        semaphore::release_at[sa, 1];
    };
}

isolated @unsafe func produce[ca: i64, first: i64, n: i64] {
    expr c = bitcast[ca, ptr[channel::channel[i64]]];
    over[i = 0 until n] { c.send[first + i]; };
}

isolated @unsafe func consume[ca: i64, sum: i64, got: i64] {
    expr c = bitcast[ca, ptr[channel::channel[i64]]];
    mut v: i64 = 0;
    limit[c.recv_into[bitcast[addr[v], i64]]] {
        atomic::fetch_add64[sum, v];
        atomic::fetch_add64[got, 1];
    };
}

isolated @unsafe func notify_later[ma: i64, ca: i64, flag: i64] {
    atomic::yield_now[];
    mutex::lock_at[ma];
    atomic::store32[flag, 1];
    mutex::signal_at[ca];
    mutex::unlock_at[ma];
}

@unsafe func main[] {
    // ---- atomic: every operation, single-threaded ----
    mut w: array[i64, 4];
    expr a = bitcast[addr[w[0]], i64];
    atomic::store64[a, 5];
    check[atomic::load64[a] == 5, "store/load"];
    check[atomic::fetch_add64[a, 3] == 5 && atomic::load64[a] == 8, "fetch_add"];
    check[atomic::fetch_sub64[a, 1] == 8 && atomic::load64[a] == 7, "fetch_sub"];
    check[atomic::exchange64[a, 100] == 7 && atomic::load64[a] == 100, "exchange"];
    check[atomic::compare_exchange64[a, 100, 1] && !atomic::compare_exchange64[a, 100, 2] && atomic::load64[a] == 1, "compare_exchange"];
    check[atomic::cas64[a, 1, 9] == 1 && atomic::cas64[a, 1, 10] == 9, "cas returns the old value"];
    check[atomic::fetch_or64[a, 6] == 9 && atomic::load64[a] == 15, "fetch_or"];
    check[atomic::fetch_and64[a, 12] == 15 && atomic::load64[a] == 12, "fetch_and"];
    check[atomic::fetch_xor64[a, 5] == 12 && atomic::load64[a] == 9, "fetch_xor"];
    check[atomic::fetch_max64[a, 4] == 9 && atomic::load64[a] == 9 && atomic::fetch_max64[a, 20] == 9 && atomic::load64[a] == 20, "fetch_max"];
    check[atomic::fetch_min64[a, 30] == 20 && atomic::load64[a] == 20 && atomic::fetch_min64[a, 2] == 20 && atomic::load64[a] == 2, "fetch_min"];
    atomic::store64[a, 0 - 1];
    check[atomic::fetch_add64[a, 1] == 0 - 1 && atomic::load64[a] == 0, "wraps"];
    atomic::store32[a + 8, 4294967295];
    check[atomic::load32[a + 8] == 4294967295 && atomic::fetch_add32[a + 8, 2] == 4294967295 && atomic::load32[a + 8] == 1, "32-bit wraps"];
    check[atomic::exchange32[a + 8, 7] == 1 && atomic::cas32[a + 8, 7, 8] == 7 && atomic::load32[a + 8] == 8, "32-bit exchange / cas"];
    mut flag = atomic::atomic_bool_new[false];
    expr fp = addr[flag];
    check[!fp.get[] && !fp.set_and_get[] && fp.set_and_get[] && fp.get[], "atomic_bool test-and-set"];
    mut cell = atomic::atomic_i64_new[10];
    expr cp = addr[cell];
    check[cp.add[5] == 10 && cp.get[] == 15 && cp.sub[3] == 15 && cp.swap_with[1] == 12 && cp.compare_exchange[1, 2] && cp.get[] == 2, "atomic_i64 cell"];

    // ---- atomic: four threads, one counter ----
    mut counter = atomic::atomic_i64_new[0];
    expr ca = bitcast[addr[counter], i64];
    expr t1 = thread::spawn[closure[value[ca]][] { add_many[ca, 5000]; }];
    expr t2 = thread::spawn[closure[value[ca]][] { add_many[ca, 5000]; }];
    expr t3 = thread::spawn[closure[value[ca]][] { add_many[ca, 5000]; }];
    expr t4 = thread::spawn[closure[value[ca]][] { add_many[ca, 5000]; }];
    thread::join[t1]; thread::join[t2]; thread::join[t3]; thread::join[t4];
    check[atomic::load64[ca] == 20000, "atomic counter under contention"];

    // ---- mutex ----
    mut mu = mutex::mutex_new[];
    expr mp = addr[mu];
    expr ma = bitcast[mp, i64];
    check[mp.try_lock[] && !mp.try_lock[], "try_lock"];
    mp.unlock[];
    mp.lock[];
    mp.unlock[];
    mut plain: array[i64, 1];
    expr pa = bitcast[addr[plain[0]], i64];
    atomic::store64[pa, 0];
    expr m1 = thread::spawn[closure[value[ma], value[pa]][] { locked_incr[ma, pa, 3000]; }];
    expr m2 = thread::spawn[closure[value[ma], value[pa]][] { locked_incr[ma, pa, 3000]; }];
    expr m3 = thread::spawn[closure[value[ma], value[pa]][] { locked_incr[ma, pa, 3000]; }];
    thread::join[m1]; thread::join[m2]; thread::join[m3];
    check[atomic::load64[pa] == 9000, "mutex protects a plain counter"];

    // ---- condvar: wait for a flag another thread sets ----
    mut cv = mutex::condvar_new[];
    expr cvp = addr[cv];
    expr cva = bitcast[cvp, i64];
    mut ready: array[i64, 1];
    expr ra = bitcast[addr[ready[0]], i64];
    atomic::store64[ra, 0];
    expr n1 = thread::spawn[closure[value[ma], value[cva], value[ra]][] { notify_later[ma, cva, ra]; }];
    mp.lock[];
    limit[atomic::load32[ra] == 0] { cvp.wait[mp]; };
    mp.unlock[];
    thread::join[n1];
    check[atomic::load32[ra] == 1, "condvar wakes the waiter"];

    // ---- rwlock ----
    mut rw = rwlock::rwlock_new[];
    expr rwp = addr[rw];
    expr la = bitcast[rwp, i64];
    check[rwp.try_read_lock[] && rwp.try_read_lock[] && !rwp.try_write_lock[], "readers exclude writers"];
    rwp.read_unlock[]; rwp.read_unlock[];
    check[rwp.try_write_lock[] && !rwp.try_read_lock[] && !rwp.try_write_lock[], "a writer excludes everyone"];
    rwp.write_unlock[];
    mut pair: array[i64, 2];
    expr da = bitcast[addr[pair[0]], i64];
    atomic::store64[da, 0];
    atomic::store64[da + 8, 0];
    mut bad = atomic::atomic_i64_new[0];
    expr ba = bitcast[addr[bad], i64];
    expr w1 = thread::spawn[closure[value[la], value[da]][] { rw_writer[la, da, 300]; }];
    expr w2 = thread::spawn[closure[value[la], value[da]][] { rw_writer[la, da, 300]; }];
    expr r1 = thread::spawn[closure[value[la], value[da], value[ba]][] { rw_reader[la, da, ba, 600]; }];
    expr r2 = thread::spawn[closure[value[la], value[da], value[ba]][] { rw_reader[la, da, ba, 600]; }];
    expr r3 = thread::spawn[closure[value[la], value[da], value[ba]][] { rw_reader[la, da, ba, 600]; }];
    thread::join[w1]; thread::join[w2]; thread::join[r1]; thread::join[r2]; thread::join[r3];
    check[atomic::load64[ba] == 0, "readers never see a torn write"];
    check[atomic::load64[da] == 600 && atomic::load64[da + 8] == 600, "all writes applied"];

    // ---- semaphore ----
    mut sem = semaphore::semaphore_new[2];
    expr sp = addr[sem];
    expr sa = bitcast[sp, i64];
    check[sp.available[] == 2 && sp.try_acquire[] && sp.try_acquire[] && !sp.try_acquire[], "try_acquire drains the permits"];
    sp.release[2];
    check[sp.available[] == 2, "release"];
    mut inside = atomic::atomic_i64_new[0];
    mut peak = atomic::atomic_i64_new[0];
    expr ia = bitcast[addr[inside], i64];
    expr pk = bitcast[addr[peak], i64];
    expr s1 = thread::spawn[closure[value[sa], value[ia], value[pk]][] { sem_worker[sa, ia, pk, 200]; }];
    expr s2 = thread::spawn[closure[value[sa], value[ia], value[pk]][] { sem_worker[sa, ia, pk, 200]; }];
    expr s3 = thread::spawn[closure[value[sa], value[ia], value[pk]][] { sem_worker[sa, ia, pk, 200]; }];
    expr s4 = thread::spawn[closure[value[sa], value[ia], value[pk]][] { sem_worker[sa, ia, pk, 200]; }];
    thread::join[s1]; thread::join[s2]; thread::join[s3]; thread::join[s4];
    check[atomic::load64[pk] <= 2 && atomic::load64[pk] >= 1, "never more than two holders"];
    check[sp.available[] == 2 && atomic::load64[ia] == 0, "every permit came back"];

    // ---- channel ----
    mut g = general::general_new[page::page_allocator[]];
    expr gp = addr[g];
    expr ga = general::general_allocator[bitcast[gp, i64]];
    match channel_new[i64][ga, 0] { Ok[c] => { check[false, "zero capacity"]; }, Err[e] => {}, };
    match channel_new[i64][ga, 4] {
        Err[e] => { check[false, "channel_new"]; },
        Ok[ch0] => {
            mut ch = ch0;
            expr chp = addr[ch];
            expr cha = bitcast[chp, i64];
            mut got1: i64 = 0;
            expr g1 = bitcast[addr[got1], i64];
            check[!chp.try_recv_into[g1], "empty: try_recv fails"];
            check[chp.try_send[10] && chp.try_send[20] && chp.try_send[30] && chp.try_send[40] && !chp.try_send[50], "try_send until full"];
            check[chp.count[] == 4 && chp.recv_into[g1] && got1 == 10 && chp.try_recv_into[g1] && got1 == 20, "fifo order"];
            check[chp.send[60] && chp.send[70] && chp.count[] == 4, "send with room"];
            chp.close[];
            check[chp.is_closed[] && !chp.send[80] && !chp.try_send[80], "send fails when closed"];
            check[chp.recv_into[g1] && got1 == 30, "closed channels drain"];
            check[chp.recv_into[g1] && got1 == 40 && chp.recv_into[g1] && got1 == 60 && chp.recv_into[g1] && got1 == 70, "drain to the end"];
            check[!chp.recv_into[g1], "then recv fails"];
            chp.deinit[];
        },
    };
    match channel_new[i64][ga, 3] {
        Err[e] => { check[false, "channel_new 2"]; },
        Ok[ch0] => {
            mut ch = ch0;
            expr chp = addr[ch];
            expr cha = bitcast[chp, i64];
            mut total = atomic::atomic_i64_new[0];
            mut count = atomic::atomic_i64_new[0];
            expr sma = bitcast[addr[total], i64];
            expr cna = bitcast[addr[count], i64];
            // a tiny buffer forces senders and receivers to block on each other
            expr c1 = thread::spawn[closure[value[cha], value[sma], value[cna]][] { consume[cha, sma, cna]; }];
            expr c2 = thread::spawn[closure[value[cha], value[sma], value[cna]][] { consume[cha, sma, cna]; }];
            expr p1 = thread::spawn[closure[value[cha]][] { produce[cha, 1, 500]; }];
            expr p2 = thread::spawn[closure[value[cha]][] { produce[cha, 1001, 500]; }];
            thread::join[p1]; thread::join[p2];
            chp.close[];
            thread::join[c1]; thread::join[c2];
            check[atomic::load64[cna] == 1000, "every message received once"];
            check[atomic::load64[sma] == (500 * 501 / 2) + (500 * 1001 + 499 * 500 / 2), "no message lost or duplicated"];
            chp.deinit[];
        },
    };
    check[gp.deinit[] == 0, "no leaks"];
    io::print["ok\n"];
}
