/*
 * features/expressions/lower — expressions in sigIL.
 *
 * Literals and strings, identifiers and addresses, fields and indexing, unary and
 * checked binary arithmetic, conversions and string comparison, store instances.
 */

use[
    AK_ANYAS,
    AK_CONSTREF,
    AK_FIELD,
    AK_FUNCREF,
    AK_INDEX,
    AK_LEN,
    AK_MODREF,
    AK_TAG,
    AK_VARIANT,
    F_ERR,
    F_NOCHECK,
    F_RAW,
    F_UNCHECKED,
    F_UNTIL,
    OPT_NO_BOUNDS,
    OPT_UNSAFE_UNION,
    SF_CAPTURE,
    SK_CONST,
    SK_FUNC,
    SK_GLOBAL,
    SK_LOCAL,
    SK_PARAM,
    TY_ANY,
    TY_ARRAY,
    TY_BOOL,
    TY_CHAR,
    TY_CLOSURE,
    TY_CSTR,
    TY_F32,
    TY_F64,
    TY_IFACE,
    TY_INT,
    TY_NULL,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_TUPLE,
    TY_UNION,
    TY_VOID,
    T_AMP,
    T_ANDAND,
    T_ASSIGN_OFS,
    T_BANG,
    T_CARET,
    T_EQ,
    T_EQEQ,
    T_GT,
    T_LE,
    T_LT,
    T_MINUS,
    T_MINUSS,
    T_MINUSW,
    T_NE,
    T_OROR,
    T_PERCENT,
    T_PIPE,
    T_PLUS,
    T_PLUSS,
    T_PLUSW,
    T_ROTL,
    T_ROTR,
    T_SHL,
    T_SHR,
    T_SLASH,
    T_STARW,
    T_TILDE,
    T_XOR,
    from defs
];
use[
    KW_NOR,
    KW_XOR,
    N_ADDR,
    N_APPLY,
    N_ARRAYLIT,
    N_AS,
    N_BINARY,
    N_BOOL,
    N_BYTE,
    N_CATCH,
    N_CHAR,
    N_CLOSURE,
    N_DEREF,
    N_FLOAT,
    N_HANDLE,
    N_IDENT,
    N_IF,
    N_INT,
    N_MATCH,
    N_MEMBER,
    N_NULL,
    N_OPDECL,
    N_STR,
    N_TRY,
    N_TUPLE,
    N_UNARY,
    from syntax
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    buf_sigil_bytes,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    fe_keep_begin,
    fe_keep_end,
    mem_eq,
    opt_on,
    range_is,
    from rt
];
use[bi_exp, bi_round from bigfloat];
use[bi_from, bi_hex, bi_parse from bigint];
use[vec_at, vec_len, vec_new, vec_push from util];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_src,
    node_ty,
    node_variant,
    from node
];
use[as_sym, as_ty, as_variant, sym_h, sym_some, ty_h from records];
use[hex_val from sigma::compiler::infrastructure::lexer::scanner];
use[
    ty_any,
    ty_any_id,
    ty_bits,
    ty_bool,
    ty_f64,
    ty_i64,
    ty_int,
    ty_is_agg,
    ty_is_float,
    ty_is_int,
    ty_rawptr,
    ty_sig,
    ty_signed,
    ty_size,
    ty_str,
    ty_u8,
    from sigma::compiler::infrastructure::types::database
];
use[tuple_offset, union_find_type, union_tag_type from sigma::compiler::infrastructure::types::unions];
use[sema_const_value from sigma::compiler::infrastructure::sema::modules];
use[eval_const, eval_const_exact from sigma::compiler::features::comptime::check];
use[is_compare_op, is_literal_tree, lit_int_value, lit_is_wide from sigma::compiler::core::hooks];
use[is_bitfield_store from sigma::compiler::features::declarations::layout];
use[gget_G_data from sigma::compiler::core::hooks];
use[
    check_trap,
    check_trap_vals,
    e,
    ei,
    ety,
    ev,
    i1,
    i2,
    iaddr,
    iconv,
    ifield,
    iload,
    imm,
    imm_text,
    ioffset,
    istore,
    jmp,
    jnz,
    label,
    ln,
    nl,
    place_label,
    slot,
    tmp,
    trap_at,
    widen_i64,
    from sigma::compiler::infrastructure::sigil::emit
];
use[gget_G_dpfx, gget_G_nstr, gset_G_nstr from sigma::compiler::features::asm::lower];
use[
    gen_variant,
    payload_value,
    store_payload,
    union_convert,
    union_payload_ptr,
    union_set_tag,
    union_store_payload,
    union_tag,
    union_typed_addr,
    from sigma::compiler::features::unions::lower
];
use[gen_complex_binary, gen_math_binary from sigma::compiler::features::math::lower];
use[gen_simd_unary from sigma::compiler::core::hooks];
use[gen_catch, gen_try from sigma::compiler::core::hooks];
use[gen_match, tuple_member_type from sigma::compiler::core::hooks];
use[gen_if from sigma::compiler::features::controlflow::lower];
use[gen_init, gen_zero from sigma::compiler::features::bindings::lower];
use[capture_addr, gen_closure_value, ty_closure_any from sigma::compiler::core::hooks];
use[func_sym, gen_apply, gget_G_curfn, itab_sym, param_sig, sym_slot from sigma::compiler::core::hooks];
use[bf_get_addr, bf_set_addr, gen_bitfield_field, global_sym from sigma::compiler::core::hooks];
use[
    addr_operand,
    apply_args,
    apply_callee,
    arraylit_elements,
    as_operand,
    ast_float_text,
    ast_int_text,
    binary_lhs,
    binary_operator,
    binary_rhs,
    deref_operand,
    float_text_len,
    int_text_len,
    member_object,
    str_token,
    str_token_len,
    tuple_elements,
    unary_operand,
    unary_operator,
    from sigma::compiler::features::expressions::ast
];
use[cast_fits, check_sign_change, check_wide_range, int_view_bits from sigma::compiler::features::expressions::casts];
use[gen_handle from sigma::compiler::features::effects::lower];

export func ielem[t: i64, a: i64, idx: i64] return[i64] {
    expr d = tmp[];
    ln[];
    ev[d];
    e[" = elem ptr("];
    ety[t];
    e[") "];
    ev[a];
    e[", i64 "];
    ev[idx];
    nl[];
    return d;
}

// memcmp order of two str values: -1, 0, 1 (an i64)
export func gen_str_cmp[a: i64, b: i64] return[i64] {
    expr ap  = iload[ty_rawptr[], ifield[ty_str[], a, 0]];
    expr al  = iload[ty_i64[], ifield[ty_str[], a, 1]];
    expr bp  = iload[ty_rawptr[], ifield[ty_str[], b, 0]];
    expr bl  = iload[ty_i64[], ifield[ty_str[], b, 1]];
    expr ap8 = tmp[];
    expr bp8 = tmp[];
    ln[];
    ev[ap8];
    e[" = bitcast ptr(void) "];
    ev[ap];
    e[" to ptr(u8)\n"];
    ln[];
    ev[bp8];
    e[" = bitcast ptr(void) "];
    ev[bp];
    e[" to ptr(u8)\n"];
    expr r = tmp[];
    ln[];
    ev[r];
    e[" = call i64 @__sigma_str_cmp(ptr(u8) "];
    ev[ap8];
    e[", i64 "];
    ev[al];
    e[", ptr(u8) "];
    ev[bp8];
    e[", i64 "];
    ev[bl];
    e[")\n"];
    return r;
}

