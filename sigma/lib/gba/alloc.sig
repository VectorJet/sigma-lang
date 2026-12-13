/*
 * gba/alloc — bounded allocation in EWRAM for GBA programs (no OS).
 *
 * This is not a second allocator design: it is the existing libsig `fixed`
 * bump allocator over a window of EWRAM, plus the arena and pool constructors
 * built on it. Collections take an `allocator`, so a game uses the ordinary
 *
 *   use[gba::alloc];
 *   use[vector_new from std::collections::vector];
 *   mut xs = vector_new[i64][alloc::default_allocator[]];
 *
 * instead of writing an array per subsystem. The heap is bounded: an
 * allocation that does not fit returns OutOfMemory rather than growing.
 *
 * EWRAM windows come from the shared ownership map (runtime/gba/ewram.json,
 * exposed as gba::ewram): this module owns the `heap` region
 * (0x02020000 .. 0x02040000) and the runtime's closure allocator owns the
 * `runtime` region (0x02000000 .. 0x02010000). The asset, audio and actor
 * regions in between are never handed out here. A program that wants a smaller
 * window inside the heap region calls init_at before its first allocation.
 *
 * `default_allocator[]` lazily initializes the default window. The fixed value
 * is the global g_heap, so its address is stable for the program's lifetime
 * (the allocator's context is that address). reset[] is the arena-style
 * release-all: it only takes effect when no block is outstanding.
 */

mode[functional];

use[std::alloc::allocator];
use[std::alloc::fixed];
use[std::alloc::arena];
use[std::alloc::pool];
use[gba::ewram];

// the `heap` region of the shared EWRAM ownership map
const HEAP_START: u32 = ewram::HEAP_START;       // 0x02020000
const HEAP_SIZE: i64  = ewram::HEAP_SIZE as i64; // 128 KiB, up to 0x02040000

mut g_heap: fixed::fixed;
mut g_start: i64  = 0;
mut g_size: i64   = 0;
mut g_ready: bool = false;

// use the default upper-half window
func init[] {
    init_at[HEAP_START as i64, HEAP_SIZE];
}

// use the len bytes at start instead: a sub-window of the map's heap region
// (never the asset, audio or actor regions)
func init_at[start: i64, len: i64] {
    expr lo: i64 = ewram::HEAP_START as i64;
    expr hi: i64 = ewram::HEAP_END as i64;
    if[(start < lo) || (len < 0) || (start > hi) || (len > hi - start)] {
        panic["gba::alloc: window is outside the EWRAM heap region"];
    };
    set g_heap  = fixed::fixed_new[start, len];
    set g_start = start;
    set g_size  = len;
    set g_ready = true;
}

// true once a window has been chosen (init_at ran, or an allocation did it)
func ready[] return[bool] {
    return g_ready;
}

// bytes in the current window; 0 before the first use
func capacity[] return[i64] {
    return g_size;
}

// bytes handed out (including alignment padding)
func used[] return[i64] {
    return g_heap.used[];
}

// release every block when none is outstanding; returns the outstanding count
// when it cannot (as fixed::reset). The heap is reusable afterwards.
func reset[] return[i64] {
    return g_heap.reset[];
}

// the integer address (i64, the libsig convention) of a pointer; arm32
// pointers are 32 bits.
// unsafe: reinterprets a pointer as an address, losing its provenance
private isolated @unsafe func addr_of[p: noescape rawptr] return[i64] {
    return bitcast[bitcast[p, u32] as u64, i64];
}

// the EWRAM heap as an allocator value, for vector_new[T][...], hashmap_new,
// pool_new and the other allocator-parameterized collections.
func default_allocator[] return[allocator::allocator] {
    if[!g_ready] {
        init[];
    };
    @unsafe {
        return fixed::fixed_allocator[addr_of[addr[g_heap]]];
    };
}

// an arena of its own drawing chunks from the EWRAM heap: release-all
// semantics for one subsystem (level, frame scratch, ...). Keep the returned
// value in a global or a long-lived local: its address is the allocator context.
func new_arena[] return[arena::arena] {
    return arena::arena_new[default_allocator[]];
}

// the allocator of an arena value made by new_arena. `a` must stay where it
// is (a global or a long-lived local): its address is the allocator context.
func arena_allocator[a: noescape ptr[arena::arena]] return[allocator::allocator] {
    @unsafe {
        return arena::arena_allocator[addr_of[a]];
    };
}

// a pool of equal-sized items drawing chunks from the EWRAM heap. Keep the
// returned value in a global or a long-lived local, as above.
func new_pool[osz: i64, align: i64] return[pool::pool] {
    return pool::pool_new[default_allocator[], osz, align];
}

// the integer address of the heap's first byte, or 0 before it is chosen
func start[] return[i64] {
    return g_start;
}
