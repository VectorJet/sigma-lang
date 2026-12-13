/*
 * std/alloc/slab — a slab cache for one object size (libsig; the kernel
 * slab design, after Bonwick). Objects are carved from 4096-byte slabs
 * taken from a parent allocator, each slab aligned to 4096 so an object's
 * slab is found by masking its address, with no per-object header.
 *
 * A slab keeps its own free list and use count. Slabs with free objects sit
 * on a partial list (allocation takes from its head); a slab whose last
 * object is freed is returned to the parent, except that the cache always
 * keeps one slab to avoid thrashing at the boundary. Unlike pool, memory
 * flows back to the parent while the cache is in use.
 *
 *   slab: [all_next][all_prev][par_next][par_prev][free][used][pad][obj]...
 *         (6 words, then objects aligned to the cache's alignment)
 *
 * Objects are at most MAX_OBJ bytes. The slab value must not move while
 * allocators made from it are in use.
 */

mode[functional];

use[std::alloc::allocator];
use[ptr_at from std::core::memory];
use[raw_at from std::core::memory];

const SLAB: i64    = 4096;
const HDR: i64     = 48;
const MAX_OBJ: i64 = 1024;

const O_ALL_NEXT: i64 = 0;
const O_ALL_PREV: i64 = 8;
const O_PAR_NEXT: i64 = 16;
const O_PAR_PREV: i64 = 24;
const O_FREE: i64     = 32;
const O_USED: i64     = 40;

store slab {
    mut parent:  allocator::allocator;
    mut osz:     i64; // object size requested
    mut align:   i64;
    mut stride:  i64;
    mut all:     i64; // every slab (doubly linked), or 0
    mut partial: i64; // slabs with free objects, or 0
    mut nslabs:  i64;
    mut live:    i64; // objects handed out

    op count[self: noescape ptr[slab]] return[i64] {
        return self.live;
    }

    // slabs currently held from the parent
    op slabs[self: noescape ptr[slab]] return[i64] {
        return self.nslabs;
    }

    // release every chunk to the parent when no block is outstanding. With blocks
    // still live nothing is released and their count is returned: a leak, never a
    // dangling block. Use deinit_force (package-internal) to release regardless.
    op deinit[self: noescape ptr[slab]] return[i64] {
        if[self.live != 0] {
            return self.live;
        };
        @unsafe {
            return self.deinit_force[];
        };
    }

    // every slab goes back to the parent; returns objects still live
    // unsafe: releases or invalidates memory handed out earlier: every outstanding block dangles afterwards
    internal @unsafe op deinit_force[self: noescape ptr[slab]] return[i64] {
        mut s = self.all;
        limit[s != 0] {
            expr next = rd[s + O_ALL_NEXT];
            self.parent.free_addr[s, SLAB, SLAB];
            set s = next;
        };
        expr leaked      = self.live;
        set self.all     = 0;
        set self.partial = 0;
        set self.nslabs  = 0;
        set self.live    = 0;
        return leaked;
    }
}

// unsafe: integer address parameter 'at' has no typed provenance
internal isolated @unsafe func rd[at: i64] return[i64] {
    return deref[raw_at[at], i64];
}

// unsafe: integer address parameter 'at' has no typed provenance
internal isolated @unsafe func wr[at: i64, v: i64] {
    set deref[raw_at[at], i64] = v;
}

// a cache of objects of size bytes aligned to align (size <= MAX_OBJ)
func slab_new[parent: allocator::allocator, osz: i64, align: i64] return[slab] {
    mut a = align;
    if[a < 8] {
        set a = 8;
    };
    mut s = osz;
    if[s < 8] {
        set s = 8;
    };
    return slab[
        parent = parent,
        osz = osz,
        align = align,
        stride = allocator::align_up[s, a],
        all = 0,
        partial = 0,
        nslabs = 0,
        live = 0,
    ];
}

