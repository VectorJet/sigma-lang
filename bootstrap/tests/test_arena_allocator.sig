// Tests the arena allocator pattern using vec[int] as a qword memory pool.
//
// vec[int] element access naturally uses 64-bit load/store
// (mov [rax + rbx*8], rcx), is bounds-checked for free, and requires
// no assembly-level deref hacks or raw pointer arithmetic.
//
// pool[0] serves as the allocation counter. Data slots start at pool[1].
// Each "node" is just a contiguous range of qword slots interpreted as fields.
// Node indices are pointers (vec element offsets), not raw memory addresses.
// expect-out-raw: 42\n10\n20\n99\n77\n55\n42\n33\n7\n

use[std.io];

declare func[main]() return[void] {
    // Arena: vec[int] pool (each slot = 8 bytes = one qword / pointer)
    vec[int][pool] size[100];

    // === Initialize allocator counter ===
    // pool[0] = next free slot index (data starts at pool[1])
    op set[pool[0]] = 1;

    // === Allocate node 1: a 3-slot "binary expression" node [type, left, right] ===
    expr[node1] = pool[0];           // node1 = 1
    op set[pool[0]] = pool[0] + 3;   // counter advances to 4

    // Write node1 fields via computed indices
    op set[pool[node1]] = 42;         // type
    op set[pool[node1 + 1]] = 10;     // left child index
    op set[pool[node1 + 2]] = 20;     // right child index

    // === Allocate node 2: a 2-slot "leaf" node [tag, value] ===
    expr[node2] = pool[0];           // node2 = 4
    op set[pool[0]] = pool[0] + 2;   // counter advances to 6

    op set[pool[node2]] = 99;         // tag
    op set[pool[node2 + 1]] = 77;     // value

    // === Verify node 1 (read back, then print) ===
    op io.out[int][pool[node1]];      // expect 42
    op io.out[str]["\n"];
    op io.out[int][pool[node1 + 1]];  // expect 10
    op io.out[str]["\n"];
    op io.out[int][pool[node1 + 2]];  // expect 20
    op io.out[str]["\n"];

    // === Verify node 2 (read back, then print) ===
    op io.out[int][pool[node2]];      // expect 99
    op io.out[str]["\n"];
    op io.out[int][pool[node2 + 1]];  // expect 77
    op io.out[str]["\n"];

    // === Overwrite node2.tag and re-read (proving mutability) ===
    op set[pool[node2]] = 55;
    op io.out[int][pool[node2]];      // expect 55 (overwritten)
    op io.out[str]["\n"];

    // === Verify node 1 is unchanged after node2 overwrite (no overlap) ===
    op io.out[int][pool[node1]];      // expect 42 (still intact)
    op io.out[str]["\n"];

    // === Allocate node 3 after the overwrite (proving counter is still correct) ===
    expr[node3] = pool[0];           // node3 = 6
    op set[pool[0]] = pool[0] + 1;   // counter advances to 7

    op set[pool[node3]] = 33;
    op io.out[int][pool[node3]];      // expect 33
    op io.out[str]["\n"];

    // === Print final allocation count ===
    op io.out[int][pool[0]];          // expect 7
    op io.out[str]["\n"];
}