// two str values have the same bytes: an i1
export func gen_str_eq[a: i64, b: i64] return[i64] {
    expr ap  = iload[ty_rawptr[], ifield[ty_str[], a, 0]];
    expr al  = iload[ty_i64[], ifield[ty_str[], a, 1]];
    expr bp  = iload[ty_rawptr[], ifield[ty_str[], b, 0]];
    expr bl  = iload[ty_i64[], ifield[ty_str[], b, 1]];
    expr ap8 = tmp[];
    expr bp8 = tmp[];
    ln[];
    ev[ap8];
    e[" = bitcast ptr(void) "];
    ev[ap];
    e[" to ptr(u8)\n"];
    ln[];
    ev[bp8];
    e[" = bitcast ptr(void) "];
    ev[bp];
    e[" to ptr(u8)\n"];
    expr r = tmp[];
    ln[];
    ev[r];
    e[" = call i64 @__sigma_str_eq(ptr(u8) "];
    ev[ap8];
    e[", i64 "];
    ev[al];
    e[", ptr(u8) "];
    ev[bp8];
    e[", i64 "];
    ev[bl];
    e[")\n"];
    return i2["cne", ty_i64[], r, imm[ty_i64[], 0]];
}

// the value of n converted to type t (implicit widening, book 3/7.1)
export func gen_value_as[n: i64, t: i64] return[i64] {
    if[t != 0 && as_ty[t].kind == TY_ANY && node_ty[n] != 0 && as_ty[node_ty[n]].kind != TY_ANY] {
        // an any points at the value's own storage (book 5.3)
        return make_any[gen_addr[n], node_ty[n]];
    };
    expr h = gen_expr[n];
    return coerce[h, node_ty[n], t];
}

export func coerce[h: i64, src_t: i64, dst_t: i64] return[i64] {
    @unsafe {
        if[src_t == dst_t || dst_t == 0 || src_t == 0] {
            return h;
        };
        expr fk = deref[bitcast[src_t, rawptr], i64];
        expr tk = deref[bitcast[dst_t, rawptr], i64];
        if[fk == TY_INT && tk == TY_INT && as_ty[src_t].a < as_ty[dst_t].a] {
            if[as_ty[src_t].b == 1] {
                return iconv["sext", src_t, h, dst_t];
            };
            return iconv["zext", src_t, h, dst_t];
        };
        if[fk == TY_F32 && tk == TY_F64] {
            return iconv["fext", src_t, h, dst_t];
        };
        if[(fk == TY_PTR || fk == TY_RAWPTR) && (tk == TY_PTR || tk == TY_RAWPTR)] {
            // Explicit pointer `as` conversions are sigIL bitcasts. Exact
            // pointee typing is otherwise preserved by the operand checker.
            return iconv["bitcast", src_t, h, dst_t];
        };
        if[fk == TY_INT && (tk == TY_F64 || tk == TY_F32)] {
            if[as_ty[src_t].b == 1] {
                return iconv["sitofp", src_t, h, dst_t];
            };
            return iconv["uitofp", src_t, h, dst_t];
        };
        if[fk == TY_CSTR && tk == TY_STR] {
            // a cstr into a str: measure it (book 8.3)
            return gen_cstr_to_str[h];
        };
        if[tk == TY_SLICE && fk == TY_ARRAY] {
            // array[T, N] viewed as slice[T]: { addr, N }
            expr sv = slot[ty_str[]];
            istore[ty_rawptr[], h, ifield[ty_str[], sv, 0]];
            istore[ty_i64[], imm[ty_i64[], as_ty[src_t].b], ifield[ty_str[], sv, 1]];
            return sv;
        };
        if[tk == TY_SLICE && fk == TY_STR] {
            return h;
        };
        if[fk == TY_SLICE && (tk == TY_PTR || tk == TY_RAWPTR)] {
            return iload[ty_rawptr[], ifield[ty_str[], h, 0]];
        };
        if[tk == TY_UNION && fk == TY_UNION] {
            return union_convert[h, src_t, dst_t];
        };
        if[tk == TY_IFACE && fk == TY_PTR] {
            // ptr[S] as an interface value: { self, S's op table } (book 17.13)
            expr sd = as_ty[as_ty[src_t].a].c;
            expr iv = slot[dst_t];
            istore[ty_rawptr[], h, ifield[ty_closure_any[], iv, 0]];
            istore[ty_rawptr[], iaddr[itab_sym[sd]], ifield[ty_closure_any[], iv, 1]];
            return iv;
        };
        if[tk == TY_ANY && fk != TY_ANY] {
            if[ty_is_agg[src_t] == 1] {
                return make_any[h, src_t];
            };
            expr asl = slot[src_t];
            istore[src_t, h, asl];
            return make_any[asl, src_t];
        };
        if[tk == TY_UNION] {
            // a variant's value: tag it (book 12.4)
            expr v = union_find_type[dst_t, src_t];
            if[v == 0] {
                return h;
            };
            expr sl = slot[dst_t];
            union_set_tag[sl, dst_t, as_variant[v].discriminant];
            if[as_variant[v].payload != 0 && as_ty[as_variant[v].payload].kind != TY_NULL] {
                union_store_payload[
                    sl,
                    dst_t,
                    coerce[h, src_t, as_variant[v].payload],
                    as_variant[v].payload,
                ];
            };
            return sl;
        };
        return h;
    };
}

export func gen_cstr_to_str[h: i64] return[i64] {
    expr s   = slot[ty_str[]];
    expr ctr = slot[ty_i64[]];
    istore[ty_i64[], imm[ty_i64[], 0], ctr];
    expr lh = label[];
    expr lb = label[];
    expr lx = label[];
    place_label[lh];
    expr iv = iload[ty_i64[], ctr];
    expr q  = ioffset[h, iv];
    expr ch = iload[ty_u8[], q];
    expr z  = i2["ceq", ty_u8[], ch, imm[ty_u8[], 0]];
    jnz[z, lx, lb];
    place_label[lb];
    istore[ty_i64[], i2["add", ty_i64[], iv, imm[ty_i64[], 1]], ctr];
    jmp[lh];
    place_label[lx];
    expr n = iload[ty_i64[], ctr];
    istore[ty_rawptr[], h, ifield[ty_str[], s, 0]];
    istore[ty_i64[], n, ifield[ty_str[], s, 1]];
    return s;
}

// the integer literal n, or its negation, of type t: sigil reads it exactly at
// any width, though not in octal
func gen_exact_literal[n: i64, t: i64, negative: bool] return[i64] {
    expr b     = buf_new[64];
    expr p     = ast_int_text[n];
    expr len   = int_text_len[n];
    mut k: i64 = 0;
    if[negative] { buf_byte[b, '-' as i64]; };
    if[len > 2 && (byte_at[p, 1] | 32) == 'o' as i64] {
        buf_cstr[b, cstr_at[bi_hex[bi_parse[p, len]]]];
        set k = len;
    };
    limit[k < len][k +%= 1] {
        if[byte_at[p, k] != '_' as i64] {
            buf_byte[b, byte_at[p, k]];
        };
    };
    return imm_text[t, cstr_at[buf_data[b]], buf_len[b]];
}

// a literal (or a fold of literals) of type t
export func gen_literal[n: i64, t: i64] return[i64] {
    if[node_kind[n] == N_INT && (lit_is_wide[node_a[n], node_b[n]] == 1 || (ty_bits[t] > 64 && lit_int_value[node_a[n], node_b[n]] < 0))] {
        // more than an i64 holds
        return gen_exact_literal[n, t, false];
    };
    if[eval_const[n] == 1] {
        return imm[t, sema_const_value[]];
    };
    return imm[t, 0];
}

