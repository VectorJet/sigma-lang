// test_byte_vec_global.sig — Formal test for vec[byte] access with byte stride
//
// Covers three scope levels where vec[byte] must use byte stride (index*1)
// instead of qword stride (index*8):
//
//   1. Top-level global: declared outside any function/store
//   2. Store-scoped:     declared inside a store body
//   3. Local:            declared inside a function (stack-allocated)
//
// If qword stride were used instead of byte stride, indices > 0 would
// read/write the wrong bytes (e.g. buf[1] would write to buf+8 not buf+1).
// expect-out-raw: 6566676869979899100495051

use[std.io];

// ── 1. Top-level global vec[byte] ───────────────────────────────────────
vec[byte][g_buf] size[16];

// ── 2. Store-scoped vec[byte] ───────────────────────────────────────────
store[data] {
    vec[byte][s_buf] size[16];

    declare op[s_write(pos, val)] {
        op set[s_buf[pos]] = val;
    };

    declare op[s_read(pos)] {
        expr[r] = s_buf[pos];
        r
    };
}

declare func[main()] return[void] {
    // ── Test 1: Top-level global vec[byte] ─────────────────────────────
    // Write at byte offsets: 0, 1, 3, 7, 15
    op set[g_buf[0]]  = 65;  // 'A'
    op set[g_buf[1]]  = 66;  // 'B'
    op set[g_buf[3]]  = 67;  // 'C'
    op set[g_buf[7]]  = 68;  // 'D'
    op set[g_buf[15]] = 69;  // 'E' (max index for size 16)

    // Read back via op (direct vec read)
    expr[g0] = g_buf[0];
    expr[g1] = g_buf[1];
    expr[g3] = g_buf[3];
    expr[g7] = g_buf[7];
    expr[g15] = g_buf[15];

    // Print global results: "6566676869"
    op io.out[int][g0];
    op io.out[int][g1];
    op io.out[int][g3];
    op io.out[int][g7];
    op io.out[int][g15];

    // ── Test 2: Store-scoped vec[byte] (via store ops) ─────────────────
    eval data.s_write[0, 97];    // 'a' (97)
    eval data.s_write[1, 98];    // 'b' (98)
    eval data.s_write[6, 99];    // 'c' (99)
    eval data.s_write[14, 100];  // 'd' (100)

    expr[s0] = data.s_read[0];
    expr[s1] = data.s_read[1];
    expr[s6] = data.s_read[6];
    expr[s14] = data.s_read[14];

    // Print store results: "979899100"
    op io.out[int][s0];
    op io.out[int][s1];
    op io.out[int][s6];
    op io.out[int][s14];

    // ── Test 3: Local vec[byte] (stack-allocated) ──────────────────────
    vec[byte][l_buf] size[8];
    op set[l_buf[0]] = 49;  // '1'
    op set[l_buf[1]] = 50;  // '2'
    op set[l_buf[4]] = 51;  // '3'

    expr[l0] = l_buf[0];
    expr[l1] = l_buf[1];
    expr[l4] = l_buf[4];

    // Print local results: "495051"
    op io.out[int][l0];
    op io.out[int][l1];
    op io.out[int][l4];
}
