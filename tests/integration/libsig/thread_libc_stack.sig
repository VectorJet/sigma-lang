// With the C library linked, std's threads are pthreads that run on the
// block std allocated (pthread_attr_setstack): a thread's locals live inside
// [block, block + size). join waits for pthread_join, so freeing the block
// right after is safe: 500 spawn / join rounds reuse blocks without a fault.
// flags: --libc -C internals
// expect-out: on block | rounds 500
use[std::io];
use[std::thread];
use[std::sync::atomic];
use[std::platform::concurrency::interface];

isolated @unsafe func note_sp[cell: i64] {
    mut local: i64 = 7;
    atomic::store64[cell, bitcast[addr[local], i64]];
}

func main[] {
    @unsafe {
        expr size = interface::STACK_SIZE;
        expr low = interface::stack_alloc[size];
        mut cell: i64 = 0;
        expr ca = bitcast[addr[cell], i64];
        expr f = closure[value[ca]][] { @unsafe { note_sp[ca]; }; };
        expr tid = interface::thread_start[low, size, interface::entry_of[f]];
        if[tid > 0] {
            interface::thread_wait_exit[low];
            expr sp = atomic::load64[ca];
            if[sp >= low && sp < low + size] {
                io::print["on block"];
            } else {
                io::print["off block"];
            };
        };
        interface::stack_release[low, size];
    };
    mut n: i64 = 0;
    mut total: i64 = 0;
    @unsafe {
        expr ta = bitcast[addr[total], i64];
        over[i = 0 until 500] {
            expr t = thread::spawn[closure[value[ta]][] { @unsafe { atomic::fetch_add64[ta, 1]; }; }];
            thread::join[t];
        };
        set n = atomic::load64[ta];
    };
    io::print[" | rounds ", n, "\n"];
}
