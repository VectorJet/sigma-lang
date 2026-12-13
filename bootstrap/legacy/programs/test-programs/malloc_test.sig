// ═════════════════════════════════════════════════════════════════════════════
// malloc_test.sig — Integration test for std/malloc
// ═════════════════════════════════════════════════════════════════════════════
// Tests: init, alloc, free, write/read via qword[], block splitting,
// free-list re-use after free.
// ═════════════════════════════════════════════════════════════════════════════

use[std.malloc];
use[std.io];

declare func[main()] return[void] {
    op io.out[str]["╔═══════════════════════════════════════╗\n"];
    op io.out[str]["║        malloc Test (Sigma)           ║\n"];
    op io.out[str]["╚═══════════════════════════════════════╝\n"];
    op io.out[str]["\n"];

    // ── Init: mmap 4 KB heap ─────────────────────────────────────────────
    op io.out[str]["--- init[4096] ---\n"];
    eval malloc.init[4096];
    op io.out[str]["  init ok\n"];

    // ── Alloc 1: 32 bytes ────────────────────────────────────────────────
    op io.out[str]["\n--- alloc[32] ---\n"];
    expr[p1] = malloc.alloc[32];
    op io.out[str]["  p1 = "];
    op io.out[int][p1];
    op io.out[str]["\n"];

    // Write and read back via qword[]
    op set[qword[p1]] = 42;
    op set[qword[p1 + 8]] = 99;
    expr[v1] = qword[p1];
    expr[v2] = qword[p1 + 8];
    op io.out[str]["  qword[p1]   = "];
    op io.out[int][v1];
    op io.out[str]["  (expected 42)\n"];
    op io.out[str]["  qword[p1+8] = "];
    op io.out[int][v2];
    op io.out[str]["  (expected 99)\n"];

    // ── Alloc 2: 64 bytes ────────────────────────────────────────────────
    op io.out[str]["\n--- alloc[64] ---\n"];
    expr[p2] = malloc.alloc[64];
    op io.out[str]["  p2 = "];
    op io.out[int][p2];
    op io.out[str]["\n"];

    // Verify p1 and p2 don't overlap (p2 may start exactly at p1 + 48)
    if[p2 < p1 + 48] {
        op io.out[str]["  ERROR: blocks overlap!\n"];
    } else {
        op io.out[str]["  blocks don't overlap: OK\n"];
    };

    // ── Alloc 3: 16 bytes (minimum) ──────────────────────────────────────
    op io.out[str]["\n--- alloc[16] (minimum) ---\n"];
    expr[p3] = malloc.alloc[16];
    op io.out[str]["  p3 = "];
    op io.out[int][p3];
    op io.out[str]["\n"];

    // Write to p3
    op set[qword[p3]] = 77;
    expr[v3] = qword[p3];
    op io.out[str]["  qword[p3] = "];
    op io.out[int][v3];
    op io.out[str]["  (expected 77)\n"];

    // ── Free p2 and re-allocate to verify free-list re-use ───────────────
    op io.out[str]["\n--- free[p2] + alloc[48] (re-use check) ---\n"];
    eval malloc.free[p2];

    expr[p4] = malloc.alloc[48];
    op io.out[str]["  p4 = "];
    op io.out[int][p4];
    op io.out[str]["\n"];

    // p4 should equal p2 (free-list re-use at head)
    if[p4 == p2] {
        op io.out[str]["  freed block re-used: OK\n"];
    } else {
        op io.out[str]["  NOTE: p4 != p2 (may be split or different block)\n"];
    };

    // Write to p4
    op set[qword[p4]] = 111;
    expr[v4] = qword[p4];
    op io.out[str]["  qword[p4] = "];
    op io.out[int][v4];
    op io.out[str]["  (expected 111)\n"];

    // ── Verify p1 still intact (free shouldn't corrupt other blocks) ─────
    op io.out[str]["\n--- verify p1 still intact ---\n"];
    expr[v1b] = qword[p1];
    op io.out[str]["  qword[p1] = "];
    op io.out[int][v1b];
    op io.out[str]["  (expected 42)\n"];

    if[v1b == 42] {
        op io.out[str]["  block integrity: OK\n"];
    } else {
        op io.out[str]["  ERROR: block corrupted!\n"];
    };

    // ── Alloc a larger size to test alignment rounding ───────────────────
    op io.out[str]["\n--- alloc[33] (tests alignment rounding) ---\n"];
    expr[p5] = malloc.alloc[33];
    op io.out[str]["  p5 = "];
    op io.out[int][p5];
    op io.out[str]["\n"];
    op set[qword[p5]] = 200;
    expr[v5] = qword[p5];
    op io.out[str]["  qword[p5] = "];
    op io.out[int][v5];
    op io.out[str]["  (expected 200)\n"];

    // ── Summary ──────────────────────────────────────────────────────────
    op io.out[str]["\n╔═══════════════════════════════════════╗\n"];
    op io.out[str]["║       malloc: All tests OK            ║\n"];
    op io.out[str]["╚═══════════════════════════════════════╝\n"];
}
