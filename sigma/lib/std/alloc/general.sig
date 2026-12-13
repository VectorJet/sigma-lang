/*
 * std/alloc/general — a general-purpose allocator (libsig, after Zig's
 * GeneralPurposeAllocator / DebugAllocator, with mimalloc's / jemalloc's
 * size classes): requests up to 16 KiB round to one of 36 classes (16, 32,
 * 48, 64, then four per power of two: 80 96 112 128, 160 192 224 256, ...
 * 16384), so a block wastes at most 25% and about 10% on average, served
 * from per-class free lists; anything larger goes straight to the parent.
 * A request aligned past 16 bytes takes a power-of-two class (its blocks
 * are aligned to their size, up to a page). The caller passes the length to free/resize, so
 * blocks carry no header. It keeps a live-byte count, so leaks are
 * detectable at deinit.
 *
 * Small-class memory comes from CHUNK-byte chunks taken from the parent
 * (page-aligned), each dedicated to one class and carved into blocks aligned
 * to their own size. Free blocks are linked through their first word. Chunks
 * are chained through their first word and returned to the parent by deinit.
 *
 *   chunk: [next chunk: i64][pad to class alignment][block][block]...
 *
 * Not thread-safe. The general value must not move while allocators made
 * from it are in use (the allocator's context is its address).
 */

mode[functional];

use[std::alloc::allocator];
use[ptr_at from std::core::memory];
use[raw_at from std::core::memory];
use[std::platform::virtual_memory::mapping];

const CHUNK: i64       = 65536;
const CHUNK_ALIGN: i64 = 4096;
const MIN_CLASS: i64   = 16;
const MAX_CLASS: i64   = 16384;
const NCLASS: i64      = 36;
const SEGMENT: i64     = 4194304; // chunked: chunks are cut from 4 MiB mappings
const KEEP_EMPTY: i64  = 4;       // chunked: empty chunks kept resident before
// the rest go back to the system

// chunked: a chunk's header (blocks start at H_SIZE)
const H_NEXT: i64  = 0;  // every chunk, for deinit
const H_CLASS: i64 = 8;  // its class
const H_LIVE: i64  = 16; // blocks handed out
const H_FREE: i64  = 24; // its freed blocks, linked through their first word
const H_BUMP: i64  = 32; // its next uncut block
const H_ANEXT: i64 = 40; // the class's chunks with room (or the empty pool)
const H_APREV: i64 = 48;
const H_STATE: i64 = 56; // 0 current or full, 1 in its class's list, 2 empty pool
const H_SIZE: i64  = 64;

store general {
    mut parent:      allocator::allocator;
    mut chunks:      i64;            // newest chunk, or 0
    mut live:        i64;            // bytes handed out and not yet freed
    mut free:        array[i64, 36]; // per class free-list head, or 0
    mut chunk_align: i64;            // CHUNK_ALIGN, or CHUNK: chunks carry their class
    mut bump:        array[i64, 36]; // per class: the next uncut block of its newest chunk
    mut bend:        array[i64, 36]; // ... and that chunk's end
    mut seg:         i64;            // chunked: the next uncut chunk of the newest segment
    mut seg_end:     i64;            // ... and that segment's end
    mut cur:         array[i64, 36]; // chunked: per class, the chunk blocks come from
    mut avail:       array[i64, 36]; // chunked: per class, other chunks with room
    mut empty:       i64;            // chunked: chunks with no block out, for any class
    mut nempty:      i64;
    mut nresident:   i64;            // chunked: empty chunks still resident

    // bytes still allocated (what a clean shutdown has at 0)
    op leaked[self: noescape ptr[general]] return[i64] {
        return self.live;
    }

    // release every chunk to the parent when no block is outstanding. With blocks
    // still live nothing is released and their count is returned: a leak, never a
    // dangling block. Use deinit_force (package-internal) to release regardless.
    op deinit[self: noescape ptr[general]] return[i64] {
        if[self.live != 0] {
            return self.live;
        };
        @unsafe {
            return self.deinit_force[];
        };
    }

    // every chunk goes back to the parent; returns the bytes still live
    // (leaked) at this point. The allocator is empty and reusable afterwards.
    // unsafe: releases or invalidates memory handed out earlier: every outstanding block dangles afterwards
    internal @unsafe op deinit_force[self: noescape ptr[general]] return[i64] {
        mut c = self.chunks;
        limit[c != 0] {
            expr next = deref[raw_at[c], i64];
            self.parent.free_addr[c, CHUNK, self.chunk_align];
            set c = next;
        };
        if[self.seg < self.seg_end] {
            self.parent.free_addr[self.seg, self.seg_end - self.seg, CHUNK];
        };
        set self.seg     = 0;
        set self.seg_end = 0;
        expr leaked      = self.live;
        set self.chunks  = 0;
        set self.live    = 0;
        mut i: i64       = 0;
        limit[i < NCLASS][i += 1] {
            set self.free[i]  = 0;
            set self.bump[i]  = 0;
            set self.bend[i]  = 0;
            set self.cur[i]   = 0;
            set self.avail[i] = 0;
        };
        set self.empty     = 0;
        set self.nempty    = 0;
        set self.nresident = 0;
        return leaked;
    }
}

