// The process heap is shared by threads: once a second thread exists every
// malloc / free / default_allocator call takes the heap's futex lock (before
// that none is taken). Four threads and main each keep 64 live blocks of
// mixed sizes (classes and a few large mappings), stamp both ends of every
// block with their own tag and check the stamps before freeing it; a block
// handed to two threads at once breaks a stamp. Thread stacks and the
// spawned closures come from the runtime heap (__sigma_alloc), locked too.
// flags: -C internals
// expect-out: rounds 5 bad 0
use[std::io];
use[std::thread];
use[std::alloc::heap];
use[std::sync::atomic];

const ROUNDS: i64 = 6000;

// the size of a thread's i-th block: mostly small, every 97th large
isolated func size_of[i: i64] return[i64] {
    if[i % 97 == 0] {
        return 20000 + (i % 5) * 8;
    };
    return 16 + (i * 37) % 1500;
}

isolated @unsafe func stamp[a: i64, n: i64, tag: i64] {
    set deref[bitcast[a, ptr[i64]]]             = tag;
    set deref[bitcast[a + n - 8 - (n % 8), ptr[i64]]] = tag;
}

isolated @unsafe func stamped[a: i64, n: i64, tag: i64] return[bool] {
    return deref[bitcast[a, ptr[i64]]] == tag && deref[bitcast[a + n - 8 - (n % 8), ptr[i64]]] == tag;
}

// ROUNDS allocations through a ring of 64 live blocks; bumps bad on a broken stamp
isolated @unsafe func churn[tag: i64, bad: i64] {
    mut ring: array[i64, 64];
    mut lens: array[i64, 64];
    over[i = 0 until 64] {
        set ring[i] = 0;
    };
    over[i = 0 until ROUNDS] {
        expr s = i % 64;
        if[ring[s] != 0] {
            if[!stamped[ring[s], lens[s], tag * 1000003 + s]] {
                atomic::fetch_add64[bad, 1];
            };
            heap::free[bitcast[ring[s], own voidptr]];
        };
        expr n = size_of[i + tag];
        match heap::malloc[n] {
            Ok[p] => {
                expr a = bitcast[p, i64];
                stamp[a, n, tag * 1000003 + s];
                set ring[s] = a;
                set lens[s] = n;
            },
            Err[e] => {
                atomic::fetch_add64[bad, 1];
                set ring[s] = 0;
            },
        };
    };
    over[s = 0 until 64] {
        if[ring[s] != 0] {
            heap::free[bitcast[ring[s], own voidptr]];
        };
    };
}

func main[] {
    mut bad: i64 = 0;
    mut done: i64 = 0;
    @unsafe {
        expr ba = bitcast[addr[bad], i64];
        expr da = bitcast[addr[done], i64];
        churn[9, ba]; // single-threaded first: no lock yet
        atomic::fetch_add64[da, 1];
        expr t1 = thread::spawn[closure[value[ba], value[da]][] { @unsafe { churn[1, ba]; atomic::fetch_add64[da, 1]; }; }];
        expr t2 = thread::spawn[closure[value[ba], value[da]][] { @unsafe { churn[2, ba]; atomic::fetch_add64[da, 1]; }; }];
        expr t3 = thread::spawn[closure[value[ba], value[da]][] { @unsafe { churn[3, ba]; atomic::fetch_add64[da, 1]; }; }];
        expr t4 = thread::spawn[closure[value[ba], value[da]][] { @unsafe { churn[4, ba]; atomic::fetch_add64[da, 1]; }; }];
        thread::join[t1];
        thread::join[t2];
        thread::join[t3];
        thread::join[t4];
        io::print["rounds ", atomic::load64[da], " bad ", atomic::load64[ba], "\n"];
    };
}