export func gen_expr[n: i64] return[i64] {
    trap_at[node_src[n], node_pos[n]];
    expr k = node_kind[n];
    expr t = node_ty[n];
    if[k == N_INT || k == N_CHAR || k == N_BYTE || k == N_BOOL] {
        if[ty_is_float[t] == 1] {
            // an integer literal in a float slot: n.0, or as 0x...p+k when a
            // float may not hold every digit
            expr fb = buf_new[32];
            expr v  = lit_int_value[node_a[n], node_b[n]];
            if[lit_is_wide[node_a[n], node_b[n]] == 1 || v < 0 || v >= 9007199254740992] {
                expr top = bi_round[bi_parse[node_a[n], node_b[n]]];
                expr by_ = bi_exp[];
                buf_cstr[fb, cstr_at[bi_hex[bi_from[top]]]];
                buf_cstr[fb, "p+"];
                buf_int[fb, by_];
            } else {
                buf_int[fb, v];
                buf_cstr[fb, ".0"];
            };
            return imm_text[t, cstr_at[buf_data[fb]], buf_len[fb]];
        };
        return gen_literal[n, t];
    };
    if[k == N_FLOAT] {
        expr b     = buf_new[32];
        mut i: i64 = 0;
        limit[i < float_text_len[n]][i +%= 1] {
            if[byte_at[ast_float_text[n], i] != '_' as i64] {
                buf_byte[b, byte_at[ast_float_text[n], i]];
            };
        };
        return imm_text[t, cstr_at[buf_data[b]], buf_len[b]];
    };
    if[k == N_NULL] {
        return imm[t, 0];
    };
    if[k == N_STR] {
        return gen_string[n, t];
    };
    if[k == N_TUPLE && as_ty[t].kind == TY_TUPLE] {
        // (a, b, ...): each member stored at its slot's offset
        expr tl     = slot[t];
        mut ti: i64 = 0;
        mut tm: i64 = as_ty[t].a;
        mut tx: i64 = tuple_elements[n];
        limit[tx != 0 && tm != 0] {
            expr mt = as_ty[tm].a;
            store_payload[ioffset[tl, imm[ty_i64[], tuple_offset[t, ti]]], gen_value_as[tx, mt], mt];
            set ti += 1;
            set tm = as_ty[tm].b;
            set tx = node_next[tx];
        };
        return tl;
    };
    if[k == N_ARRAYLIT] {
        // each element stored in place
        expr al     = slot[t];
        expr aet    = as_ty[t].a;
        mut ai: i64 = 0;
        mut ax: i64 = arraylit_elements[n];
        limit[ax != 0] {
            store_payload[ielem[t, al, imm[ty_i64[], ai]], gen_value_as[ax, aet], aet];
            set ai += 1;
            set ax = node_next[ax];
        };
        return al;
    };
    if[k == N_IDENT] {
        if[node_f[n] == AK_VARIANT] {
            return gen_variant[n, node_e[n], t, 0];
        };
        return gen_ident[n];
    };
    if[k == N_MEMBER] {
        return gen_member[n];
    };
    if[k == N_APPLY] {
        return gen_apply[n];
    };
    if[k == N_UNARY] {
        // a literal expression folds only to its exact value at t;
        // one that overflows is computed, and traps (R010)
        if[is_literal_tree[n] == 1 && ty_is_int[t] == 1 && ty_bits[t] <= 64 && eval_const_exact[n, ty_signed[t], ty_bits[t]] == 1] {
            return imm[t, sema_const_value[]];
        };
        if[unary_operator[n] == T_MINUS && node_kind[unary_operand[n]] == N_INT && ty_is_int[t] == 1 && ty_bits[t] > 64 && ty_signed[t] == 1] {
            // as one value: the least one has no positive counterpart
            return gen_exact_literal[unary_operand[n], t, true];
        };
        return gen_unary[n];
    };
    if[k == N_BINARY] {
        // a literal expression folds only to its exact value at t;
        // one that overflows is computed, and traps (R010)
        if[is_literal_tree[n] == 1 && ty_is_int[t] == 1 && ty_bits[t] <= 64 && eval_const_exact[n, ty_signed[t], ty_bits[t]] == 1] {
            return imm[t, sema_const_value[]];
        };
        return gen_binary[n];
    };
    if[k == N_AS] {
        return gen_as[n];
    };
    if[k == N_ADDR] {
        return gen_addr[addr_operand[n]];
    };
    if[k == N_DEREF] {
        expr p = union_typed_addr[gen_expr[deref_operand[n]], t];
        if[ty_is_agg[t] == 1] {
            return p;
        };
        return iload[t, p];
    };
    if[k == N_CLOSURE] {
        return gen_closure_value[n];
    };
    if[k == N_MATCH] {
        mut w: i64 = t;
        if[as_ty[t].kind == TY_VOID] {
            set w = 0;
        };
        return gen_match[n, w];
    };
    if[k == N_IF] {
        gen_if[n];
        return 0 -% 1;
    };
    if[k == N_TRY] {
        return gen_try[n];
    };
    if[k == N_HANDLE] {
        return gen_handle[n];
    };
    if[k == N_CATCH] {
        return gen_catch[n];
    };
    return imm[ty_i64[], 0];
}

/*
 * the big string literals emitted so far (1 KiB and up): bytes, length and
 * symbol, three words each, kept for the process (code is generated in
 * per-function arenas). A const str is a literal again at each use, so
 * an @embedFile table read as .data and .len was two copies; few literals
 * are this big, so a linear search costs nothing.
 */
mut G_bigstr: i64 = 0;

const BIG_STRING: i64 = 1024;

// the symbol of an emitted big literal with these bytes, or 0
func big_string_sym[p: i64, n: i64] return[i64] {
    if[G_bigstr == 0] {
        return 0;
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_bigstr]][i +%= 3] {
        if[vec_at[G_bigstr, i +% 1] == n && mem_eq[vec_at[G_bigstr, i], n, cstr_at[p], n] == 1] {
            return vec_at[G_bigstr, i +% 2];
        };
    };
    return 0;
}

// a string literal: its bytes in .data; a str is { data, len } in a slot
export func gen_string[n: i64, t: i64] return[i64] {
    expr bytes = buf_new[64];
    decode_string[n, bytes];
    mut lit: i64 = 0;
    expr big     = buf_len[bytes] >= BIG_STRING;
    if[big] {
        set lit = big_string_sym[buf_data[bytes], buf_len[bytes]];
    };
    if[lit == 0] {
        gset_G_nstr[gget_G_nstr[] + (1)];
        expr id = gget_G_nstr[];
        buf_cstr[gget_G_data[], "data @s."];
        buf_cstr[gget_G_data[], gget_G_dpfx[]];
        buf_int[gget_G_data[], id];
        buf_cstr[gget_G_data[], " = { "];
        buf_sigil_bytes[gget_G_data[], buf_data[bytes], buf_len[bytes]];
        buf_cstr[gget_G_data[], "b 0 }\n"];
        expr nb = buf_new[16];
        buf_cstr[nb, "s."];
        buf_cstr[nb, gget_G_dpfx[]];
        buf_int[nb, id];
        set lit = buf_cstr_copy[nb];
        if[big] {
            expr k = fe_keep_begin[];
            if[G_bigstr == 0] {
                set G_bigstr = vec_new[];
            };
            expr kb = buf_new[buf_len[bytes]];
            buf_mem[kb, buf_data[bytes], buf_len[bytes]];
            vec_push[G_bigstr, cstr_at[buf_data[kb]]];
            vec_push[G_bigstr, cstr_at[buf_len[bytes]]];
            vec_push[G_bigstr, cstr_at[buf_cstr_copy[nb]]];
            fe_keep_end[k];
        };
    };
    expr p = iaddr[lit];
    if[as_ty[t].kind == TY_CSTR] {
        return p;
    };
    expr s = slot[ty_str[]];
    istore[ty_rawptr[], p, ifield[ty_str[], s, 0]];
    istore[ty_i64[], imm[ty_i64[], buf_len[bytes]], ifield[ty_str[], s, 1]];
    return s;
}

