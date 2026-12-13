/*
 * std/alloc/fixed — a fixed-buffer allocator (libsig, after Zig's
 * std.heap.FixedBufferAllocator): bump allocation inside one caller-provided
 * buffer, never touching the OS or a parent. Allocation fails when the
 * buffer is full. The most recent allocation can be resized in place and
 * freed back; reset reclaims the whole buffer.
 *
 * The fixed value must not move while allocators made from it are in use
 * (the allocator's context is its address).
 */

mode[functional];

use[std::alloc::allocator];
use[ptr_at from std::core::memory];

store fixed {
    mut start:    i64; // buffer address
    mut cap:      i64; // buffer length
    mut pos:      i64; // bytes used
    mut last:     i64; // offset of the most recent allocation, or -1
    mut last_len: i64;
    mut live:     i64; // blocks handed out whose free has not been called

    // start over when no block is outstanding (every allocation was given back
    // with free); otherwise nothing changes and the outstanding count is returned
    op reset[self: noescape ptr[fixed]] return[i64] {
        if[self.live != 0] {
            return self.live;
        };
        set self.pos      = 0;
        set self.last     = 0 - 1;
        set self.last_len = 0;
        return 0;
    }

    // start over regardless: every allocation is dead afterwards
    // unsafe: releases or invalidates memory handed out earlier: every outstanding block dangles afterwards
    internal @unsafe op reset_force[self: noescape ptr[fixed]] {
        set self.pos      = 0;
        set self.last     = 0 - 1;
        set self.last_len = 0;
        set self.live     = 0;
    }

    // bytes currently handed out (including alignment padding)
    op used[self: noescape ptr[fixed]] return[i64] {
        return self.pos;
    }
}

// an allocator over the len bytes at buf
func fixed_new[buf: i64, len: i64] return[fixed] {
    return fixed[start = buf, cap = len, pos = 0, last = 0 - 1, last_len = 0, live = 0];
}

// The allocator interface of the fixed buffer at address f (bitcast[ptr, i64]).
isolated func fixed_allocator[f: i64] return[allocator::allocator] {
    return allocator::allocator_new[f, fixed_alloc, fixed_resize, fixed_remap, fixed_free];
}

private isolated @unsafe func fixed_alloc[impl: i64, len: i64, align: i64] return[i64] {
    expr f = ptr_at[fixed][impl];
    // align the absolute address, not the offset
    expr at  = allocator::align_up[f.start + f.pos, align];
    expr off = at - f.start;
    if[off + len > f.cap] {
        return 0;
    };
    set f.pos      = off + len;
    set f.last     = off;
    set f.last_len = len;
    set f.live += 1;
    return at;
}

private isolated @unsafe func fixed_resize[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[bool] {
    expr f   = ptr_at[fixed][impl];
    expr off = blk - f.start;
    if[off != f.last || old_len != f.last_len] {
        return new_len <= old_len;
    };
    if[off + new_len > f.cap] {
        return false;
    };
    set f.pos      = off + new_len;
    set f.last_len = new_len;
    return true;
}

// the buffer never moves a block, so a successful resize is the remap
private isolated @unsafe func fixed_remap[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[i64] {
    if[fixed_resize[impl, blk, old_len, align, new_len]] {
        return blk;
    };
    return 0;
}

private isolated @unsafe func fixed_free[impl: i64, blk: i64, len: i64, align: i64] {
    expr f = ptr_at[fixed][impl];
    if[f.live > 0] {
        set f.live -= 1;
    };
    expr off = blk - f.start;
    if[off == f.last && len == f.last_len] {
        set f.pos      = off;
        set f.last     = 0 - 1;
        set f.last_len = 0;
    };
}
