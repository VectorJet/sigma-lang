/*
 * std/alloc/allocator — the allocator interface (libsig, after Zig's
 * std.mem.Allocator).
 *
 * An allocator is a value: an opaque pointer to its implementation (impl)
 * plus four function pointers.
 * Every allocating API in libsig takes one; nothing reaches a global heap.
 * Addresses are i64, like std/mem; 0 is the failure address.
 *
 *   alloc[impl, len, align]                   -> address, or 0 on failure
 *   resize[impl, blk, old_len, align, new]    -> true if the block now spans
 *                                                new bytes in place (blk unchanged)
 *   remap[impl, blk, old_len, align, new]     -> the address the block has now,
 *                                                possibly moved; 0 when changing
 *                                                the size would need a copy
 *   free[impl, blk, len, align]               -> release the block
 *
 * `align` is a power of two. `len` passed to resize/remap/free is the length
 * the block was allocated (or last resized) with, so the allocator can find
 * its size class. resize never moves a block; remap may, and only the
 * allocators that can do it without a copy answer (pages: mremap). realloc
 * below tries remap, then resize, then allocate-copy-free, exactly Zig's
 * order.
 *
 * The typed helpers mirror Zig's Allocator methods: create/destroy for one
 * value, alloc_slice/alloc_slice for arrays, resize_slice (in place only),
 * realloc_slice (may move), dupe (copy), and failing (an allocator that never
 * allocates). Typed blocks are 16-byte aligned: `slice[T]` carries no
 * alignment, so free must be told one, and 16 covers the natural alignment of
 * every scalar and struct the language lays out. A type that needs a stronger
 * alignment allocates through alloc_addr.
 */

mode[functional];

use[std::core::memory];
use[ptr_at from std::core::memory];
use[raw_at from std::core::memory];
use[addr_of from std::core::memory];
use[std::core::bytes];

errset AllocError {
    OutOfMemory;
}

// the defaults for allocators that cannot do an operation (Zig's noAlloc ...)
pure func no_alloc[impl: i64, len: i64, align: i64] return[i64] {
    return 0;
}