// the bytes of a string literal, escapes decoded (book 4.5)
export func decode_string[n: i64, out: i64] {
    expr p        = str_token[n];
    expr len      = str_token_len[n];
    mut raw_: i64 = 0;
    mut i: i64    = 1;
    mut end: i64  = len -% 1;
    if[byte_of[p] == 'r' as i64] {
        set raw_ = 1;
        set i    = 2;
    };
    // """...""": the opening quotes start at i - 1 (i is past the first)
    if[len -% i >= 5 && byte_at[p, i -% 1] == '"' as i64 && byte_of[p +% i] == '"' as i64 && byte_of[p +% i +% 1] == '"' as i64] {
        set i += 2;
        set end = len -% 3;
    };
    limit[i < end] {
        expr c = byte_at[p, i];
        if[raw_ == 0 && c == 92 && i +% 1 < end] {
            expr x = byte_of[p +% i +% 1];
            if[x == 110] {
                buf_byte[out, 10];
            } elif[x == 116] {
                buf_byte[out, 9];
            } elif[x == 114] {
                buf_byte[out, 13];
            } elif[x == 48] {
                buf_byte[out, 0];
            } elif[x == 120 && i +% 3 < end] {
                buf_byte[
                    out,
                    hex_val[byte_of[p +% i +% 2]] *% 16 +% hex_val[byte_of[p +% i +% 3]],
                ];
                set i += 2;
            } else {
                buf_byte[out, x];
            };
            set i += 2;
        } elif[raw_ == 1 && c == 34 && i +% 1 < end && byte_of[p +% i +% 1] == '"' as i64] {
            buf_byte[out, 34];
            set i += 2;
        } else {
            buf_byte[out, c];
            set i += 1;
        };
    };
}

export func gen_ident[n: i64] return[i64] {
    @unsafe {
        expr s = node_binding[n];
        expr t = node_ty[n];
        if[!sym_some[s]] {
            return imm[ty_i64[], 0];
        };
        expr sk = deref[bitcast[sym_h[s], rawptr], i64];
        if[sk == SK_CONST] {
            if[s.known == 1] {
                return imm[t, s.value];
            };
            // a non-integer constant: its initializer
            return gen_value_as[node_d[s.decl], t];
        };
        if[(s.flags & SF_CAPTURE) != 0] {
            expr ca = capture_addr[s];
            if[ty_is_agg[t] == 1] {
                return ca;
            };
            return iload[t, ca];
        };
        if[sk == SK_LOCAL || sk == SK_PARAM] {
            expr sl = sym_slot[s];
            if[ty_is_agg[t] == 1] {
                return sl;
            };
            return iload[t, sl];
        };
        if[sk == SK_GLOBAL] {
            expr a = iaddr[global_sym[s]];
            if[ty_is_agg[t] == 1] {
                return a;
            };
            return iload[t, a];
        };
        if[sk == SK_FUNC] {
            return iaddr[func_sym[s.decl, 0]];
        };
        return imm[ty_i64[], 0];
    };
}

// the address of a place
export func gen_addr[n: i64] return[i64] {
    expr k = node_kind[n];
    if[k == N_IDENT && node_e[n] != 0 && node_binding[n].kind == SK_CONST] {
        // a constant has no storage: its value, materialized in a slot
        expr ct = node_ty[n];
        expr cv = gen_ident[n];
        if[ty_is_agg[ct] == 1] {
            return cv;
        };
        expr csl = slot[ct];
        istore[ct, cv, csl];
        return csl;
    };
    if[k == N_IDENT] {
        expr s = node_binding[n];
        if[s.kind == SK_GLOBAL] {
            return iaddr[global_sym[s]];
        };
        if[(s.flags & SF_CAPTURE) != 0] {
            return capture_addr[s];
        };
        return sym_slot[s];
    };
    if[k == N_MEMBER && node_f[n] == AK_LEN] {
        // .len has no storage: materialize its value in a slot, as an
        // rvalue, so taking its address (an any box, for one) reads it
        expr lt  = node_ty[n];
        expr lv  = gen_expr[n];
        expr lsl = slot[lt];
        istore[lt, lv, lsl];
        return lsl;
    };
    if[k == N_MEMBER && node_f[n] == AK_MODREF] {
        expr ms = node_binding[n];
        if[ms.kind == SK_CONST] {
            // another module's constant: no storage either, so it is
            // materialized in a slot like a local constant
            expr mt = node_ty[n];
            expr mv = gen_expr[n];
            if[ty_is_agg[mt] == 1] {
                return mv;
            };
            expr msl = slot[mt];
            istore[mt, mv, msl];
            return msl;
        };
        return iaddr[global_sym[ms]];
    };
    if[k == N_MEMBER] {
        return gen_field_addr[n];
    };
    if[k == N_APPLY && node_f[n] == AK_INDEX] {
        return gen_index_addr[n];
    };
    if[k == N_DEREF] {
        return union_typed_addr[gen_expr[deref_operand[n]], node_ty[n]];
    };
    // an rvalue (a call, a computed aggregate): materialize it in a slot
    expr t = node_ty[n];
    expr v = gen_expr[n];
    if[ty_is_agg[t] == 1] {
        return v;
    };
    expr sl = slot[t];
    istore[t, v, sl];
    return sl;
}

// the address of the object an inst.field expression names
export func gen_field_base[n: i64] return[i64] {
    expr obj = member_object[n];
    expr ot  = node_ty[obj];
    if[as_ty[ot].kind == TY_PTR] {
        return gen_expr[obj];
    };
    return gen_addr[obj];
}

// the address of inst.field
export func gen_field_addr[n: i64] return[i64] {
    expr f = node_binding[n];
    if[!sym_some[f]] {
        // str.data: field 0 of the fat pointer
        return ifield[ty_str[], gen_expr[member_object[n]], 0];
    };
    expr obj        = member_object[n];
    expr ot         = node_ty[obj];
    mut base_a: i64 = 0;
    mut st: i64     = ot;
    if[as_ty[ot].kind == TY_PTR] {
        set base_a = gen_expr[obj];
        set st     = as_ty[ot].a;
    } else {
        set base_a = gen_addr[obj];
    };
    return ifield[st, base_a, f.aux];
}

