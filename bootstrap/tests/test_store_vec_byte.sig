// Test: vec[byte] inside a store body uses byte stride (index*1) not qword stride (index*8)
// The lookup_global_byte_vec function must walk store body declarations too.
// expect-out-raw: 65666768

use[std.io];

store[data] {
    vec[byte][buf] size[16];

    declare op[write(pos, val)] {
        op set[buf[pos]] = val;
    };

    declare op[read(pos)] {
        expr[r] = buf[pos];
        r
    };

}

declare func[main()] return[void] {
    // Write bytes at various positions via store ops
    eval data.write[0, 65];   // 'A' at pos 0
    eval data.write[1, 66];   // 'B' at pos 1
    eval data.write[5, 67];   // 'C' at pos 5
    eval data.write[9, 68];   // 'D' at pos 9

    // Read back
    expr[v0] = data.read[0];
    expr[v1] = data.read[1];
    expr[v2] = data.read[5];
    expr[v3] = data.read[9];

    // Print: "65666768"
    op io.out[int][v0];
    op io.out[int][v1];
    op io.out[int][v2];
    op io.out[int][v3];
}
