// test_store_3store_vec_func_stress.sig — three stores with vec fields
// interleaved with func consts.
//
// Stress lock for the store BSS loop (sigma/codegen.s .bss_scan_store): the
// loop keeps r11 = store name_ptr, r13 = fields_ptr, r14 = fields_count,
// r15 = index live across every field handler. Each store here interleaves
// a vec field (whose emission switches to .data, writes a length word +
// `times N db 0`, then switches back to .bss) with a func const (which also
// switches to .data for the `dq <func_label>` pointer) and a plain var
// field. All three stores declare the *same* field names (buf/cb/tail) but
// in different orders, so any clobber of r11/r15, a mis-prefixed label, or
// a wrong section restore produces wrong output or a nasm error.
// expect-out-raw: 65\n66\n67\n15\n7\n100\n9\n22\n9\n42\n20\n6\n5\n49\n21\n

use[std.io];

store[alpha] {
    vec[byte][buf] size[8];                          // byte stride
    const[func[int, int] return[int]][cb] = addr[add];
    var[tail];

    declare op[write(pos, val)] {
        op set[buf[pos]] = val;
    };

    declare op[read(pos)] {
        expr[r] = buf[pos];
        r
    };
}

store[beta] {
    const[func[int, int] return[int]][cb] = addr[sub];
    vec[int][buf] size[4];                           // qword stride
    var[tail];

    declare op[write(pos, val)] {
        op set[buf[pos]] = val;
    };

    declare op[read(pos)] {
        expr[r] = buf[pos];
        r
    };
}

store[gamma] {
    var[tail];
    vec[byte][buf] size[6];
    const[func[int, int] return[int]][cb] = addr[mul];

    declare op[write(pos, val)] {
        op set[buf[pos]] = val;
    };

    declare op[read(pos)] {
        expr[r] = buf[pos];
        r
    };
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[mul(a, b)] return[int] {
    return a * b;
}

declare func[main()] return[void] {
    // ── alpha: vec[byte] first, const in the middle ──────────────────
    eval alpha.write[0, 65];    // 'A'
    eval alpha.write[3, 66];    // 'B'
    eval alpha.write[7, 67];    // 'C'
    expr[a0] = alpha.read[0];
    expr[a3] = alpha.read[3];
    expr[a7] = alpha.read[7];
    op io.out[int][a0];  // 65
    op io.out[str]["\n"];
    op io.out[int][a3];  // 66
    op io.out[str]["\n"];
    op io.out[int][a7];  // 67
    op io.out[str]["\n"];

    // direct call through alpha's func const
    expr[a1] = alpha[cb][10, 5];
    op io.out[int][a1];  // 15
    op io.out[str]["\n"];

    // alpha's tail field resolves to var_alpha_tail
    op set[alpha[tail]] = 7;
    expr[a2] = alpha[tail];
    op io.out[int][a2];  // 7
    op io.out[str]["\n"];

    // ── beta: const first, vec[int] middle ───────────────────────────
    eval beta.write[0, 100];
    eval beta.write[2, 9];
    expr[b0] = beta.read[0];
    expr[b2] = beta.read[2];
    op io.out[int][b0];  // 100
    op io.out[str]["\n"];
    op io.out[int][b2];  // 9
    op io.out[str]["\n"];

    expr[b1] = beta[cb][30, 8];
    op io.out[int][b1];  // 22
    op io.out[str]["\n"];

    op set[beta[tail]] = 9;
    expr[b3] = beta[tail];
    op io.out[int][b3];  // 9
    op io.out[str]["\n"];

    // ── gamma: var first, vec middle, const last ─────────────────────
    eval gamma.write[1, 42];
    expr[g1] = gamma.read[1];
    op io.out[int][g1];  // 42
    op io.out[str]["\n"];

    expr[g2] = gamma[cb][4, 5];
    op io.out[int][g2];  // 20
    op io.out[str]["\n"];

    op set[gamma[tail]] = 6;
    expr[g3] = gamma[tail];
    op io.out[int][g3];  // 6
    op io.out[str]["\n"];

    // ── copies of each store's const keep indirect-call semantics ────
    expr[fa] = alpha[cb];
    expr[fb] = beta[cb];
    expr[fg] = gamma[cb];
    expr[c1] = fa[2, 3];
    op io.out[int][c1];  // 5
    op io.out[str]["\n"];
    expr[c2] = fb[50, 1];
    op io.out[int][c2];  // 49
    op io.out[str]["\n"];
    expr[c3] = fg[7, 3];
    op io.out[int][c3];  // 21
    op io.out[str]["\n"];
}