export func gen_member[n: i64] return[i64] {
    @unsafe {
        expr ak = node_f[n];
        expr t  = node_ty[n];
        if[ak == AK_VARIANT] {
            return gen_variant[n, node_e[n], t, 0];
        };
        if[ak == AK_TAG] {
            return union_tag[gen_expr[member_object[n]], node_ty[node_a[n]]];
        };
        if[ak == AK_FIELD] {
            expr f = node_binding[n];
            if[sym_some[f] && is_bitfield_store[f.owner] == 1] {
                // a bitfield: extract its bits instead of loading a byte
                return gen_bitfield_field[n];
            };
            expr a = gen_field_addr[n];
            if[ty_is_agg[t] == 1] {
                return a;
            };
            return iload[t, a];
        };
        if[ak == AK_CONSTREF] {
            expr s = node_binding[n];
            if[s.known == 1] {
                return imm[t, s.value];
            };
            return gen_value_as[node_d[s.decl], t];
        };
        if[ak == AK_LEN] {
            expr obj = member_object[n];
            expr ot  = node_ty[obj];
            if[as_ty[ot].kind == TY_ARRAY] {
                return imm[t, as_ty[ot].b];
            };
            expr sa = gen_expr[obj];
            return iload[ty_i64[], ifield[ty_str[], sa, 1]];
        };
        if[ak == AK_FUNCREF] {
            expr s = node_binding[n];
            return iaddr[func_sym[s.decl, s.owner]];
        };
        if[ak == AK_MODREF] {
            // module.member: the member's value, as an identifier would give it
            expr ms = node_binding[n];
            expr mk = deref[bitcast[sym_h[ms], rawptr], i64];
            if[mk == SK_CONST] {
                if[ms.known == 1] {
                    return imm[t, ms.value];
                };
                return gen_value_as[node_d[ms.decl], t];
            };
            if[mk == SK_GLOBAL] {
                expr ga = iaddr[global_sym[ms]];
                if[ty_is_agg[t] == 1] {
                    return ga;
                };
                return iload[t, ga];
            };
            if[mk == SK_FUNC] {
                return iaddr[func_sym[ms.decl, 0]];
            };
        };
        return imm[ty_i64[], 0];
    };
}

// the address of a[i], bounds-checked against an array's length or a
// str's len (R001); a pointer is indexed without a check
export func gen_index_addr[n: i64] return[i64] {
    @unsafe {
        expr base_n = apply_callee[n];
        expr bt     = node_ty[base_n];
        expr idx_n  = apply_args[n];
        if[as_ty[bt].kind == TY_TUPLE] {
            // t[i]: the slot's constant offset (checked by sema)
            // take the index first: materializing a constant base folds too
            eval_const[idx_n];
            expr ti    = sema_const_value[];
            expr toff  = tuple_offset[bt, ti];
            expr mt    = tuple_member_type[bt, ti];
            expr tbase = gen_addr[base_n];
            return union_typed_addr[ioffset[tbase, imm[ty_i64[], toff]], mt];
        };
        expr it     = node_ty[idx_n];
        expr iv0    = gen_expr[idx_n];
        mut iv: i64 = iv0;
        if[as_ty[it].kind == TY_INT && as_ty[it].a != 64] {
            if[as_ty[it].a > 64] {
                set iv = iconv["trunc", it, iv0, ty_i64[]];
            } elif[as_ty[it].b == 1] {
                set iv = iconv["sext", it, iv0, ty_i64[]];
            } else {
                set iv = iconv["zext", it, iv0, ty_i64[]];
            };
        };
        expr bk           = deref[bitcast[bt, rawptr], i64];
        mut want_chk: i64 = 1;
        if[(node_flags[n] & F_NOCHECK) != 0 || opt_on[OPT_NO_BOUNDS] == 1 || (gget_G_curfn[] != 0 && (node_flags[gget_G_curfn[]] & F_UNCHECKED) != 0)] {
            // proven, #[unchecked], or -C bounds-check=off (book 27.5.1)
            set want_chk = 0;
        };
        if[bk == TY_ARRAY && eval_const[idx_n] == 1 && sema_const_value[] >= 0 && sema_const_value[] < as_ty[bt].b] {
            set want_chk = 0;
        };
        if[bk == TY_ARRAY] {
            expr base_a = gen_addr[base_n];
            if[want_chk == 1] {
                // Keep dynamic bounds checks in canonical compare/branch form.
                // The Sigil range pass can prove these safe from loop and edge
                // facts, while preserving checks whose bounds remain unknown.
                expr alen = imm[ty_i64[], as_ty[bt].b];
                expr bad  = i2["cuge", ty_i64[], iv, alen];
                check_trap_vals[bad, 1, iv, alen];
            };
            return ielem[bt, base_a, iv];
        };
        if[bk == TY_STR || bk == TY_SLICE] {
            expr sa  = gen_expr[base_n];
            expr len = iload[ty_i64[], ifield[ty_str[], sa, 1]];
            if[want_chk == 1] {
                expr bad = i2["cuge", ty_i64[], iv, len];
                check_trap_vals[bad, 1, iv, len];
            };
            expr data = iload[ty_rawptr[], ifield[ty_str[], sa, 0]];
            if[bk == TY_SLICE] {
                expr et  = as_ty[bt].a;
                expr esz = ty_size[et];
                expr ep  = ioffset[data, i2["mul", ty_i64[], iv, imm[ty_i64[], esz]]];
                return union_typed_addr[ep, et];
            };
            return ioffset[data, iv];
        };
        // ptr[T] / cstr: base + i * sizeof(T)
        expr p       = gen_expr[base_n];
        mut esz: i64 = 1;
        if[bk == TY_PTR] {
            set esz = ty_size[as_ty[bt].a];
        };
        expr bytes = i2["mul", ty_i64[], iv, imm[ty_i64[], esz]];
        expr ep    = ioffset[p, bytes];
        if[bk == TY_PTR] {
            return union_typed_addr[ep, as_ty[bt].a];
        };
        return ep;
    };
}

// Store[field = v, ...]: a zeroed slot (field defaults applied), then the
// entries left to right (book 14.3.1)
export func gen_instance[n: i64] return[i64] {
    expr t  = node_ty[n];
    expr sl = slot[t];
    gen_zero[sl, t];
    mut a: i64 = apply_args[n];
    limit[a != 0] {
        expr f = node_binding[a];
        if[sym_some[f]] {
            expr ft = ty_h[f.ty];
            if[is_bitfield_store[as_ty[t].c] == 1] {
                // the field is a bit range of the backing integer
                if[node_d[a] == T_EQ] {
                    bf_set_addr[sl, t, f, gen_value_as[node_c[a], ft]];
                } else {
                    expr cur = bf_get_addr[sl, t, f];
                    expr v   = gen_value_as[node_c[a], ft];
                    bf_set_addr[sl, t, f, gen_arith[node_d[a] -% T_ASSIGN_OFS, ft, cur, v]];
                };
            } else {
                expr fa = ifield[t, sl, f.aux];
                if[node_d[a] == T_EQ] {
                    gen_init[fa, ft, node_c[a]];
                } else {
                    expr v   = gen_value_as[node_c[a], ft];
                    expr cur = iload[ft, fa];
                    istore[ft, gen_arith[node_d[a] -% T_ASSIGN_OFS, ft, cur, v], fa];
                };
            };
        };
        set a = node_next[a];
    };
    // invariants hold for the new instance (book 17.6)
    expr sd = as_ty[t].c;
    if[as_ty[t].kind == TY_STORE && sd != 0] {
        mut im: i64 = node_c[sd];
        limit[im != 0] {
            if[node_kind[im] == N_OPDECL && range_is[node_a[im], node_b[im], "__inv"] == 1] {
                ln[];
                e["call void @"];
                e[cstr_at[func_sym[im, sd]]];
                e["("];
                e[param_sig[t]];
                e[" "];
                ev[sl];
                e[")\n"];
            };
            set im = node_next[im];
        };
    };
    return sl;
}

