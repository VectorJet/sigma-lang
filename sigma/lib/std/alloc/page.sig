/*
 * std/alloc/page — the page allocator (libsig, after Zig's
 * std.heap.page_allocator): every allocation is its own anonymous mapping,
 * rounded up to whole pages. Stateless (context unused), so one value serves
 * the whole program. Alignment past a page maps that much more and trims
 * the ends. Built on
 * std/platform/virtual_memory/mapping.
 */

mode[functional];

use[std::platform::virtual_memory::mapping];
use[std::platform::syscall::errno];
use[std::alloc::allocator];

isolated private @unsafe func pages_of[n: i64] return[i64] {
    return mapping::round_up_to[n, mapping::page_size_uncached[]];
}

private isolated @unsafe func page_alloc[impl: i64, len: i64, align: i64] return[i64] {
    expr n = pages_of[len];
    if[align <= mapping::page_size_uncached[]] {
        expr r = mapping::map_anon[n, mapping::RW];
        if[errno::is_error[r]] {
            return 0;
        };
        return r;
    };
    // past a page: map align more, keep the aligned n bytes, unmap the rest
    expr r = mapping::map_anon[n + align, mapping::RW];
    if[errno::is_error[r]] {
        return 0;
    };
    expr at = (r + align - 1) & (0 - align);
    if[at > r] {
        mapping::unmap[r, at - r];
    };
    expr tail = r + n + align - (at + n);
    if[tail > 0] {
        mapping::unmap[at + n, tail];
    };
    return at;
}

// same page count: in place; fewer: the tail pages are unmapped; more: no
private isolated @unsafe func page_resize[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[bool] {
    expr old_pg = pages_of[old_len];
    expr new_pg = pages_of[new_len];
    if[new_pg > old_pg] {
        return false;
    };
    if[new_pg < old_pg] {
        mapping::unmap[blk + new_pg, old_pg - new_pg];
    };
    return true;
}

// mremap can move the mapping, so a page block grows without a copy when the
// kernel says yes (Zig's PageAllocator remap does the same with MAYMOVE)
private isolated @unsafe func page_remap[impl: i64, blk: i64, old_len: i64, align: i64, new_len: i64] return[i64] {
    if[align > mapping::page_size_uncached[]] {
        return 0;
    };
    expr old_pg = pages_of[old_len];
    expr new_pg = pages_of[new_len];
    if[new_pg == old_pg] {
        return blk;
    };
    expr r = mapping::resize[blk, old_pg, new_pg]; // mremap, MREMAP_MAYMOVE
    if[errno::is_error[r]] {
        return 0;
    };
    return r;
}

private isolated @unsafe func page_free[impl: i64, blk: i64, len: i64, align: i64] {
    mapping::unmap[blk, pages_of[len]];
}

// the process-wide page allocator
isolated func page_allocator[] return[allocator::allocator] {
    return allocator::allocator_new[0, page_alloc, page_resize, page_remap, page_free];
}
