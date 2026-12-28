/*
 * std/alloc/heap — the process heap and regions, with the book's ownership
 * types (book 5.10-5.12, 25.5.3): malloc returns `own voidptr!AllocError`,
 * free consumes it, and an arena is a region released as a whole.
 *
 * This is the safe-language face of libsig's allocators, not a second
 * allocator: the heap is one libsig general-purpose allocator over the page
 * allocator (allocator / general / page), shared by the whole program;
 * `default_allocator[]` hands it to collections that want an explicit allocator
 * value. `free[p]` has only the pointer, so the heap's chunks are 64 KiB
 * aligned and record their size class (general_new_chunked): a block up to
 * 16 KiB carries no header. A larger one is a mapping of its own, aligned to
 * 64 KiB, with its length in a 16-byte header: its address is 16 past a
 * 64 KiB boundary, where no class block starts (they start 32 or more in).
 *
 * Thread-safe: once a second thread exists (runtime __sigma_mt, set by
 * platform::linux::thread::start before its first clone) every heap call
 * takes a futex mutex (sync::mutex lock_word) in the heap's context page;
 * a single-threaded program never touches it.
 */

mode[functional];

export use[AllocError from std::alloc::allocator];
use[std::alloc::allocator];
use[std::alloc::page];
use[std::alloc::general];
use[std::platform::virtual_memory::mapping];
use[std::platform::syscall::errno];
use[std::platform::atomic::ops];
use[std::sync::atomic];
use[std::sync::mutex];

// the runtime word holding the shared general allocator's address, or 0
isolated effect[none] func heap_cell[] return[i64] = @sigil {
    %p = call ptr(i64) @__sigma_heap_cell()
    %a = bitcast ptr(i64) %p to i64
    ret i64 %a
};

// the chunk size of a chunked general allocator: blocks past the classes
// are mappings aligned to it, their header 16 bytes in
const LARGE_ALIGN: i64 = 65536;

// the heap's lock: a futex word in its context page, past the general allocator
const LOCK_OFF: i64 = 4032;

// 1 once the program has started a second thread (the runtime's flag)
isolated effect[none] func multithreaded[] return[i64] = @sigil {
    %n = call i64 @__sigma_mt()
    ret i64 %n
};

// the shared heap's state, created on first use. Every malloc and free comes
// through here, so creating it is a function of its own: inlined, its general
// allocator value would give each call a frame of several KiB.
private isolated @unsafe func heap_ctx[] return[i64] {
    expr h = ops::load64_acquire[heap_cell[]];
    if[h != 0] {
        return h;
    };
    return heap_create[];
}

// a page of its own for the heap's state, or 0. Two threads may race to
// create it: one page wins the swap, the other is freed.
private isolated @unsafe func heap_create[] return[i64] {
    expr pg = page::page_allocator[];
    match pg.alloc_addr[4096, 16] {
        Ok[p] => {
            set deref[bitcast[p, ptr[general::general]]]              = general::general_new_chunked[pg];
            set deref[bitcast[p + LOCK_OFF, ptr[atomic::atomic_u32]]] = atomic::atomic_u32_new[0];
            expr won                                                  = ops::cas64_seqcst[heap_cell[], 0, p];
            if[won != 0] {
                pg.free_addr[p, 4096, 16];
                return won;
            };
            return p;
        },
        Err[e] => {},
    };
    return 0;
}

private isolated @unsafe func lock[h: i64] {
    if[multithreaded[] != 0] {
        mutex::lock_word[bitcast[h + LOCK_OFF, ptr[atomic::atomic_u32]]];
    };
}

private isolated @unsafe func unlock[h: i64] {
    if[multithreaded[] != 0] {
        mutex::unlock_word[bitcast[h + LOCK_OFF, ptr[atomic::atomic_u32]]];
    };
}

// nothing to set up: the first allocation creates the heap
func heap_init[] {
}

/*
 * the general allocator's entry points, under the heap's lock. The
 * allocator value carries no context (default_allocator): each entry finds
 * the shared heap, so a program whose globals hold empty vectors creates no
 * heap until something allocates. A nonzero impl is the heap itself.
 */
private isolated @unsafe func heap_of[impl: i64] return[i64] {
    if[impl != 0] {
        return impl;
    };
    return heap_ctx[];
}

private isolated @unsafe func locked_alloc[ctx: i64, len: i64, align: i64] return[i64] {
    expr impl = heap_of[ctx];
    if[impl == 0] {
        return 0;
    };
    lock[impl];
    expr r = general::general_alloc[impl, len, align];
    unlock[impl];
    return r;
}