export func gen_unary[n: i64] return[i64] {
    expr o = unary_operator[n];
    expr t = node_ty[n];
    if[node_f[n] == 20] {
        // simd / mask (features/simd)
        return gen_simd_unary[n];
    };
    if[node_f[n] == 7] {
        // -z for complex: both parts
        expr zv   = gen_expr[unary_operand[n]];
        expr zs   = slot[t];
        expr f64t = ty_f64[];
        istore[f64t, i1["neg", f64t, iload[f64t, ifield[t, zv, 0]]], ifield[t, zs, 0]];
        istore[f64t, i1["neg", f64t, iload[f64t, ifield[t, zv, 1]]], ifield[t, zs, 1]];
        return zs;
    };
    expr v = gen_value_as[unary_operand[n], t];
    if[o == T_BANG] {
        return i2["xor", t, v, imm[t, 1]];
    };
    if[o == T_TILDE] {
        return i1["not", t, v];
    };
    if[ty_is_float[t] == 1] {
        return i1["neg", t, v];
    };
    if[o == T_MINUSW] {
        return i1["neg", t, v];
    };
    // checked negation (R010): signed MIN, or any nonzero unsigned value
    expr r = i1["neg", t, v];
    if[ty_signed[t] == 1] {
        expr x   = i2["and", t, v, r];
        expr bad = i2["cslt", t, x, imm[t, 0]];
        check_trap[bad, "__sigma_panic_overflow"];
    } else {
        expr bad = i2["cne", t, v, imm[t, 0]];
        check_trap[bad, "__sigma_panic_overflow"];
    };
    return r;
}

/*
 * the high 64 bits of the product of two 64-bit values (the unsigned high
 * half): one native umulh / mulhu / mulq on every target. sigil lowers
 * arithmetic wider than 64 bits to limb helpers (__sigil_w_mul) that run
 * through memory and calls, so the checked multiply stays at 64 bits here.
 */
export func mul_hi64[t: i64, a: i64, b: i64] return[i64] {
    return i2["umulh", t, a, b];
}

/*
 * integer / and % (book 6.3): a zero divisor traps R009 and the signed
 * MIN / -1 (or MIN % -1), whose quotient does not fit, traps R010, on
 * every target. Hardware disagrees on both (amd64 faults, arm64 and rv64
 * give 0 or MIN), so the result never depends on it. sigil's range
 * analysis removes a check its intervals prove can never fire.
 */
func div_checks[t: i64, sg: i64, a: i64, b: i64] {
    if[as_ty[t].kind != TY_INT || ty_bits[t] > 64] {
        return;
    };
    expr z = imm[ty_i64[], 0];
    check_trap_vals[i2["ceq", t, b, imm[t, 0]], 9, z, z];
    if[sg == 1] {
        expr half = 1 << (ty_bits[t] -% 2);
        expr mn   = (0 -% half) -% half;
        // as two compares: a constant divisor other than -1 folds
        // b == -1 to false, and the check with it
        expr bad = i2[
            "and",
            ty_bool[],
            i2["ceq", t, a, imm[t, mn]],
            i2["ceq", t, b, imm[t, 0 -% 1]],
        ];
        check_trap[bad, "__sigma_panic_overflow"];
    };
}

// a binary arithmetic/bitwise operation at type t on handles a, b
export func gen_arith[o: i64, t: i64, a: i64, b: i64] return[i64] {
    expr fl = ty_is_float[t];
    expr sg = ty_signed[t];
    if[o == T_PLUSW] { return i2["add", t, a, b]; };
    if[o == T_MINUSW] { return i2["sub", t, a, b]; };
    if[o == T_STARW] { return i2["mul", t, a, b]; };
    if[(o == T_SLASH || o == T_PERCENT) && fl == 0] {
        div_checks[t, sg, a, b];
    };
    if[o == T_SLASH] {
        if[fl == 0 && sg == 0] {
            return i2["udiv", t, a, b];
        };
        return i2["div", t, a, b];
    };
    if[o == T_PERCENT] {
        if[sg == 0] {
            return i2["urem", t, a, b];
        };
        return i2["rem", t, a, b];
    };
    if[o == T_AMP] { return i2["and", t, a, b]; };
    if[o == T_PIPE] { return i2["or", t, a, b]; };
    if[o == T_XOR] { return i2["xor", t, a, b]; };
    if[o == T_SHL] { return i2["shl", t, a, b]; };
    if[o == T_SHR] {
        if[sg == 1] {
            return i2["sar", t, a, b];
        };
        return i2["shr", t, a, b];
    };
    if[o == T_ROTL || o == T_ROTR] {
        expr w  = imm[t, ty_bits[t]];
        expr nb = i2["sub", t, w, b];
        if[o == T_ROTL] {
            return i2["or", t, i2["shl", t, a, b], i2["shr", t, a, nb]];
        };
        return i2["or", t, i2["shr", t, a, b], i2["shl", t, a, nb]];
    };
    if[o == T_CARET] {
        if[fl == 1] {
            // float ^ integer (the checker refuses a float exponent;
            // the exponent reached here converted to t): square and
            // multiply in f64. It was a multiply, so 2.0 ^ 3.0 gave 6.0
            expr wide   = ty_bits[t] < 64;
            mut fb: i64 = a;
            if[wide] {
                set fb = iconv["fext", t, a, ty_f64[]];
            };
            expr ie = iconv["fptosi", t, b, ty_i64[]];
            expr fr = tmp[];
            ln[];
            ev[fr];
            e[" = call f64 @__sigma_powi_f64(f64 "];
            ev[fb];
            e[", i64 "];
            ev[ie];
            e[")\n"];
            if[wide] {
                return iconv["ftrunc", ty_f64[], fr, t];
            };
            return fr;
        };
        expr a64 = widen_i64[a, t];
        expr b64 = widen_i64[b, t];
        // checked like * (book 6.3: R010): a 64-bit overflow, then
        // whether the power fits a narrower type
        expr ov = tmp[];
        ln[];
        ev[ov];
        if[sg == 1] {
            e[" = call i64 @__sigma_pow_ovf_s(i64 "];
        } else {
            e[" = call i64 @__sigma_pow_ovf_u(i64 "];
        };
        ev[a64];
        e[", i64 "];
        ev[b64];
        e[")\n"];
        check_trap[i2["cne", ty_i64[], ov, imm[ty_i64[], 0]], "__sigma_panic_overflow"];
        expr r = tmp[];
        ln[];
        ev[r];
        e[" = call i64 @__sigma_pow_i64(i64 "];
        ev[a64];
        e[", i64 "];
        ev[b64];
        e[")\n"];
        if[as_ty[t].kind == TY_INT && as_ty[t].a < 64] {
            expr nr       = iconv["trunc", ty_i64[], r, t];
            mut ext: cstr = "zext";
            if[sg == 1] {
                set ext = "sext";
            };
            check_trap[
                i2["cne", ty_i64[], iconv[ext, t, nr, ty_i64[]], r],
                "__sigma_panic_overflow",
            ];
            return nr;
        };
        return r;
    };
    if[fl == 1] {
        if[o == T_PLUS || o == T_PLUSS] { return i2["add", t, a, b]; };
        if[o == T_MINUS || o == T_MINUSS] { return i2["sub", t, a, b]; };
        return i2["mul", t, a, b];
    };
    // checked integer arithmetic (book 6.3: R010)
    if[o == T_PLUS || o == T_PLUSS] {
        expr r = i2["add", t, a, b];
        if[sg == 1] {
            expr x = i2["and", t, i2["xor", t, a, r], i2["xor", t, b, r]];
            check_trap[i2["cslt", t, x, imm[t, 0]], "__sigma_panic_overflow"];
        } else {
            check_trap[i2["cult", t, r, a], "__sigma_panic_overflow"];
        };
        return r;
    };
    if[o == T_MINUS || o == T_MINUSS] {
        expr r = i2["sub", t, a, b];
        if[sg == 1] {
            expr x = i2["and", t, i2["xor", t, a, b], i2["xor", t, a, r]];
            check_trap[i2["cslt", t, x, imm[t, 0]], "__sigma_panic_overflow"];
        } else {
            check_trap[i2["cult", t, a, b], "__sigma_panic_overflow"];
        };
        return r;
    };
    // checked multiply
    mut r: i64 = i2["mul", t, a, b];
    if[as_ty[t].kind == TY_INT && as_ty[t].a == 64] {
        if[sg == 1] {
            // the product fits exactly when the signed high half is the
            // sign extension of the truncated product
            expr shi = i2["smulh", t, a, b];
            expr sr  = i2["sar", t, r, imm[t, 63]];
            check_trap[i2["cne", t, shi, sr], "__sigma_panic_overflow"];
        } else {
            expr hi = mul_hi64[t, a, b];
            check_trap[i2["cne", t, hi, imm[t, 0]], "__sigma_panic_overflow"];
        };
        return r;
    };
    // narrower widths: in twice the width, then the product must fit
    expr wt      = ty_int[ty_bits[t] *% 2, sg];
    mut ext: i64 = cstr_addr["zext"];
    if[sg == 1] {
        set ext = cstr_addr["sext"];
    };
    expr wa   = iconv[cstr_at[ext], t, a, wt];
    expr wb   = iconv[cstr_at[ext], t, b, wt];
    expr wm   = i2["mul", wt, wa, wb];
    set r     = iconv["trunc", wt, wm, t];
    expr back = iconv[cstr_at[ext], t, r, wt];
    check_trap[i2["cne", wt, back, wm], "__sigma_panic_overflow"];
    return r;
}

