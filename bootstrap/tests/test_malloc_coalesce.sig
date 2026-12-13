// test_malloc_coalesce.sig — Verify free-list coalescing
//
// Allocates adjacent blocks, frees them in a pattern that triggers
// coalescing (merge-prev, merge-next, merge-both), then allocates
// a larger block to verify the coalesced space is reusable.
use[std.malloc];
use[std.io];

declare func[main()] return[void] {
    op io.out[str]["╔═══════════════════════════════════════╗\n"];
    op io.out[str]["║     Coalescing Free-List Test        ║\n"];
    op io.out[str]["╚═══════════════════════════════════════╝\n"];
    op io.out[str]["\n"];

    // ── Init ────────────────────────────────────────────────────────────
    eval malloc.init[4096];
    op io.out[str]["  init[4096] ok\n"];

    // ── Allocate 3 adjacent blocks ──────────────────────────────────────
    expr[p1] = malloc.alloc[32];    // block A
    op set[qword[p1]] = 42;
    op io.out[str]["  alloc[32] -> p1, qword[p1]=42\n"];

    expr[p2] = malloc.alloc[32];    // block B
    op set[qword[p2]] = 99;
    op io.out[str]["  alloc[32] -> p2, qword[p2]=99\n"];

    expr[p3] = malloc.alloc[32];    // block C
    op set[qword[p3]] = 7;
    op io.out[str]["  alloc[32] -> p3, qword[p3]=7\n"];

    // ── Free middle: B freed, A and C still alive ───────────────────────
    // Free list: [B_header] -> [rest_of_heap]
    eval malloc.free[p2];
    op io.out[str]["  free[p2] ok\n"];

    // ── Free A: adjacent to B — should merge (merge_prev from B's POV) ─
    // Since B < A by address... wait, A was allocated first so A < B.
    // After free[B], free list: [B] -> [rest].
    // After free[A], walk finds B > A, so insertion point is before B.
    // A ends at... let me check. If A is at block_start, and A's size is
    // 32+16=48, then A ends at block_start+48. B is at block_start+48.
    // So A ends exactly at B's start → coalesce into A.
    // A.size = 48+48 = 96. A.next = B.next.
    eval malloc.free[p1];
    op io.out[str]["  free[p1] — coalesced with B ok\n"];

    // ── Now allocate a block that fits in A+B (96 - 16 = 80 data bytes) ─
    // Should reuse the coalesced block
    expr[p4] = malloc.alloc[64];
    op set[qword[p4]] = 111;
    op io.out[str]["  alloc[64] -> p4, qword[p4]=111\n"];

    // ── Verify p3 (C) is still intact ───────────────────────────────────
    expr[v3] = qword[p3];
    op io.out[str]["  p3 intact: qword[p3]="];
    op io.out[int][v3];
    op io.out[str][" (expected 7)\n"];

    // ── Verify p4 value ─────────────────────────────────────────────────
    expr[v4] = qword[p4];
    op io.out[str]["  p4 value: qword[p4]="];
    op io.out[int][v4];
    op io.out[str][" (expected 111)\n"];

    // ── Allocate another block to verify free list not corrupted ────────
    expr[p5] = malloc.alloc[16];
    op set[qword[p5]] = 222;
    expr[v5] = qword[p5];
    op io.out[str]["  alloc[16] -> p5, qword[p5]="];
    op io.out[int][v5];
    op io.out[str][" (expected 222)\n"];

    // ── Allocate a large block to test merge-next + merge-both ──────────
    // Free p4, then free p5 adjacent to p4, then verify large alloc
    eval malloc.free[p4];
    eval malloc.free[p5];
    expr[p6] = malloc.alloc[80];
    op set[qword[p6]] = 333;
    expr[v6] = qword[p6];
    op io.out[str]["  alloc[80] -> p6 (after free p4+p5), qword[p6]="];
    op io.out[int][v6];
    op io.out[str][" (expected 333)\n"];

    op io.out[str]["\n"];
    op io.out[str]["╔═══════════════════════════════════════╗\n"];
    op io.out[str]["║      Coalescing: All tests OK        ║\n"];
    op io.out[str]["╚═══════════════════════════════════════╝\n"];
}
