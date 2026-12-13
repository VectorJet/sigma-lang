// ═════════════════════════════════════════════════════════════════════════════
// Linked List Through the Arena
// ═════════════════════════════════════════════════════════════════════════════
//
// Builds a singly-linked list in the vec[int] arena pool, then walks it.
// Each node is 2 qword slots: [value, next_idx].
// next_idx = 0 means end of list (null terminator).
//
// The list is built backward so each new node points to the previous head:
//   1. Allocate node(300, 0)      — tail
//   2. Allocate node(200, tail)   — prepend
//   3. Allocate node(100, mid)    — new head
//
// Walk: start at head, follow next_idx, print value, stop at 0.
// expect-out-raw: 100\n200\n300\n7\n

use[std.io];

const[int][LL_VALUE]  = 0;  // slot offset for node value
const[int][LL_NEXT]   = 1;  // slot offset for next pointer
const[int][LL_SLOTS]  = 2;  // total qwords per node

declare func[main]() return[void] {
    // Arena: vec[int] pool
    vec[int][pool] size[100];
    op set[pool[0]] = 1;                    // counter, data starts at pool[1]

    // ── Build list: [100] → [200] → [300] ───────────────────────────────
    // Build backward so we always know the "next" pointer at allocation time.

    // Node 3 (tail): value=300, next=0 (null)
    expr[n3] = pool[0];
    op set[pool[0]] = pool[0] + LL_SLOTS;
    op set[pool[n3 + LL_VALUE]] = 300;
    op set[pool[n3 + LL_NEXT]]  = 0;

    // Node 2 (middle): value=200, next=n3
    expr[n2] = pool[0];
    op set[pool[0]] = pool[0] + LL_SLOTS;
    op set[pool[n2 + LL_VALUE]] = 200;
    op set[pool[n2 + LL_NEXT]]  = n3;

    // Node 1 (head): value=100, next=n2
    expr[head] = pool[0];
    op set[pool[0]] = pool[0] + LL_SLOTS;
    op set[pool[head + LL_VALUE]] = 100;
    op set[pool[head + LL_NEXT]]  = n2;

    // ── Walk the list and print each value ──────────────────────────────
    // current = head, loop while current != 0
    op set[pool[99]] = head;                 // current pointer in pool[99]
    op set[pool[98]] = 0;                    // walk_done flag in pool[98]

    limit[][pool[98] == 0][] {
        expr[curr] = pool[99];               // read current pointer

        pred[bool][curr == 0] -> {
            op set[pool[98]] = 1;            // done
        }

        pred[bool][pool[98] == 0] -> {
            op io.out[int][pool[curr + LL_VALUE]];
            op io.out[str]["\n"];
            op set[pool[99]] = pool[curr + LL_NEXT];
        }
    }

    // ── Print final allocation count ────────────────────────────────────
    op io.out[int][pool[0]];
    op io.out[str]["\n"];
}
