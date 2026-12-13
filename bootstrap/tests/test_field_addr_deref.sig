// Test: return address of a global from a function, then write to it via qword
// through another function and directly in main. Also test addr[store_field_offset]
// for store field access via qword.
//
// NOTE: deref is a byte-level operation (reads/writes 1 byte).
// For qword-level access, use qword[rawptr] instead.
// expect-out-raw: 777777999999444444888

use[std.io];

store[point] {
    var[x];
    var[y];
}

// Global backing value for addr/qword test
const[int][storage] = 42;

// Function: return address of a global (safe — globals persist)
declare func[get_storage_addr()] {
    addr[storage]
}

// Function: write a qword to a pointer
declare func[write_qword(p, val)] return[void] {
    op set[qword[p]] = val;
}

// Function: read a qword from a pointer
declare func[read_qword(p)] {
    qword[p]
}

declare func[main()] return[void] {
    // ── Part 1: Global addr through function return ──
    // Get address of global via function return
    expr[rawptr] = get_storage_addr[];

    // Write qword through the pointer via another function
    eval write_qword[rawptr, 777];
    // Verify global is updated
    op io.out[int][storage];

    // Read qword through the pointer via another function (different from writer)
    expr[v1] = read_qword[rawptr];
    op io.out[int][v1];

    // Write qword directly in main
    op set[qword[rawptr]] = 999;
    // Read qword directly in main
    expr[v2] = qword[rawptr];
    op io.out[int][v2];

    // Verify global is updated again
    op io.out[int][storage];

    // ── Part 2: Store field addr via offset (in main only) ──
    expr[p] = point[x = 10, y = 20];

    // Take addr of field x via offset 0
    expr[xptr] = addr[p + 0];
    // Write qword to field x
    op set[qword[xptr]] = 444;
    // Read named field to verify
    expr[v3] = p.x;
    op io.out[int][v3];
    // Read via qword through pointer
    expr[v4] = qword[xptr];
    op io.out[int][v4];

    // Take addr of field y via offset 8, write through
    expr[yptr] = addr[p + 8];
    op set[qword[yptr]] = 888;
    expr[v5] = p.y;
    op io.out[int][v5];
}
