// test_store_dot_static_field.sig — Formal test for the unified dot access
// of store global variables (formerly store::field, now deprecated as ::).
//
// Tests that store.field resolves to the address of a public store variable
// and can be read/written via qword[store.field] and op set[qword[store.field]].
//
// Uses std/malloc.sig which declares:
//   public var[heap_start];   public var[heap_end];
// expect-out-raw: 4096114299

use[std.malloc];
use[std.io];

declare func[main()] return[void] {
    // ── Init — mmap 4096 bytes ─────────────────────────────────────────
    eval malloc.init[4096];

    // ── 1. Read heap_start and heap_end via dot syntax ─────────────────
    // store.field gives the ADDRESS of the store variable.
    // qword[store.field] reads the VALUE stored in that variable.
    expr[hs] = qword[malloc.heap_start];   // mmap base address
    expr[he] = qword[malloc.heap_end];     // mmap base + 4096

    // Verify: difference must equal the init size
    expr[diff] = he - hs;
    op io.out[int][diff];

    // Verify: heap_start > 0 (mmap succeeded)
    if[hs > 0] {
        op io.out[int][1];
    } else {
        op io.out[int][0];
    };

    // Verify: heap_end > heap_start
    if[he > hs] {
        op io.out[int][1];
    } else {
        op io.out[int][0];
    };

    // ── 2. Write to a public store variable via dot syntax ─────────────
    // Write a known value to heap_start, then read it back
    op set[qword[malloc.heap_start]] = 42;
    expr[v] = qword[malloc.heap_start];
    op io.out[int][v];

    // ── 3. Use dot with addr[] expression ──────────────────────────────
    // addr[malloc.heap_start] should also work (dot as primary)
    expr[p] = malloc.heap_start;   // address of var_malloc_heap_start
    op set[qword[p]] = 99;
    expr[v2] = qword[malloc.heap_start];
    op io.out[int][v2];
}