isolated func general_new[parent: allocator::allocator] return[general] {
    mut g = general[
        parent = parent,
        chunks = 0,
        live = 0,
        chunk_align = CHUNK_ALIGN,
        seg = 0,
        seg_end = 0,
        empty = 0,
        nempty = 0,
        nresident = 0,
    ];
    limit[i = 0][i < NCLASS][i += 1] {
        set g.free[i]  = 0;
        set g.bump[i]  = 0;
        set g.bend[i]  = 0;
        set g.cur[i]   = 0;
        set g.avail[i] = 0;
    };
    return g;
}

/*
 * A general allocator whose chunks are CHUNK-aligned and record their class
 * (word 1), so a block's class follows from its address alone
 * (block_free): what lets the process heap's blocks go without a size
 * header. Chunks are cut from SEGMENT-sized blocks of the parent (one
 * mapping per 4 MiB rather than per chunk), which are then freed a chunk
 * at a time: the parent must align to CHUNK and free any page-aligned
 * part of a block it handed out -- the page allocator.
 */
isolated func general_new_chunked[parent: allocator::allocator] return[general] {
    mut g             = general_new[parent];
    set g.chunk_align = CHUNK;
    return g;
}

// The allocator interface of the general allocator at address g (bitcast[ptr, i64]).
isolated func general_allocator[g: i64] return[allocator::allocator] {
    return allocator::allocator_new[g, general_alloc, general_resize, general_remap, general_free];
}

// floor(log2 v) for v > 0: 63 - its leading zero bits (sigIL clz)
isolated func log2_small[v: i64] return[i64] = @sigil {
    %x = arg v
    %z = clz i64 %x
    %r = sub i64 63, %z
    ret i64 %r
};

// the class serving a request (0 .. NCLASS - 1), or -1 when it is too big
// for one: up to 64 bytes in steps of 16, then four classes per power of two
isolated func class_of[len: i64, align: i64] return[i64] {
    mut need = len;
    if[need < MIN_CLASS] {
        set need = MIN_CLASS;
    };
    if[align > MIN_CLASS] {
        // a power-of-two class: blocks aligned to their size
        if[align > CHUNK_ALIGN] {
            return 0 - 1;
        };
        if[align > need] {
            set need = align;
        };
        if[need <= 64] {
            if[need <= 32] {
                return 1;
            };
            return 3;
        };
        expr e = log2_small[need - 1] + 1; // the power of two >= need
        if[e > 14] {
            return 0 - 1;
        };
        return 4 + (e - 7) * 4 + 3;
    };
    if[need <= 64] {
        return (need + 15) / 16 - 1;
    };
    if[need > MAX_CLASS] {
        return 0 - 1;
    };
    expr e = log2_small[need - 1];
    expr q = ((need - 1) - (1 << e)) >> (e - 2);
    return 4 + (e - 6) * 4 + q;
}

// the block size of class i
isolated func size_of_class[i: i64] return[i64] {
    if[i < 4] {
        return (i + 1) * 16;
    };
    expr e = 6 + (i - 4) / 4;
    expr q = (i - 4) % 4;
    return (1 << e) + (q + 1) * (1 << (e - 2));
}

// the block size serving a request, or 0 when it is too big for a class
isolated func class_size[len: i64, align: i64] return[i64] {
    expr i = class_of[len, align];
    if[i < 0] {
        return 0;
    };
    return size_of_class[i];
}

