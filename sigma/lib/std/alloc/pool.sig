/*
 * std/alloc/pool — a pool of equal-sized items (libsig, after Zig's
 * std.heap.MemoryPool). Items come from chunks taken from a parent
 * allocator, are bump-carved lazily, and are recycled through a free list,
 * so create/destroy are O(1) and never fragment. Chunks are returned to the
 * parent only by deinit (use slab when empty memory should be given back).
 *
 * Besides create/destroy the pool is an allocator for requests of at most
 * item size and item alignment; larger requests fail.
 *
 *   chunk: [next chunk: i64][pad][item][item]...
 *
 * The pool value must not move while allocators made from it are in use.
 */

mode[functional];

use[std::alloc::allocator];
use[ptr_at from std::core::memory];
use[raw_at from std::core::memory];
use[addr_of from std::core::memory];

store pool {
    mut parent:    allocator::allocator;
    mut osz:       i64; // requested item size
    mut align:     i64; // item alignment (power of two)
    mut stride:    i64; // size rounded up so every item is aligned (>= 8)
    mut chunk_len: i64;
    mut chunks:    i64; // newest chunk, or 0
    mut pos:       i64; // next never-used item in the newest chunk
    mut end:       i64;
    mut free:      i64; // recycled items, linked through their first word
    mut live:      i64; // items handed out and not destroyed

    // one item, owned by the caller: destroy consumes it
    // noalias: an item no live pointer reaches (book 29.4.5)
    noalias op create[self: noescape ptr[pool]] return[own voidptr!allocator::AllocError] {
        @unsafe {
            match self.create_addr[] {
                Ok[p] => {
                    return Ok[raw_at[p]];
                },
                Err[e] => {
                    return Err[e];
                },
            };
        };
    }

    // return an item from create. A pointer that is not one of this pool's items
    // is ignored (leaked), so a wrong pointer cannot corrupt the free list.
    op destroy[self: noescape ptr[pool], item: own voidptr] {
        @unsafe {
            expr at = addr_of[item];
            if[self.owns[at]] {
                pool_put[self, at];
            };
        };
    }

    // the address of an item lies on an item boundary inside one of the pool's chunks
    // unsafe: integer address parameter 'at' has no typed provenance
    internal @unsafe op owns[self: noescape ptr[pool], at: i64] return[bool] {
        mut c = self.chunks;
        limit[c != 0] {
            expr first = allocator::align_up[c + 8, self.align];
            if[at >= first && at + self.stride <= c + self.chunk_len && (at - first) % self.stride == 0] {
                return true;
            };
            set c = deref[raw_at[c], i64];
        };
        return false;
    }

    // one item as an address, or an error
    // unsafe: integer address parameter 'item' has no typed provenance
    internal @unsafe op create_addr[self: noescape ptr[pool]] return[i64!allocator::AllocError] {
        expr p = pool_take[self];
        if[p == 0] {
            return Err[allocator::AllocError.OutOfMemory];
        };
        return Ok[p];
    }

    // return an item by address
    // unsafe: integer address parameter 'item' has no typed provenance
    internal @unsafe op destroy_addr[self: noescape ptr[pool], item: i64] {
        pool_put[self, item];
    }

    // items handed out and not yet destroyed
    op count[self: noescape ptr[pool]] return[i64] {
        return self.live;
    }

    // release every chunk to the parent when no block is outstanding. With blocks
    // still live nothing is released and their count is returned: a leak, never a
    // dangling block. Use deinit_force (package-internal) to release regardless.
    op deinit[self: noescape ptr[pool]] return[i64] {
        if[self.live != 0] {
            return self.live;
        };
        @unsafe {
            return self.deinit_force[];
        };
    }

    // every chunk goes back to the parent; returns the items still live
    // (leaked). The pool is empty and reusable afterwards.
    // unsafe: releases or invalidates memory handed out earlier: every outstanding block dangles afterwards
    internal @unsafe op deinit_force[self: noescape ptr[pool]] return[i64] {
        mut c = self.chunks;
        limit[c != 0] {
            expr next = deref[raw_at[c], i64];
            self.parent.free_addr[c, self.chunk_len, 16];
            set c = next;
        };
        expr leaked     = self.live;
        set self.chunks = 0;
        set self.pos    = 0;
        set self.end    = 0;
        set self.free   = 0;
        set self.live   = 0;
        return leaked;
    }
}

// a pool of items of size bytes aligned to align
func pool_new[parent: allocator::allocator, osz: i64, align: i64] return[pool] {
    mut a = align;
    if[a < 8] {
        set a = 8;
    };
    mut s = osz;
    if[s < 8] {
        set s = 8;
    };
    expr stride = allocator::align_up[s, a];
    return pool[
        parent = parent,
        osz = osz,
        align = align,
        stride = stride,
        chunk_len = allocator::align_up[16 + a + stride * 32, 4096],
        chunks = 0,
        pos = 0,
        end = 0,
        free = 0,
        live = 0,
    ];
}

// The allocator interface of the pool at address p (bitcast[ptr, i64]).
isolated func pool_allocator[p: i64] return[allocator::allocator] {
    return allocator::allocator_new[p, pool_alloc, pool_resize, pool_remap, pool_free];
}

// an item, or 0 when the parent is exhausted
isolated private @unsafe func pool_take[pl: noescape ptr[pool]] return[i64] {
    if[pl.free != 0] {
        expr it     = pl.free;
        set pl.free = deref[raw_at[it], i64];
        set pl.live += 1;
        return it;
    };
    mut at = allocator::align_up[pl.pos, pl.align];
    if[pl.chunks == 0 || at + pl.stride > pl.end] {
        mut ca = pl.align;
        if[ca < 16] {
            set ca = 16;
        };
        match pl.parent.alloc_addr[pl.chunk_len, ca] {
            Ok[c] => {
                set deref[raw_at[c], i64] = pl.chunks;
                set pl.chunks             = c;
                set pl.end                = c + pl.chunk_len;
                set at                    = allocator::align_up[c + 8, pl.align];
            },
            Err[e] => {
                return 0;
            },
        };
    };
    set pl.pos = at + pl.stride;
    set pl.live += 1;
    return at;
}

isolated private @unsafe func pool_put[pl: noescape ptr[pool], item: i64] {
    set deref[raw_at[item], i64] = pl.free;
    set pl.free                  = item;
    set pl.live -= 1;
}

private isolated @unsafe func pool_alloc[impl: i64, len: i64, align: i64] return[i64] {
    expr pl = ptr_at[pool][impl];
    if[len > pl.osz || align > pl.align] {
        return 0;
    };
    return pool_take[pl];
}

// an item never changes size, but any size up to the item size is "in place"
private isolated @unsafe func pool_resize[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[bool] {
    expr pl = ptr_at[pool][impl];
    return new_len <= pl.osz;
}

// an item stays where it is: any size it can hold is an in-place remap
private isolated @unsafe func pool_remap[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[i64] {
    if[new_len <= ptr_at[pool][impl].osz] {
        return blk;
    };
    return 0;
}

private isolated @unsafe func pool_free[impl: i64, blk: i64, len: i64, align: i64] {
    pool_put[ptr_at[pool][impl], blk];
}
