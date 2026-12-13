/*
 * std/alloc/arena — an arena allocator over a parent allocator (libsig,
 * after Zig's std.heap.ArenaAllocator).
 *
 * Memory comes from the parent in chunks; allocation bumps a pointer in the
 * current chunk. Individual frees are no-ops, except for the most recent
 * allocation, which is taken back (and can be resized in place). reset
 * releases every chunk but, optionally, keeps one for reuse; deinit returns
 * everything to the parent.
 *
 * Chunk layout: [next chunk: i64][chunk size: i64][ ... bytes ... ]
 * The arena value must not move while allocators made from it are in use
 * (the allocator's context is its address).
 */

mode[functional];

use[std::alloc::allocator];
use[ptr_at from std::core::memory];
use[raw_at from std::core::memory];

const CHUNK_HDR: i64 = 16;
const MIN_CHUNK: i64 = 4096;

store arena {
    mut parent:   allocator::allocator;
    mut head:     i64; // newest chunk, or 0
    mut pos:      i64; // next free byte in head
    mut end:      i64; // one past head's last byte
    mut last:     i64; // start of the most recent allocation, or 0
    mut last_len: i64;
    mut live:     i64; // blocks handed out whose free has not been called

    // everything goes back to the parent when no block is outstanding (every
    // allocation was given back with free); otherwise nothing is released and
    // the count of outstanding blocks is returned. The arena is reusable.
    op deinit[self: noescape ptr[arena]] return[i64] {
        if[self.live != 0] {
            return self.live;
        };
        @unsafe {
            self.deinit_force[];
        };
        return 0;
    }

    // the same, keeping the newest chunk for reuse
    op reset[self: noescape ptr[arena]] return[i64] {
        if[self.live != 0] {
            return self.live;
        };
        @unsafe {
            self.reset_force[];
        };
        return 0;
    }

    // everything goes back to the parent, outstanding blocks or not
    // unsafe: releases or invalidates memory handed out earlier: every outstanding block dangles afterwards
    internal @unsafe op deinit_force[self: noescape ptr[arena]] {
        mut c = self.head;
        limit[c != 0] {
            expr next = deref[raw_at[c], i64];
            expr csz  = deref[raw_at[c + 8], i64];
            self.parent.free_addr[c, csz, 16];
            set c = next;
        };
        set self.head     = 0;
        set self.pos      = 0;
        set self.end      = 0;
        set self.last     = 0;
        set self.last_len = 0;
        set self.live     = 0;
    }

    // invalidate every allocation; keep the newest chunk for reuse
    // unsafe: releases or invalidates memory handed out earlier: every outstanding block dangles afterwards
    internal @unsafe op reset_force[self: noescape ptr[arena]] {
        if[self.head == 0] {
            return;
        };
        expr keep      = self.head;
        expr keep_size = deref[raw_at[keep + 8], i64];
        mut c          = deref[raw_at[keep], i64];
        limit[c != 0] {
            expr next = deref[raw_at[c], i64];
            expr csz  = deref[raw_at[c + 8], i64];
            self.parent.free_addr[c, csz, 16];
            set c = next;
        };
        set deref[raw_at[keep], i64] = 0;
        set self.pos                 = keep + CHUNK_HDR;
        set self.end                 = keep + keep_size;
        set self.last                = 0;
        set self.last_len            = 0;
    }
}

// The allocator interface of the arena at address a (bitcast[ptr, i64]).
// The address, not a pointer, is the context: the allocator deliberately
// outlives any scoped borrow of the arena.
isolated func arena_allocator[a: i64] return[allocator::allocator] {
    return allocator::allocator_new[a, arena_alloc, arena_resize, arena_remap, arena_free];
}

// an empty arena drawing chunks from parent
func arena_new[parent: allocator::allocator] return[arena] {
    return arena[parent = parent, head = 0, pos = 0, end = 0, last = 0, last_len = 0, live = 0];
}

// a new chunk able to hold need bytes at alignment align; false when the
// parent is exhausted
// unsafe: releases or invalidates memory handed out earlier: every outstanding block dangles afterwards
internal isolated @unsafe func grow[a: ptr[arena], need: i64, align: i64] return[bool] {
    mut csz = need + align + CHUNK_HDR;
    if[csz < MIN_CHUNK] {
        set csz = MIN_CHUNK;
    };
    match a.parent.alloc_addr[csz, 16] {
        Ok[c] => {
            set deref[raw_at[c], i64]     = a.head;
            set deref[raw_at[c + 8], i64] = csz;
            set a.head                    = c;
            set a.pos                     = c + CHUNK_HDR;
            set a.end                     = c + csz;
            return true;
        },
        Err[e] => {
            return false;
        },
    };
}

private isolated @unsafe func arena_alloc[impl: i64, len: i64, align: i64] return[i64] {
    expr a = ptr_at[arena][impl];
    mut at = allocator::align_up[a.pos, align];
    if[a.head == 0 || at + len > a.end] {
        if[!grow[a, len, align]] {
            return 0;
        };
        set at = allocator::align_up[a.pos, align];
    };
    set a.pos      = at + len;
    set a.last     = at;
    set a.last_len = len;
    set a.live += 1;
    return at;
}

// only the most recent allocation can change csz, and only within the chunk
private isolated @unsafe func arena_resize[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[bool] {
    expr a = ptr_at[arena][impl];
    if[blk != a.last || old_len != a.last_len] {
        return new_len <= old_len; // shrinking in place is always fine
    };
    if[blk + new_len > a.end] {
        return false;
    };
    set a.pos      = blk + new_len;
    set a.last_len = new_len;
    return true;
}

// chunks only grow forward, so a block never moves: a successful resize is
// the remap (Zig's ArenaAllocator.remap is the same)
private isolated @unsafe func arena_remap[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[i64] {
    if[arena_resize[impl, blk, old_len, align, new_len]] {
        return blk;
    };
    return 0;
}

// only the most recent allocation is taken back
private isolated @unsafe func arena_free[impl: i64, blk: i64, len: i64, align: i64] {
    expr a = ptr_at[arena][impl];
    if[a.live > 0] {
        set a.live -= 1;
    };
    if[blk == a.last && len == a.last_len] {
        set a.pos      = blk;
        set a.last     = 0;
        set a.last_len = 0;
    };
}