// a fresh chunk for class idx to cut blocks from; false when the parent is
// exhausted
// unsafe: releases or invalidates memory handed out earlier: every outstanding block dangles afterwards
internal isolated @unsafe func refill[g: ptr[general], idx: i64] return[bool] {
    if[g.chunk_align == CHUNK] {
        if[g.seg + CHUNK > g.seg_end] {
            match g.parent.alloc_addr[SEGMENT, CHUNK] {
                Ok[m] => {
                    set g.seg     = m;
                    set g.seg_end = m + SEGMENT;
                },
                Err[e] => {
                    return false;
                },
            };
        };
        expr c = g.seg;
        set g.seg += CHUNK;
        return carve[g, idx, c];
    };
    match g.parent.alloc_addr[CHUNK, g.chunk_align] {
        Ok[c] => {
            return carve[g, idx, c];
        },
        Err[e] => {
            return false;
        },
    };
}

// chunk c becomes class idx's newest: linked for deinit, blocks cut lazily
// unsafe: c must be a fresh CHUNK-byte block this allocator owns
internal isolated @unsafe func carve[g: ptr[general], idx: i64, c: i64] return[bool] {
    set deref[raw_at[c], i64] = g.chunks;
    set g.chunks              = c;
    // chunked: the class in word 1, blocks from offset 32 on
    mut first = c + 8;
    if[g.chunk_align == CHUNK] {
        set deref[raw_at[c + 8], i64] = idx;
        set first                     = c + 32;
    };
    expr s = size_of_class[idx];
    // a power-of-two class is aligned to its size (up to the chunk's page
    // alignment), the others to 16
    mut al: i64 = 16;
    if[(s & (s - 1)) == 0] {
        set al = s;
        if[al > CHUNK_ALIGN] {
            set al = CHUNK_ALIGN;
        };
    };
    // blocks are cut off the chunk as they are asked for: memory nothing
    // used is never touched, so it costs no RSS
    set g.bump[idx] = allocator::align_up[first, al];
    set g.bend[idx] = c + CHUNK;
    return true;
}

// a block of class idx: the free list first, then the newest chunk's uncut
// part, then a new chunk; 0 when the parent is exhausted
private isolated @unsafe func take[g: ptr[general], idx: i64] return[i64] {
    expr blk = g.free[idx];
    if[blk != 0] {
        set g.free[idx] = deref[raw_at[blk], i64];
        return blk;
    };
    expr s = size_of_class[idx];
    if[g.bump[idx] + s > g.bend[idx] && !refill[g, idx]] {
        return 0;
    };
    expr b          = g.bump[idx];
    set g.bump[idx] = b + s;
    return b;
}

// unsafe: impl must be the address of a live general
internal isolated @unsafe func general_alloc[impl: i64, len: i64, align: i64] return[i64] {
    expr g   = ptr_at[general][impl];
    expr idx = class_of[len, align];
    if[idx < 0] {
        match g.parent.alloc_addr[len, align] {
            Ok[p] => {
                set g.live += len;
                return p;
            },
            Err[e] => {
                return 0;
            },
        };
    };
    mut blk: i64 = 0;
    if[g.chunk_align == CHUNK] {
        set blk = ctake[g, idx];
    } else {
        set blk = take[g, idx];
    };
    if[blk != 0] {
        set g.live += len;
    };
    return blk;
}

// in place when the block stays in its class (or stays large and the
// parent agrees)
// unsafe: impl must be a live general and blk a block it handed out with old_len / align
internal isolated @unsafe func general_resize[
    impl: i64,
    blk: i64,
    old_len: i64,
    align: i64,
    new_len: i64,
] return[bool] {
    expr g  = ptr_at[general][impl];
    expr so = class_size[old_len, align];
    expr sn = class_size[new_len, align];
    mut ok  = false;
    if[so != 0 && so == sn] {
        set ok = true;
    };
    if[so == 0 && sn == 0] {
        set ok = g.parent.resize_addr[blk, old_len, align, new_len];
    };
    if[ok] {
        set g.live += new_len - old_len;
    };
    return ok;
}