export func cmp_name[o: i64, t: i64] return[cstr] {
    @unsafe {
        if[o == T_EQEQ] { return "ceq"; };
        if[o == T_NE] { return "cne"; };
        mut uns: i64 = 0;
        expr k       = deref[bitcast[t, rawptr], i64];
        if[(k == TY_INT && as_ty[t].b == 0) || k == TY_CHAR || k == TY_BOOL || k == TY_PTR || k == TY_RAWPTR] {
            set uns = 1;
        };
        if[o == T_LT] {
            if[uns == 1] { return "cult"; };
            return "cslt";
        };
        if[o == T_LE] {
            if[uns == 1] { return "cule"; };
            return "csle";
        };
        if[o == T_GT] {
            if[uns == 1] { return "cugt"; };
            return "csgt";
        };
        if[uns == 1] { return "cuge"; };
        return "csge";
    };
}

export func gen_binary[n: i64] return[i64] {
    expr o = binary_operator[n];
    expr t = node_ty[n];
    expr l = binary_lhs[n];
    expr r = binary_rhs[n];
    if[node_f[n] == 7] {
        return gen_complex_binary[n];
    };
    if[node_f[n] != 0 && as_ty[t].kind == TY_ARRAY] {
        return gen_math_binary[n];
    };
    if[o == T_ANDAND || o == T_OROR] {
        // short-circuit through a bool slot
        expr sl = slot[ty_bool[]];
        expr lv = gen_expr[l];
        istore[ty_bool[], lv, sl];
        expr lr = label[];
        expr lx = label[];
        if[o == T_ANDAND] {
            jnz[lv, lr, lx];
        } else {
            jnz[lv, lx, lr];
        };
        place_label[lr];
        expr rv = gen_expr[r];
        istore[ty_bool[], rv, sl];
        jmp[lx];
        place_label[lx];
        return iload[ty_bool[], sl];
    };
    if[o == KW_XOR || o == KW_NOR] {
        expr lv = gen_expr[l];
        expr rv = gen_expr[r];
        if[o == KW_XOR] {
            return i2["xor", ty_bool[], lv, rv];
        };
        return i2["xor", ty_bool[], i2["or", ty_bool[], lv, rv], imm[ty_bool[], 1]];
    };
    if[is_compare_op[o] == 1] {
        if[(node_flags[n] & F_RAW) != 0] {
            // a chain a < b < c = (a < b) && (b < c), b evaluated once
            expr ct = node_e[l];
            expr a  = gen_value_as[node_b[l], ct];
            expr b  = gen_value_as[node_c[l], ct];
            expr c1 = i2[cmp_name[node_a[l], ct], ct, a, b];
            expr c  = gen_value_as[r, ct];
            expr c2 = i2[cmp_name[o, ct], ct, b, c];
            return i2["and", ty_bool[], c1, c2];
        };
        expr ct = node_e[n];
        if[as_ty[ct].kind == TY_UNION] {
            // a payload-free enum or errset: compare the variants' tags
            expr ut = union_tag_type[ct];
            expr ta = union_tag[gen_expr[l], ct];
            expr tb = union_tag[gen_expr[r], ct];
            return i2[cmp_name[o, ut], ut, ta, tb];
        };
        expr a = gen_value_as[l, ct];
        expr b = gen_value_as[r, ct];
        if[as_ty[ct].kind == TY_STR && (o == T_EQEQ || o == T_NE)] {
            expr se = gen_str_eq[a, b];
            if[o == T_NE] {
                return i2["xor", ty_bool[], se, imm[ty_bool[], 1]];
            };
            return se;
        };
        if[as_ty[ct].kind == TY_STR] {
            // lexicographic by bytes (book 6.5): memcmp's sign against 0
            return i2[cmp_name[o, ty_i64[]], ty_i64[], gen_str_cmp[a, b], imm[ty_i64[], 0]];
        };
        return i2[cmp_name[o, ct], ct, a, b];
    };
    expr a = gen_value_as[l, t];
    expr b = gen_value_as[r, t];
    return gen_arith[o, t, a, b];
}

