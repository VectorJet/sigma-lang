// ═════════════════════════════════════════════════════════════════════════════
// std/malloc.sig — Free-List Heap Allocator
// ═════════════════════════════════════════════════════════════════════════════
//
// First-fit free-list allocator backed by Linux mmap (MAP_ANONYMOUS).
// Allocates from a free list with block splitting; freed blocks are
// returned to the head of the free list (no coalescing yet).
//
// Block header (16 bytes, at start of each block):
//   +0: qword size    — total block size INCLUDING header (16-byte aligned)
//   +8: qword next    — pointer to next free block, or 0 = end of list
//
// User data starts at block + 16, so the minimum allocation is 16 bytes.
//
// Import: use[std.malloc];
//
// Usage:
//   eval malloc.init[65536];           // mmap 64 KB heap
//   expr[p] = malloc.alloc[32];        // allocate 32 bytes
//   op set[qword[p]] = 42;             // write via raw pointer
//   expr[v] = qword[p];               // read via raw pointer
//   eval malloc.free[p];               // return to free list
//
// ═════════════════════════════════════════════════════════════════════════════


use[sys];

store[malloc] {

    // ─── State Fields ──────────────────────────────────────────────────

    public var[heap_start];   // base address from mmap
    public var[heap_end];     // end of mmap'd region
    var[free_list];    // pointer to first free block header (or 0 = empty)
    var[result];       // return value for alloc (address or 0 on OOM)

    // ─── init(n): public entry — mmap n bytes, set up single free block ──

    declare op[init(n)] {
        // Linux mmap(addr=0, len=n, prot=3, flags=MAP_PRIVATE|MAP_ANONYMOUS
        // = 0x22 = 34, fd=-1, off=0) via the composable sys submodule;
        // returns the base in rax. (Sigma literals are decimal outside
        // @asm bodies, hence 34 not 0x22.)
        expr[hp] = sys.sys_mmap[0, n, 3, 34, -1, 0];
        op set[heap_start] = hp;
        op set[result] = hp;

        // Set heap_end = hp + n BEFORE using it
        op set[heap_end] = hp + n;

        // Set up initial free block covering the entire heap
        op set[qword[hp]] = n;            // block.size = n (entire mmap region)
        op set[qword[hp + 8]] = 0;        // block.next = 0 (end of list)
        op set[free_list] = hp;            // free_list points to it
    };

    // ─── alloc(n): first-fit free list allocation with block splitting ────

    declare op[alloc(n)] {
        // Round n up to 16-byte alignment
        expr[aligned] = n;
        if[n % 16 != 0] {
            op set[aligned] = n + (16 - n % 16);
        };

        // Total block size needed = header (16) + aligned user data
        expr[needed] = aligned + 16;
        expr[min_split] = 32;    // minimum remainder for a split

        // Walk the free list
        mut expr[prev] = 0;      // previous block (for unlinking)
        mut expr[block] = free_list;
        mut expr[found] = 0;
        op set[result] = 0;      // default: OOM

        limit[][found == 0][] {
            if[block == 0] {
                // End of free list — OOM
                op set[found] = 1;
                // result stays 0
            } else {
                expr[bsize] = qword[block];          // block.size

                if[bsize >= needed] {
                    expr[remain] = bsize - needed;

                    if[remain >= min_split] {
                        // ── SPLIT: carve out `needed` bytes, leave remainder ──
                        expr[nb] = block + needed;    // new free block address

                        // Set up the new free block
                        op set[qword[nb]] = remain;            // size
                        op set[qword[nb + 8]] = qword[block + 8];  // next

                        // Shrink the allocated block
                        op set[qword[block]] = needed;

                        // Link prev → new free block (removing allocated block)
                        if[prev == 0] {
                            op set[free_list] = nb;
                        } else {
                            op set[qword[prev + 8]] = nb;
                        };
                    } else {
                        // ── NO SPLIT: remove the whole block from free list ──
                        if[prev == 0] {
                            op set[free_list] = qword[block + 8];
                        } else {
                            op set[qword[prev + 8]] = qword[block + 8];
                        };
                    };

                    // Return pointer to user data (past the 16-byte header)
                    op set[result] = block + 16;
                    op set[found] = 1;

                } else {
                    // Block too small — keep walking
                    op set[prev] = block;
                    op set[block] = qword[block + 8];  // block.next
                };
            };
        };

        result
    };

    // ─── free(p): return memory to the free list with coalescing ─────────
    //
    // Inserts the block at the correct address-sorted position in the free
    // list and merges with adjacent free blocks (prev and/or next) to
    // prevent heap fragmentation.
    //
    // Algorithm:
    //   1. Walk free list to find insertion point (address-sorted)
    //   2. Check if prev ends exactly at block start → merge with prev
    //   3. Check if block ends exactly at curr start → merge with curr
    //   4. Handle all four outcomes: no-merge, merge-prev, merge-next,
    //      merge-both (all three blocks combined)

    declare op[free(p)] {
        // The block header is 16 bytes before the user data pointer
        expr[block] = p - 16;
        expr[bsize] = qword[block];

        // ── Walk free list for address-sorted insertion point ────────────
        // Find first free block curr such that curr >= block.
        // prev is the last block with address < block (or 0 if none).
        mut expr[prev] = 0;
        mut expr[curr] = free_list;
        mut expr[walking] = 1;

        limit[][walking == 1][] {
            if[curr == 0] {
                op set[walking] = 0;
            } else {
                if[curr < block] {
                    op set[prev] = curr;
                    op set[curr] = qword[curr + 8];
                } else {
                    op set[walking] = 0;
                };
            };
        };

        // ── Check adjacency with prev ────────────────────────────────────
        expr[merge_prev] = 0;
        if[prev != 0] {
            expr[prev_end] = prev + qword[prev];
            if[prev_end == block] {
                op set[merge_prev] = 1;
            };
        };

        // ── Check adjacency with curr ────────────────────────────────────
        expr[merge_next] = 0;
        if[curr != 0] {
            expr[block_end] = block + bsize;
            if[block_end == curr] {
                op set[merge_next] = 1;
            };
        };

        // ── Apply merges ─────────────────────────────────────────────────
        if[merge_prev == 1] {
            if[merge_next == 1] {
                // Merge all three: prev absorbs block AND curr
                op set[qword[prev]] = qword[prev] + bsize + qword[curr];
                op set[qword[prev + 8]] = qword[curr + 8];
            } else {
                // Merge block into prev only
                op set[qword[prev]] = qword[prev] + bsize;
                // prev.next already points to curr — unchanged
            };
        } else {
            if[merge_next == 1] {
                // Block absorbs curr
                op set[qword[block]] = bsize + qword[curr];
                op set[qword[block + 8]] = qword[curr + 8];
                // Link prev -> block (or free_list = block)
                if[prev == 0] {
                    op set[free_list] = block;
                } else {
                    op set[qword[prev + 8]] = block;
                };
            } else {
                // No merge — sorted insertion
                op set[qword[block + 8]] = curr;
                if[prev == 0] {
                    op set[free_list] = block;
                } else {
                    op set[qword[prev + 8]] = block;
                };
            };
        };
    };
}