// a block keeps its address within one size class; a large block asks the
// parent, which may move it (mremap). The live count follows a move.
// unsafe: impl must be a live general and blk a block it handed out with old_len / align
internal isolated @unsafe func general_remap[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[i64] {
    expr g  = ptr_at[general][impl];
    expr so = class_size[old_len, align];
    expr sn = class_size[new_len, align];
    if[so != 0 && so == sn] {
        set g.live += new_len - old_len;
        return blk;
    };
    if[so == 0 && sn == 0] {
        expr moved = g.parent.remap_addr[blk, old_len, align, new_len];
        if[moved != 0] {
            set g.live += new_len - old_len;
        };
        return moved;
    };
    return 0;
}

// unsafe: blk must be a block impl handed out with len / align; it dangles afterwards
internal isolated @unsafe func general_free[impl: i64, blk: i64, len: i64, align: i64] {
    expr g   = ptr_at[general][impl];
    expr idx = class_of[len, align];
    set g.live -= len;
    if[idx < 0] {
        g.parent.free_addr[blk, len, align];
        return;
    };
    if[g.chunk_align == CHUNK] {
        cput[g, blk];
        return;
    };
    set deref[raw_at[blk], i64] = g.free[idx];
    set g.free[idx]             = blk;
}

// ---- the process heap's header-free blocks (chunked allocators only) ------------------------------

// a block of the class serving len bytes (16-aligned), or 0 when len is
// past the classes (the caller maps it) or the parent is exhausted; the live
// count grows by the class size, which block_free takes back
// unsafe: the block is uninitialized memory the caller now owns
internal isolated @unsafe func block_alloc[g: ptr[general], len: i64] return[i64] {
    expr idx = class_of[len, MIN_CLASS];
    if[idx < 0] {
        return 0;
    };
    expr blk = ctake[g, idx];
    if[blk != 0] {
        set g.live += size_of_class[idx];
    };
    return blk;
}

// give back a block_alloc block: its class is in its chunk's header
// unsafe: blk must come from block_alloc on this allocator and not be used again
internal isolated @unsafe func block_free[g: ptr[general], blk: i64] {
    expr idx = deref[raw_at[(blk & (0 - CHUNK)) + H_CLASS], i64];
    set g.live -= size_of_class[idx];
    cput[g, blk];
}

// the block size behind a block_alloc block
// unsafe: blk must come from block_alloc on this allocator
internal isolated @unsafe func block_size[blk: i64] return[i64] {
    return size_of_class[deref[raw_at[(blk & (0 - CHUNK)) + 8], i64]];
}

/*
 * ---- chunked mode: per-chunk free lists, empty chunks back to the system ---------------------------
 *
 * Each chunk keeps its own freed blocks and count (the header above), so a
 * chunk whose last block comes back is known to be empty: it leaves its
 * class and joins a pool any class can take from. The first KEEP_EMPTY stay
 * resident; past that the chunk's pages are discarded (MADV_DONTNEED): the
 * memory goes back to the system and reads as zero when the chunk is used
 * again. A class takes blocks from its current chunk, then from its other
 * chunks with room, then from the pool, then from a fresh chunk.
 */

private isolated @unsafe func hw[c: i64, off: i64] return[i64] {
    return deref[raw_at[c + off], i64];
}

private isolated @unsafe func hset[c: i64, off: i64, v: i64] {
    set deref[raw_at[c + off], i64] = v;
}

// the first block offset of class idx in a chunk
private isolated func first_of[idx: i64] return[i64] {
    expr s = size_of_class[idx];
    if[(s & (s - 1)) == 0 && s > H_SIZE] {
        if[s > CHUNK_ALIGN] {
            return CHUNK_ALIGN;
        };
        return s;
    };
    return H_SIZE;
}

// chunk c (fresh, or from the pool) starts serving class idx
private isolated @unsafe func cinit[c: i64, idx: i64] {
    hset[c, H_CLASS, idx];
    hset[c, H_LIVE, 0];
    hset[c, H_FREE, 0];
    hset[c, H_BUMP, c + first_of[idx]];
    hset[c, H_STATE, 0];
}

private isolated @unsafe func avail_unlink[g: ptr[general], c: i64] {
    expr idx = hw[c, H_CLASS];
    expr n   = hw[c, H_ANEXT];
    expr p   = hw[c, H_APREV];
    if[p != 0] {
        hset[p, H_ANEXT, n];
    } else {
        set g.avail[idx] = n;
    };
    if[n != 0] {
        hset[n, H_APREV, p];
    };
    hset[c, H_STATE, 0];
}

private isolated @unsafe func avail_push[g: ptr[general], c: i64] {
    expr idx = hw[c, H_CLASS];
    expr h   = g.avail[idx];
    hset[c, H_ANEXT, h];
    hset[c, H_APREV, 0];
    if[h != 0] {
        hset[h, H_APREV, c];
    };
    set g.avail[idx] = c;
    hset[c, H_STATE, 1];
}

// a chunk for class idx: from the empty pool, else a fresh one; 0 when the
// parent is exhausted
private isolated @unsafe func cnew[g: ptr[general], idx: i64] return[i64] {
    expr e = g.empty;
    if[e != 0] {
        set g.empty = hw[e, H_ANEXT];
        set g.nempty -= 1;
        if[g.nresident > 0] {
            set g.nresident -= 1;
        };
        cinit[e, idx];
        return e;
    };
    if[g.seg + CHUNK > g.seg_end] {
        match g.parent.alloc_addr[SEGMENT, CHUNK] {
            Ok[m] => {
                set g.seg     = m;
                set g.seg_end = m + SEGMENT;
            },
            Err[e2] => {
                return 0;
            },
        };
    };
    expr c = g.seg;
    set g.seg += CHUNK;
    hset[c, H_NEXT, g.chunks];
    set g.chunks = c;
    cinit[c, idx];
    return c;
}

// a block from chunk c, or 0 when it is full
private isolated @unsafe func cblock[c: i64, idx: i64] return[i64] {
    // the header words directly, address arithmetic wrapping: this is the
    // hot path of every small allocation
    expr hf = bitcast[c +% H_FREE, rawptr];
    expr hl = bitcast[c +% H_LIVE, rawptr];
    expr f  = deref[hf, i64];
    if[f != 0] {
        set deref[hf, i64] = deref[bitcast[f, rawptr], i64];
        set deref[hl, i64] = deref[hl, i64] +% 1;
        return f;
    };
    expr hb = bitcast[c +% H_BUMP, rawptr];
    expr b  = deref[hb, i64];
    expr e  = b +% size_of_class[idx];
    if[e > c +% CHUNK] {
        return 0;
    };
    set deref[hb, i64] = e;
    set deref[hl, i64] = deref[hl, i64] +% 1;
    return b;
}

// a block of class idx, or 0 when the parent is exhausted
// unsafe: g must be a live chunked general
internal isolated @unsafe func ctake[g: ptr[general], idx: i64] return[i64] {
    mut c = g.cur[idx];
    if[c != 0] {
        expr b = cblock[c, idx];
        if[b != 0] {
            return b;
        };
    };
    // the current chunk is full: another with room, else a new one
    set c = g.avail[idx];
    if[c != 0] {
        avail_unlink[g, c];
    } else {
        set c = cnew[g, idx];
        if[c == 0] {
            return 0;
        };
    };
    set g.cur[idx] = c;
    return cblock[c, idx];
}

// give back a chunked block
// unsafe: blk must be a block g handed out; it dangles afterwards
internal isolated @unsafe func cput[g: ptr[general], blk: i64] {
    expr c                               = blk & (0 - CHUNK);
    expr idx                             = deref[bitcast[c +% H_CLASS, rawptr], i64];
    expr hf                              = bitcast[c +% H_FREE, rawptr];
    expr hl                              = bitcast[c +% H_LIVE, rawptr];
    set deref[bitcast[blk, rawptr], i64] = deref[hf, i64];
    set deref[hf, i64]                   = blk;
    expr live                            = deref[hl, i64] -% 1;
    set deref[hl, i64]                   = live;
    if[c == g.cur[idx]] {
        return;
    };
    if[live == 0] {
        chunk_emptied[g, c];
        return;
    };
    if[hw[c, H_STATE] == 0] {
        avail_push[g, c];
    };
}

// chunk c's last block came back: out of its class, into the pool; past
// KEEP_EMPTY resident ones, its pages go back to the system
private isolated @unsafe func chunk_emptied[g: ptr[general], c: i64] {
    if[hw[c, H_STATE] == 1] {
        avail_unlink[g, c];
    };
    hset[c, H_STATE, 2];
    hset[c, H_ANEXT, g.empty];
    set g.empty = c;
    set g.nempty += 1;
    if[g.nresident < KEEP_EMPTY] {
        set g.nresident += 1;
    } else {
        // the header page stays (it is the pool link); the rest goes
        mapping::discard[c + CHUNK_ALIGN, CHUNK - CHUNK_ALIGN];
    };
}

// bytes of chunks resident with no block out (empty and kept, for tests)
func resident_empty[g: noescape ptr[general]] return[i64] {
    return g.nresident * CHUNK;
}

// chunks in the empty pool, resident or not
func empty_chunks[g: noescape ptr[general]] return[i64] {
    return g.nempty;
}