// The allocator interface of the cache at address p (bitcast[ptr, i64]).
isolated func slab_allocator[p: i64] return[allocator::allocator] {
    return allocator::allocator_new[p, slab_alloc, slab_resize, slab_remap, slab_free];
}

// unlink s from the partial list
isolated private @unsafe func par_remove[c: noescape ptr[slab], s: i64] {
    expr n = rd[s + O_PAR_NEXT];
    expr p = rd[s + O_PAR_PREV];
    if[p != 0] {
        wr[p + O_PAR_NEXT, n];
    } else {
        set c.partial = n;
    };
    if[n != 0] {
        wr[n + O_PAR_PREV, p];
    };
    wr[s + O_PAR_NEXT, 0];
    wr[s + O_PAR_PREV, 0];
}

// push s on the partial list head
isolated private @unsafe func par_push[c: noescape ptr[slab], s: i64] {
    expr h = c.partial;
    wr[s + O_PAR_NEXT, h];
    wr[s + O_PAR_PREV, 0];
    if[h != 0] {
        wr[h + O_PAR_PREV, s];
    };
    set c.partial = s;
}

// a fresh slab on both lists; false when the parent is exhausted
isolated private @unsafe func slab_grow[c: noescape ptr[slab]] return[bool] {
    match c.parent.alloc_addr[SLAB, SLAB] {
        Ok[s] => {
            expr first = allocator::align_up[s + HDR, c.align];
            // thread every object onto the slab's free list
            mut head: i64 = 0;
            mut at        = first;
            limit[at + c.stride <= s + SLAB] {
                wr[at, head];
                set head = at;
                set at += c.stride;
            };
            wr[s + O_FREE, head];
            wr[s + O_USED, 0];
            wr[s + O_ALL_NEXT, c.all];
            wr[s + O_ALL_PREV, 0];
            if[c.all != 0] {
                wr[c.all + O_ALL_PREV, s];
            };
            set c.all = s;
            par_push[c, s];
            set c.nslabs += 1;
            return true;
        },
        Err[e] => {
            return false;
        },
    };
}

private isolated @unsafe func slab_alloc[impl: i64, len: i64, align: i64] return[i64] {
    expr c = ptr_at[slab][impl];
    if[len > c.osz || align > c.align] {
        return 0;
    };
    if[c.partial == 0 && !slab_grow[c]] {
        return 0;
    };
    expr s = c.partial;
    expr o = rd[s + O_FREE];
    wr[s + O_FREE, rd[o]];
    wr[s + O_USED, rd[s + O_USED] + 1];
    if[rd[s + O_FREE] == 0] {
        par_remove[c, s]; // full: off the partial list
    };
    set c.live += 1;
    return o;
}

private isolated @unsafe func slab_resize[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[bool] {
    return new_len <= ptr_at[slab][impl].osz;
}

// an object stays in its slab: any size it can hold is an in-place remap
private isolated @unsafe func slab_remap[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[i64] {
    if[new_len <= ptr_at[slab][impl].osz] {
        return blk;
    };
    return 0;
}

private isolated @unsafe func slab_free[impl: i64, blk: i64, len: i64, align: i64] {
    expr c        = ptr_at[slab][impl];
    expr s        = blk & (0 - SLAB);
    expr was_full = rd[s + O_FREE] == 0;
    wr[blk, rd[s + O_FREE]];
    wr[s + O_FREE, blk];
    expr used = rd[s + O_USED] - 1;
    wr[s + O_USED, used];
    set c.live -= 1;
    if[was_full] {
        par_push[c, s];
    };
    if[used == 0 && c.nslabs > 1] {
        // empty: unlink everywhere and give it back
        par_remove[c, s];
        expr an = rd[s + O_ALL_NEXT];
        expr ap = rd[s + O_ALL_PREV];
        if[ap != 0] {
            wr[ap + O_ALL_NEXT, an];
        } else {
            set c.all = an;
        };
        if[an != 0] {
            wr[an + O_ALL_PREV, ap];
        };
        set c.nslabs -= 1;
        c.parent.free_addr[s, SLAB, SLAB];
    };
}