private isolated @unsafe func locked_resize[ctx: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[bool] {
    expr impl = heap_of[ctx];
    if[impl == 0] {
        return false;
    };
    lock[impl];
    expr r = general::general_resize[impl, blk, old_len, align, new_len];
    unlock[impl];
    return r;
}

private isolated @unsafe func locked_remap[ctx: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[i64] {
    expr impl = heap_of[ctx];
    if[impl == 0] {
        return 0;
    };
    lock[impl];
    expr r = general::general_remap[impl, blk, old_len, align, new_len];
    unlock[impl];
    return r;
}

private isolated @unsafe func locked_free[ctx: i64, blk: i64, len: i64, align: i64] {
    expr impl = heap_of[ctx];
    if[impl == 0] {
        return;
    };
    lock[impl];
    general::general_free[impl, blk, len, align];
    unlock[impl];
}

// the process heap as an allocator value, for vector_new[T][heap::default_allocator[]] and friends
isolated func default_allocator[] return[allocator::allocator] {
    return allocator::allocator_new[0, locked_alloc, locked_resize, locked_remap, locked_free];
}

// noalias: every block is a fresh object (book 29.4.5)
noalias isolated func malloc[nbytes: i64] return[own voidptr!AllocError] {
    @unsafe {
        expr impl = heap_ctx[];
        if[impl == 0 || nbytes < 0] {
            return Err[AllocError.OutOfMemory];
        };
        lock[impl];
        expr blk = general::block_alloc[bitcast[impl, ptr[general::general]], nbytes];
        unlock[impl];
        if[blk != 0] {
            return Ok[bitcast[blk, voidptr]];
        };
        if[general::class_size[nbytes, 16] != 0] {
            return Err[AllocError.OutOfMemory]; // a class, but no memory
        };
        expr total = nbytes + 16;
        match page::page_allocator[].alloc_addr[total, LARGE_ALIGN] {
            Ok[m] => {
                set deref[bitcast[m, rawptr], i64] = total;
                return Ok[bitcast[m + 16, voidptr]];
            },
            Err[e] => {
                return Err[AllocError.OutOfMemory];
            },
        };
    };
}

isolated func free[p: own voidptr] {
    @unsafe {
        expr a = bitcast[p, i64];
        if[(a & (LARGE_ALIGN - 1)) == 16] {
            expr m = a - 16;
            page::page_allocator[].free_addr[m, deref[bitcast[m, rawptr], i64], LARGE_ALIGN];
            return;
        };
        expr h = heap_ctx[];
        lock[h];
        general::block_free[bitcast[h, ptr[general::general]], a];
        unlock[h];
    };
}

// ---- regions ---------------------------------------------------------------------------------------

// a fresh mapping of n bytes, or 0
private @unsafe func map_bytes[n: i64] return[i64] {
    expr r = mapping::map_anon[n, mapping::RW];
    if[errno::is_error[r]] {
        return 0;
    };
    return r;
}

// a region of nbytes (book 5.12): released only as a whole
noalias func arena_new[nbytes: i64] return[own ptr[arena]!AllocError] {
    @unsafe {
        expr cap = (nbytes + 15) & (0 - 16);
        expr m   = map_bytes[cap + 32];
        if[m == 0] {
            return Err[AllocError.OutOfMemory];
        };
        expr a      = bitcast[m, ptr[arena]];
        set a.start = m + 32;
        set a.used  = 0;
        set a.cap   = cap;
        return Ok[a];
    };
}

store[region] arena {
    mut start: i64;
    mut used:  i64;
    mut cap:   i64;

    // memory rooted at the caller's arena binding; each block is fresh (book 29.4.5)
    noalias op alloc[self: noescape ptr[arena], nbytes: i64] return[voidptr!AllocError] {
        @unsafe {
            expr need = (nbytes + 15) & (0 - 16);
            if[self.used + need > self.cap] {
                return Err[AllocError.OutOfMemory];
            };
            expr p = self.start + self.used;
            set self.used += need;
            return Ok[bitcast[p, voidptr]];
        };
    }

    // every allocation is dead afterwards (inout invalidates them)
    op reset[self: inout ptr[arena]] {
        set self.used = 0;
    }

    // the arena is consumed: its mapping goes back to the system
    op release[self: own ptr[arena]] {
        @unsafe {
            expr total = self.cap + 32;
            mapping::unmap[bitcast[self, i64], total];
        };
    }
}