pure func no_resize[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[bool] {
    return false;
}

// 0 means "no, do it with a copy"; a block that is already the right size
// still has an address, so an allocator that cannot move returns blk itself
// when the size does not change
pure func no_remap[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[i64] {
    return 0;
}

pure func no_free[impl: i64, blk: i64, len: i64, align: i64] {
}

// round n up to a multiple of align (a power of two)
pure func align_up[n: i64, align: i64] return[i64] {
    return memory::align_up[n, align];
}

pure func is_pow2[n: i64] return[bool] {
    return memory::is_pow2[n];
}

store allocator {
    mut impl:      i64;
    mut alloc_fn:  isolated func[i64, i64, i64] return[i64];
    mut resize_fn: isolated func[i64, i64, i64, i64, i64] return[bool];
    mut remap_fn:  isolated func[i64, i64, i64, i64, i64] return[i64];
    mut free_fn:   isolated func[i64, i64, i64, i64] return[void];

    /*
     * ---- typed interface: provenance and ownership ---------------------------------------------------
     *
     * len bytes aligned to align, as an owned block: free consumes it
     * noalias: an allocator hands out a block no live pointer reaches (book 29.4.5)
     */
    noalias isolated op alloc[self: allocator, len: i64, align: i64] return[own voidptr!AllocError] {
        @unsafe {
            match self.alloc_addr[len, align] {
                Ok[p] => {
                    return Ok[raw_at[p]];
                },
                Err[e] => {
                    return Err[e];
                },
            };
        }
    }

    // release a block from alloc; len and align are the ones it was allocated with
    isolated op free[self: allocator, p: own voidptr, len: i64, align: i64] {
        @unsafe {
            self.free_addr[addr_of[p], len, align];
        }
    }

    // ---- address interface: the building blocks (integer addresses have no provenance) --------------

    // len bytes aligned to align, as an address, or an error
    isolated op alloc_addr[self: allocator, len: i64, align: i64] return[i64!AllocError] {
        if[len <= 0 || !is_pow2[align]] {
            return Err[AllocError.OutOfMemory];
        };
        expr p = self.alloc_fn[self.impl, len, align];
        if[p == 0] {
            return Err[AllocError.OutOfMemory];
        };
        return Ok[p];
    }

    // grow or shrink in place; false leaves the block untouched
    // unsafe: integer address parameter 'blk' has no typed provenance
    internal isolated @unsafe op resize_addr[
        self: allocator,
        blk: i64,
        old_len: i64,
        align: i64,
        new_len: i64,
    ] return[bool] {
        if[new_len <= 0] {
            return false;
        };
        return self.resize_fn[self.impl, blk, old_len, align, new_len];
    }

    // change the size without a copy, at whatever address the block has now;
    // 0 when the allocator would have to copy (or cannot grow)
    // unsafe: integer address parameter 'blk' has no typed provenance
    internal isolated @unsafe op remap_addr[
        self: allocator,
        blk: i64,
        old_len: i64,
        align: i64,
        new_len: i64,
    ] return[i64] {
        if[blk == 0 || new_len <= 0 || !is_pow2[align]] {
            return 0;
        };
        return self.remap_fn[self.impl, blk, old_len, align, new_len];
    }

    // unsafe: integer address parameter 'blk' has no typed provenance
    internal isolated @unsafe op free_addr[self: allocator, blk: i64, len: i64, align: i64] {
        if[blk != 0 && len > 0] {
            self.free_fn[self.impl, blk, len, align];
        };
    }

    // resize in place when possible, else move without a copy, else
    // allocate + copy + free
    // unsafe: integer address parameter 'blk' has no typed provenance
    internal isolated @unsafe op realloc_addr[
        self: allocator,
        blk: i64,
        old_len: i64,
        align: i64,
        new_len: i64,
    ] return[i64!AllocError] {
        if[blk == 0] {
            return self.alloc_addr[new_len, align];
        };
        expr moved = self.remap_addr[blk, old_len, align, new_len];
        if[moved != 0] {
            return Ok[moved];
        };
        if[self.resize_addr[blk, old_len, align, new_len]] {
            return Ok[blk];
        };
        match self.alloc_addr[new_len, align] {
            Ok[np] => {
                mut n = old_len;
                if[new_len < n] {
                    set n = new_len;
                };
                bytes::copy[np, blk, n];
                self.free_addr[blk, old_len, align];
                return Ok[np];
            },
            Err[e] => {
                return Err[e];
            },
        };
    }
}

// build an allocator from its context and operations
isolated func allocator_new[
    impl: i64,
    a: isolated func[i64, i64, i64] return[i64],
    r: isolated func[i64, i64, i64, i64, i64] return[bool],
    m: isolated func[i64, i64, i64, i64, i64] return[i64],
    f: isolated func[i64, i64, i64, i64] return[void],
] return[allocator] {
    return allocator[impl = impl, alloc_fn = a, resize_fn = r, remap_fn = m, free_fn = f];
}

// an allocator that never allocates and has nothing to free (Zig's
// Allocator.failing), for code paths that must be given one but never
// allocate
isolated func failing[] return[allocator] {
    return allocator_new[0, no_alloc, no_resize, no_remap, no_free];
}

/*
 * ---- typed allocation ------------------------------------------------------------------------------
 *
 * A block of n elements of T as a slice, owned by the caller; free_slice
 * consumes it. The element memory is zero-filled only if the allocator
 * zeroes; callers write before they read.
 *
 * n is the element count. A zero-length request allocates nothing and hands
 * back an empty slice, as Zig's alloc does; free_slice of an empty slice is a
 * no-op.
 */

isolated func alloc_slice[T][a: allocator, n: i64] return[own mut slice[T]!AllocError] {
    if[n <= 0] {
        @unsafe {
            return Ok[view[ptr_at[T][0], 0]];
        };
    };
    @unsafe {
        match a.alloc_addr[n * (sizeof(T) as i64), 16] {
            Ok[p] => {
                return Ok[view[ptr_at[T][p], n]];
            },
            Err[e] => {
                return Err[e];
            },
        };
    };
}

isolated func free_slice[T][a: allocator, s: own slice[T]] {
    if[s.len == 0] {
        return;
    };
    @unsafe {
        a.free_addr[addr_of[addr[s[0]]], (s.len as i64) * (sizeof(T) as i64), 16];
    };
}

// one value of T, owned by the caller; destroy consumes it
// noalias: a fresh object (book 29.4.5)
noalias isolated func create[T][a: allocator] return[own ptr[T]!AllocError] {
    @unsafe {
        match a.alloc_addr[sizeof(T) as i64, 16] {
            Ok[p] => {
                return Ok[ptr_at[T][p]];
            },
            Err[e] => {
                return Err[e];
            },
        };
    };
}

isolated func destroy[T][a: allocator, p: own ptr[T]] {
    @unsafe {
        a.free_addr[addr_of[p], sizeof(T) as i64, 16];
    };
}

/*
 * Grow or shrink the block s owns to n elements in place. The block is
 * returned either way: ok tells which length the returned slice has, so the
 * caller never keeps a view of a block the allocator re-sized behind its back
 * (Zig's allocator.resize, which reports the same thing as a bool).
 *
 * n must be greater than zero: dropping a block is free_slice's job, because
 * a borrowed call must not free memory the caller still owns.
 */
isolated func resize_slice[T][
    a: allocator,
    s: own mut slice[T],
    n: i64,
    ok: noescape ptr[bool],
] return[own mut slice[T]] {
    set deref[ok] = false;
    if[s.len == 0 || n <= 0] {
        return s;
    };
    @unsafe {
        set deref[ok] = a.resize_addr[
            addr_of[addr[s[0]]],
            (s.len as i64) * (sizeof(T) as i64),
            16,
            n * (sizeof(T) as i64),
        ];
        if[deref[ok]] {
            return view[addr[s[0]], n];
        };
    };
    return s;
}

/*
 * Request n elements for the block s owns, moving it when the allocator
 * prefers: remap first, then a fresh block with the bytes copied. ok is false
 * when that was impossible, and then s is returned untouched, data intact (as
 * Zig's realloc leaves the old memory valid on failure). n == 0 releases the
 * block and returns an empty slice, ok true.
 */
isolated func realloc_slice[T][
    a: allocator,
    s: own mut slice[T],
    n: i64,
    ok: noescape ptr[bool],
] return[own mut slice[T]] {
    set deref[ok] = false;
    if[n <= 0] {
        // free_addr, not free_slice: moving the owner here would make every
        // later `return s` in this function a use after the move
        if[s.len > 0] {
            @unsafe {
                a.free_addr[addr_of[addr[s[0]]], (s.len as i64) * (sizeof(T) as i64), 16];
            };
        };
        set deref[ok] = true;
        @unsafe {
            return view[ptr_at[T][0], 0];
        };
    };
    @unsafe {
        expr old    = (s.len as i64) * (sizeof(T) as i64);
        expr wanted = n * (sizeof(T) as i64);
        match a.realloc_addr[addr_of[addr[s[0]]], old, 16, wanted] {
            Ok[p] => {
                set deref[ok] = true;
                return view[ptr_at[T][p], n];
            },
            Err[e] => {},
        };
    };
    return s;
}

// a copy of s, owned by the caller; T must be plain data
isolated func dupe[T][a: allocator, s: slice[T]] return[own mut slice[T]!AllocError] {
    match alloc_slice[T][a, s.len as i64] {
        Ok[d] => {
            if[s.len > 0] {
                @unsafe {
                    bytes::copy[addr_of[addr[d[0]]], addr_of[addr[s[0]]], (s.len as i64) * (sizeof(T) as i64)];
                };
            };
            return Ok[d];
        },
        Err[e] => {
            return Err[e];
        },
    };
}