// x as T (book 7.x): checked narrowing (R013) unless as[truncate, T]
export func gen_as[n: i64] return[i64] {
    @unsafe {
        if[as_ty[node_ty[node_a[n]]].kind == TY_CLOSURE] {
            // zero-capture closure -> its code pointer
            expr cv0 = gen_expr[as_operand[n]];
            return iload[ty_rawptr[], ifield[ty_closure_any[], cv0, 0]];
        };
        if[node_f[n] == AK_ANYAS] {
            // any as T: R003 unless the carried id is T's (book 3.3.10)
            expr anv = gen_expr[as_operand[n]];
            expr aid = iload[ty_i64[], ifield[ty_any[], anv, 0]];
            check_trap[i2["cne", ty_i64[], aid, imm[ty_i64[], ty_any_id[node_e[n]]]], "__panic_union"];
            return payload_value[iload[ty_rawptr[], ifield[ty_any[], anv, 1]], node_e[n]];
        };
        if[node_f[n] == AK_VARIANT && node_variant[n] != 0] {
            // u as T: R003 unless the tag is T (book 12.6)
            expr uv = gen_expr[as_operand[n]];
            expr ut = node_ty[node_a[n]];
            expr av = node_variant[n];
            if[opt_on[OPT_UNSAFE_UNION] == 0] {
                // (-C unsafe-union-cast drops the check, book 5.15)
                expr tt  = union_tag_type[ut];
                expr bad = i2["cne", tt, union_tag[uv, ut], imm[tt, as_variant[av].discriminant]];
                check_trap[bad, "__panic_union"];
            };
            return payload_value[union_payload_ptr[uv, ut], as_variant[av].payload];
        };
        expr target = node_e[n];
        expr src_n  = as_operand[n];
        expr st     = node_ty[src_n];
        expr v      = gen_expr[src_n];
        if[st != target && as_ty[st].kind == TY_ARRAY && as_ty[target].kind == TY_ARRAY && cstr_eq[cstr_addr[ty_sig[st]], ty_sig[target]] == 0] {
            // arrays of one size and scalar but another shape (array[f32, 16]
            // as array[simd[f32, 8], 2]): the same bytes, re-typed address
            return union_typed_addr[v, target];
        };
        if[st == target || (as_ty[st].kind == TY_SLICE && as_ty[target].kind == TY_STR) || (as_ty[st].kind == TY_STR && as_ty[target].kind == TY_SLICE) || (as_ty[st].kind == TY_ARRAY && as_ty[target].kind == TY_ARRAY)] {
            return v;
        };
        expr sk       = deref[bitcast[st, rawptr], i64];
        expr dk       = deref[bitcast[target, rawptr], i64];
        expr trunc_ok = (node_flags[n] & F_ERR);
        if[(sk == TY_INT || sk == TY_CHAR || sk == TY_BOOL) && (dk == TY_INT || dk == TY_CHAR)] {
            expr sb     = int_view_bits[st];
            expr db     = int_view_bits[target];
            mut ss: i64 = ty_signed[st];
            if[sk == TY_CHAR || sk == TY_BOOL] {
                set ss = 0;
            };
            expr ds      = ty_signed[target];
            expr checked = trunc_ok == 0 && cast_fits[src_n, target] == 0;
            if[checked && ss != ds && (db == sb || (db > sb && ss == 1))] {
                check_sign_change[st, v, target];
            };
            if[db >= sb && (ss == ds || db > sb || ss == 0)] {
                if[db == sb && sk == dk] {
                    return iconv["bitcast", st, v, target];
                };
                if[db == sb] {
                    return iconv["bitcast", st, v, target];
                };
                if[ss == 1] {
                    return iconv["sext", st, v, target];
                };
                return iconv["zext", st, v, target];
            };
            if[checked && sb <= 64 && db < sb] {
                // range check in the source's terms (R013)
                mut lo: i64 = 0;
                mut hi: i64 = 0;
                if[ds == 1] {
                    // an unsigned source is compared unsigned, where a
                    // negative bound would be above every value that fits
                    if[ss == 1] {
                        set lo = 0 -% (1 << (db -% 1));
                    };
                    set hi = (1 << (db -% 1)) -% 1;
                } else {
                    set hi = (1 << db) -% 1;
                };
                mut cv: i64 = v;
                if[sk == TY_BOOL] {
                    set cv = iconv["zext", st, v, ty_i64[]];
                };
                ln[];
                e["chk range "];
                if[sk == TY_BOOL] {
                    e["i64"];
                } else {
                    ety[st];
                };
                e[" "];
                ev[cv];
                e[", i64 "];
                ei[lo];
                e[", i64 "];
                ei[hi];
                nl[];
            };
            if[db == sb] {
                return iconv["bitcast", st, v, target];
            };
            if[checked && sb > 64] {
                check_wide_range[st, v, target];
            };
            return iconv["trunc", st, v, target];
        };
        if[ty_is_int[st] == 1 && ty_is_float[target] == 1] {
            if[ty_signed[st] == 1] {
                return iconv["sitofp", st, v, target];
            };
            return iconv["uitofp", st, v, target];
        };
        if[ty_is_float[st] == 1 && ty_is_int[target] == 1] {
            if[ty_signed[target] == 1] {
                return iconv["fptosi", st, v, target];
            };
            return iconv["fptoui", st, v, target];
        };
        if[sk == TY_F32 && dk == TY_F64] {
            return iconv["fext", st, v, target];
        };
        if[sk == TY_F64 && dk == TY_F32] {
            return iconv["ftrunc", st, v, target];
        };
        if[(sk == TY_PTR || sk == TY_RAWPTR || sk == TY_CSTR) && (dk == TY_PTR || dk == TY_RAWPTR || dk == TY_CSTR)] {
            // Explicit pointer `as` conversions are sigIL bitcasts.
            return iconv["bitcast", st, v, target];
        };
        return v;
    };
}

export func gen_memcpy[dst: i64, src: i64, n: i64] {
    expr byte_dst = tmp[];
    expr byte_src = tmp[];
    ln[];
    ev[byte_dst];
    e[" = bitcast ptr(void) "];
    ev[dst];
    e[" to ptr(u8)\n"];
    ln[];
    ev[byte_src];
    e[" = bitcast ptr(void) "];
    ev[src];
    e[" to ptr(u8)\n"];
    ln[];
    e["call void @__sigma_memcpy(ptr(u8) "];
    ev[byte_dst];
    e[", ptr(u8) "];
    ev[byte_src];
    e[", i64 "];
    ei[n];
    e[")\n"];
}

// an index/bound value as i64
export func gen_i64[v: i64] return[i64] {
    expr it = node_ty[v];
    expr h  = gen_expr[v];
    if[as_ty[it].kind == TY_INT && as_ty[it].a != 64] {
        if[as_ty[it].a > 64] {
            return iconv["trunc", it, h, ty_i64[]];
        };
        if[as_ty[it].b == 1] {
            return iconv["sext", it, h, ty_i64[]];
        };
        return iconv["zext", it, h, ty_i64[]];
    };
    return h;
}

// x[a..b]: { data + a * size, b - a + 1 }; a defaults to 0 and b to
// len - 1. A bad range traps R001: a > b + 1 or b + 1 > len.
export func gen_slicing[n: i64] return[i64] {
    @unsafe {
        expr base_n   = apply_callee[n];
        expr r        = apply_args[n];
        expr bt       = node_ty[base_n];
        expr bk       = deref[bitcast[bt, rawptr], i64];
        expr bh       = gen_expr[base_n];
        mut data: i64 = 0;
        mut len: i64  = 0;
        mut esz: i64  = 1;
        if[bk == TY_ARRAY] {
            set data = bh;
            set len  = imm[ty_i64[], as_ty[bt].b];
            set esz  = ty_size[as_ty[bt].a];
        } else {
            set data = iload[ty_rawptr[], ifield[ty_str[], bh, 0]];
            set len  = iload[ty_i64[], ifield[ty_str[], bh, 1]];
            if[bk == TY_SLICE] {
                set esz = ty_size[as_ty[bt].a];
            };
        };
        mut lo: i64 = imm[ty_i64[], 0];
        if[node_a[r] != 0] {
            set lo = gen_i64[node_a[r]];
        };
        // end: one past the last element
        mut end: i64 = len;
        if[node_b[r] != 0 && (node_flags[r] & F_UNTIL) != 0] {
            set end = gen_i64[node_b[r]];
        } elif[node_b[r] != 0] {
            set end = i2["add", ty_i64[], gen_i64[node_b[r]], imm[ty_i64[], 1]];
        };
        check_trap_vals[i2["cugt", ty_i64[], end, len], 1, end, len];
        check_trap_vals[i2["cugt", ty_i64[], lo, end], 1, lo, end];
        expr sv = slot[ty_str[]];
        expr nd = ioffset[data, i2["mul", ty_i64[], lo, imm[ty_i64[], esz]]];
        istore[ty_rawptr[], nd, ifield[ty_str[], sv, 0]];
        istore[ty_i64[], i2["sub", ty_i64[], end, lo], ifield[ty_str[], sv, 1]];
        return sv;
    };
}

// { type_id, addr } for a value of type t stored at `at`
export func make_any[at: i64, t: i64] return[i64] {
    expr sl = slot[ty_any[]];
    istore[ty_i64[], imm[ty_i64[], ty_any_id[t]], ifield[ty_any[], sl, 0]];
    istore[ty_rawptr[], at, ifield[ty_any[], sl, 1]];
    return sl;
}
