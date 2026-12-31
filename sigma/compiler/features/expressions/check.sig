/*
 * features/expressions/check — typing of expressions.
 *
 * Identifiers, members, unary and binary operators (checked arithmetic), `as`
 * conversions, store instances and array literals, slicing; literal values and
 * whether they fit; and the namespace paths (`a::b`) an expression may name.
 */

use[
    AK_ANYAS,
    AK_CLOG,
    AK_CODE,
    AK_CONSTREF,
    AK_FIELD,
    AK_FUNCREF,
    AK_INSERT,
    AK_INSTANCE,
    AK_LEN,
    AK_MODREF,
    AK_OPCALL,
    AK_PERFORM,
    AK_SLICE,
    AK_TAG,
    AK_VARIANT,
    F_COMPTIME,
    F_CSTR,
    F_ERR,
    F_PATH,
    F_QUOTE,
    F_RAW,
    F_UNTIL,
    NODE_SIZE,
    SF_GENERIC,
    SF_MUT,
    SK_CONST,
    SK_FIELD,
    SK_FUNC,
    SK_GLOBAL,
    SK_LOCAL,
    SK_NS,
    SK_OP,
    SK_PARAM,
    SK_STORE,
    SK_TYPE,
    SK_VARIANT,
    TN_BOOL,
    TN_CHAR,
    TN_CSTR,
    TN_FLIT,
    TN_I64,
    TN_NS,
    TN_NULL,
    TN_RAWPTR,
    TN_STR,
    TN_TYPE,
    TN_U64,
    TN_U8,
    TN_ULIT,
    TY_ANY,
    TY_ARRAY,
    TY_BOOL,
    TY_CHAR,
    TY_CLOSURE,
    TY_CODE,
    TY_CSTR,
    TY_ERROR,
    TY_FLIT,
    TY_FUNC,
    TY_IFACE,
    TY_INT,
    TY_NS,
    TY_NULL,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_TUPLE,
    TY_TYPE,
    TY_ULIT,
    TY_UNION,
    T_AMP,
    T_ANDAND,
    T_BANG,
    T_CARET,
    T_EQ,
    T_EQEQ,
    T_GE,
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
    T_PLUSPLUS,
    T_PLUSS,
    T_PLUSW,
    T_ROTL,
    T_ROTR,
    T_SHL,
    T_SHR,
    T_SLASH,
    T_STAR,
    T_STARS,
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
    N_ATNAME,
    N_BINARY,
    N_BLOCKEXPR,
    N_BOOL,
    N_BYTE,
    N_CATCH,
    N_CHAR,
    N_CLOSURE,
    N_COMPTIME,
    N_DEREF,
    N_FIELD,
    N_FLOAT,
    N_FUNC,
    N_HANDLE,
    N_IDENT,
    N_IF,
    N_INT,
    N_MATCH,
    N_MEMBER,
    N_NAMEDARG,
    N_NULL,
    N_OPDECL,
    N_STR,
    N_SYMEVAL,
    N_TRY,
    N_TUPLE,
    N_TYPEFUNC,
    N_TYPEUNION,
    N_UNARY,
    from syntax
];
use[bi_add, bi_fits, bi_mul, bi_neg, bi_parse, bi_sub from bigint];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_data,
    buf_int,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_len,
    err_cstr,
    err_int,
    err_mem,
    fe_alloc,
    mem_eq,
    range_is,
    str_of,
    from rt
];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_clone,
    node_copy,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_pos,
    node_set_a,
    node_set_b,
    node_set_binding,
    node_set_c,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_next,
    node_set_ty,
    node_set_variant,
    node_src,
    node_ty,
    from node
];
use[as_sym, as_ty, as_variant, sym_h, sym_some, symbol, ty_h from records];
use[zork_source_path from sigma::zork::sources];
use[
    zork_edit,
    zork_fix,
    zork_line,
    zork_module,
    zork_note,
    zork_reason,
    zork_ref,
    zork_suggestion,
    zork_symbol,
    zork_try,
    from sigma::zork::context
];
use[zork_source_indent, zork_source_line from sigma::zork::render];
use[hex_val from sigma::compiler::infrastructure::lexer::scanner];
use[list_append from sigma::compiler::infrastructure::parser::cursor];
use[stdlib_lives_in from sigma::compiler::features::use::resolve];
use[use_path from sigma::compiler::features::use::ast];
use[
    assignable,
    ty_array,
    ty_code,
    ty_default,
    ty_error,
    ty_is_float,
    ty_is_int,
    ty_is_numeric,
    ty_list,
    ty_list_eq,
    ty_mut_slice,
    ty_name,
    ty_named,
    ty_ptr,
    ty_size,
    ty_slice,
    ty_slice_is_mut,
    ty_unify_num,
    ty_void,
    from sigma::compiler::infrastructure::types::database
];
use[ty_is_complex from sigma::compiler::meta::types::num::family];
use[ty_math_kind, ty_scalar from sigma::compiler::meta::types::mathematical::family];
use[
    is_tag_union,
    ty_tuple,
    union_find_named,
    union_find_type,
    union_int_niche,
    union_tag_type,
    from sigma::compiler::infrastructure::types::unions
];
use[
    cur_module,
    lookup,
    member_hidden,
    module_export,
    ns_exporting,
    suggest_want,
    sym_fits,
    from sigma::compiler::infrastructure::types::scope
];
use[sema_const_value, sema_module_count, sema_module_name from sigma::compiler::infrastructure::sema::modules];
use[
    ident_text,
    ident_text_len,
    msg_name,
    msg_types,
    node_name_is,
    sem_actual,
    sem_err,
    sem_types,
    sem_warn,
    from sigma::compiler::infrastructure::sema::report
];
use[in_unsafe, ty_bearing from sigma::compiler::features::ownership::check];
use[
    check_comptime,
    check_embed,
    check_syntax_field,
    eval_const,
    eval_const_exact,
    gget_G_cv,
    make_str_lit,
    from sigma::compiler::features::comptime::check
];
use[
    check_code_field,
    check_field_value,
    check_fields_value,
    check_make_value,
    check_syntax_value,
    check_type_field,
    check_type_value,
    gen_call_target,
    gen_checking,
    gen_is_type_expr,
    from sigma::compiler::features::comptime::generate
];
use[check_decls_value from sigma::compiler::core::hooks];
use[check_ctx_query from sigma::compiler::features::comptime::context];
use[check_type_info from sigma::compiler::meta::ladder::reflect];
use[concrete_type from sigma::compiler::meta::ladder::concrete];
use[fold_type_compare from sigma::compiler::meta::ladder::compare];
use[is_typeof_node from sigma::compiler::meta::ladder::typeof];
use[gbind_find, need_cap from sigma::compiler::features::generics::check];
use[check_math_binary, complex_from_scalar from sigma::compiler::features::math::check];
use[check_simd_binary, check_simd_unary from sigma::compiler::features::simd::check];
use[int_name_bits, is_builtin_type_name, list_append_ty, resolve_type from sigma::compiler::features::types::check];
use[zork_lang_raise from sigma::compiler::features::zork::check];
use[is_io_module from sigma::compiler::features::io::library];
use[io_builtin from sigma::compiler::features::io::check];
use[check_catch, check_try, union_only_int from sigma::compiler::core::hooks];
use[check_match from sigma::compiler::core::hooks];
use[check_if_expr from sigma::compiler::features::controlflow::check];
use[is_place, place_is_mut from sigma::compiler::features::bindings::check];
use[check_closure, closure_outer_name from sigma::compiler::core::hooks];
use[check_apply, func_signature, gget_G_fn, zork_arg_context from sigma::compiler::core::hooks];
use[is_bitfield_store, member_find from sigma::compiler::features::declarations::layout];
use[decl_resolving, module_member, resolve_decl_now from sigma::compiler::features::declarations::resolve];
use[check_sym_eval from sigma::compiler::features::comptime::symbolic];
use[field_name, field_name_len from sigma::compiler::features::declarations::ast];
use[
    addr_operand,
    apply_args,
    apply_callee,
    apply_set_args,
    apply_set_callee,
    arraylit_elements,
    as_operand,
    as_set_operand,
    as_type,
    binary_lhs,
    binary_operator,
    binary_rhs,
    byte_token,
    deref_operand,
    deref_width,
    ident_name,
    ident_name_len,
    ident_set_name,
    ident_set_name_len,
    member_name,
    member_name_len,
    member_object,
    member_set_name,
    member_set_name_len,
    member_set_object,
    str_token,
    str_token_len,
    tuple_elements,
    unary_operand,
    unary_operator,
    from sigma::compiler::features::expressions::ast
];
use[EF_IO from sigma::compiler::features::effects::sets];
use[effect_note, effect_performs, effect_uses_symbol from sigma::compiler::features::effects::infer];
use[effect_is_decl from sigma::compiler::features::effects::ast];
use[arm_local, check_handle from sigma::compiler::features::effects::handle];
use[effect_io_builtin from sigma::compiler::features::effects::check];

mut G_isolated: i64 = 0; // checking the body of an isolated closure
mut G_fn_mark: i64  = 0; // scope mark at its entry

export func lit_int_value[p: i64, n: i64] return[i64] {
    mut base_n: i64 = 10;
    mut k: i64      = 0;
    mut v: i64      = 0;
    if[n > 2 && byte_of[p] == '0' as i64 && (byte_at[p, 1] == 'x' as i64 || byte_at[p, 1] == 'X' as i64)] {
        set base_n = 16;
        set k      = 2;
    } elif[n > 2 && byte_of[p] == '0' as i64 && (byte_at[p, 1] == 'b' as i64 || byte_at[p, 1] == 'B' as i64)] {
        set base_n = 2;
        set k      = 2;
    } elif[n > 2 && byte_of[p] == '0' as i64 && (byte_at[p, 1] == 'o' as i64 || byte_at[p, 1] == 'O' as i64)] {
        set base_n = 8;
        set k      = 2;
    };
    limit[k < n][k +%= 1] {
        expr c = byte_at[p, k];
        if[c != 95] {
            set v = v *% base_n +% hex_val[c];
        };
    };
    return v;
}

// does the literal's magnitude exceed 64 bits?
export func lit_is_wide[p: i64, n: i64] return[i64] {
    mut digits: i64 = 0;
    mut k: i64      = 0;
    mut base_n: i64 = 10;
    if[n > 2 && byte_of[p] == '0' as i64 && (byte_at[p, 1] == 'x' as i64 || byte_at[p, 1] == 'X' as i64)] {
        set base_n = 16;
        set k      = 2;
    } elif[n > 2 && byte_of[p] == '0' as i64 && (byte_at[p, 1] == 'b' as i64 || byte_at[p, 1] == 'B' as i64)] {
        set base_n = 2;
        set k      = 2;
    } elif[n > 2 && byte_of[p] == '0' as i64 && (byte_at[p, 1] == 'o' as i64 || byte_at[p, 1] == 'O' as i64)] {
        set base_n = 8;
        set k      = 2;
    };
    // skip leading zeros
    limit[k < n && (byte_at[p, k] == '0' as i64 || byte_at[p, k] == '_' as i64)][k +%= 1] {};
    limit[k < n][k +%= 1] {
        if[byte_at[p, k] != '_' as i64] {
            set digits += 1;
        };
    };
    if[base_n == 10 && digits > 19] {
        return 1;
    };
    if[base_n == 16 && digits > 16] {
        return 1;
    };
    if[base_n == 2 && digits > 64] {
        return 1;
    };
    if[base_n == 8 && digits > 21] {
        return 1;
    };
    return 0;
}

export func bool_int[b: bool] return[i64] {
    if[b] {
        return 1;
    };
    return 0;
}

// the value of 'c' / b'c' (escapes and UTF-8 decoded)
export func char_lit_value[n: i64] return[i64] {
    mut p: i64 = byte_token[n] +% 1;
    if[node_kind[n] == N_BYTE] {
        set p = byte_token[n] +% 2;
    };
    expr c = byte_of[p];
    if[c == 92] {
        expr e = byte_at[p, 1];
        if[e == 110] { return 10; };
        if[e == 116] { return 9; };
        if[e == 114] { return 13; };
        if[e == 48] { return 0; };
        if[e == 120] {
            return hex_val[byte_at[p, 2]] *% 16 +% hex_val[byte_at[p, 3]];
        };
        return e;
    };
    if[c < 128] {
        return c;
    };
    // UTF-8 sequence
    if[c < 224] {
        return ((c & 31) << 6) | (byte_at[p, 1] & 63);
    };
    if[c < 240] {
        return ((c & 15) << 12) | ((byte_at[p, 1] & 63) << 6) | (byte_at[p, 2] & 63);
    };
    return ((c & 7) << 18) | ((byte_at[p, 1] & 63) << 12) | ((byte_at[p, 2] & 63) << 6) | (byte_at[p, 3] & 63);
}

// does v fit int<bits, sgn>? (bits <= 64)
export func int_fits[v: i64, bits: i64, sgn: i64] return[i64] {
    if[bits >= 64] {
        if[sgn == 0 && v < 0] {
            return 0;
        };
        return 1;
    };
    if[sgn == 1] {
        expr lim = 1 << (bits -% 1);
        if[v >= 0 -% lim && v < lim] {
            return 1;
        };
        return 0;
    };
    if[v >= 0 && v < (1 << bits)] {
        return 1;
    };
    return 0;
}

// check_value(n, want): check an expression whose value is used; untyped
// literals become want (range-checked) or their default type
export func check_value[n: i64, want: i64] return[i64] {
    mut t: i64 = check_expr[n, want];
    if[as_ty[t].kind == TY_ULIT || as_ty[t].kind == TY_FLIT] {
        mut target: i64 = ty_default[t];
        if[want != 0 && ty_is_numeric[want] == 1] {
            if[as_ty[t].kind == TY_ULIT || ty_is_float[want] == 1] {
                set target = want;
            };
        } elif[want != 0 && as_ty[want].kind == TY_UNION && as_ty[t].kind == TY_ULIT] {
            // a literal into a union takes its only integer variant
            expr lv = union_only_int[want];
            if[lv != 0] {
                set target = lv;
            };
        };
        concretize[n, target];
        set t = target;
    };
    if[want != 0 && as_ty[t].kind == TY_NULL && (as_ty[want].kind == TY_PTR || as_ty[want].kind == TY_RAWPTR || as_ty[want].kind == TY_CSTR)] {
        node_set_ty[n, want];
        set t = want;
    };
    if[want != 0 && as_ty[want].kind == TY_UNION && union_int_niche[want] != 0 && ty_is_int[t] == 1 && eval_const[n] == 1] {
        // T | null stores v + 1: T's maximum would read as null (book 12.3)
        expr nb = as_ty[as_variant[union_int_niche[want]].payload].a;
        if[(nb == 64 && gget_G_cv[] == 0 -% 1) || (nb < 64 && gget_G_cv[] == (1 << nb) -% 1)] {
            sem_err[
                "S043",
                n,
                msg_types[
                    "The maximum of ",
                    as_variant[union_int_niche[want]].payload,
                    " cannot be stored in ",
                    want,
                    " (null takes its encoding)",
                ],
            ];
        };
    };
    if[want != 0 && as_ty[t].kind == TY_INT && as_ty[want].kind == TY_INT && as_ty[want].a <= 64 && eval_const[n] == 1] {
        // a constant expression flowing into a narrower slot: range check
        expr bits                 = as_ty[want].a;
        expr sign                 = as_ty[want].b;
        mut u64_literal_fits: i64 = 0;
        if[node_kind[n] == N_INT && bits == 64 && sign == 0] {
            set u64_literal_fits = lit_fits_u64[node_a[n], node_b[n]];
        };
        /*
         * the old 64-bit test, except that a u64 literal expression whose
         * exact value fits is accepted (eval_const folds in 64 bits: a sum
         * past 2^63 reads as negative). An expression that overflows is
         * not folded by the lowering (eval_const_exact) and traps R010
         */
        mut bad: i64 = bool_int[int_fits[gget_G_cv[], bits, sign] == 0 && u64_literal_fits == 0];
        if[(bad == 1 && sign == 0 && bits == 64 && is_literal_tree[n] == 1 && node_kind[n] != N_INT) && (eval_const_exact[n, 0, 64] != 0)] {
            set bad = 0;
        };
        if[is_literal_tree[n] == 1 && bad == 1] {
            sem_actual[want];
            sem_err[
                "S005",
                n,
                msg_types["Value out of range for ", want, "", ty_void[], ""],
            ];
        };
    };
    if[want != 0 && t != 0 && ty_slice_is_mut[want] == 1 && mut_view_denied[n, t] == 1] {
        return want;
    };
    return t;
}

// a value for a mut slice[T] must come from something writable (book
// 2.2.4): S009 with the way to get one; 1 when reported
func mut_view_denied[n: i64, t: i64] return[i64] {
    @unsafe {
        expr k        = deref[bitcast[t, rawptr], i64];
        mut root: i64 = n;
        limit[node_kind[root] == N_APPLY] {
            set root = apply_callee[root];
        };
        expr nb = buf_new[64];
        if[node_kind[root] == N_IDENT] {
            buf_mem[nb, ident_name[root], ident_name_len[root]];
        } else {
            buf_cstr[nb, "buf"];
        };
        expr nm: cstr = cstr_at[buf_cstr_copy[nb]];
        if[k == TY_STR || k == TY_CSTR] {
            zork_note["a str is read-only text."];
            zork_reason["str-as-mut-slice"];
            expr tb = buf_new[96];
            buf_cstr[tb, "mut "];
            buf_cstr[tb, nm];
            buf_cstr[tb, ": array[u8, 256];   // then pass "];
            buf_cstr[tb, nm];
            buf_cstr[tb, "[..]"];
            zork_try[buf_cstr_copy[tb]];
            zork_ref["2.2.4"];
            zork_arg_context[];
            sem_err["S009", n, "A str cannot be passed as a mut slice"];
            return 1;
        };
        if[(k == TY_ARRAY && place_is_mut[n] == 0) || (k == TY_SLICE && ty_slice_is_mut[t] == 0)] {
            if[node_kind[root] == N_IDENT && node_e[root] != 0 && node_binding[root].kind == SK_PARAM] {
                zork_symbol[cstr_at[ident_name[root]], ident_name_len[root]];
                zork_reason["param-readonly-slice"];
            } elif[node_kind[root] == N_IDENT && node_e[root] != 0 && node_binding[root].kind == SK_LOCAL] {
                zork_note[msg_name[
                    "'",
                    ident_name[root],
                    ident_name_len[root],
                    "' is not declared mut.",
                ]];
                zork_symbol[cstr_at[ident_name[root]], ident_name_len[root]];
                zork_reason["array-not-mut"];
                expr decl = node_binding[root].decl;
                if[decl != 0] {
                    expr dsrc  = node_src[decl];
                    expr dline = node_pos[decl] >> 24;
                    zork_line[dline];
                    expr ln = zork_source_line[dsrc, dline];
                    if[ln != 0 && range_is[ln, 5, "expr "] == 1] {
                        expr col = zork_source_indent[dsrc, dline] +% 1;
                        zork_edit[(dline << 24) | col, (dline << 24) | (col +% 5), "mut ", 0];
                    };
                };
            } else {
                zork_reason["view-readonly"];
            };
            zork_arg_context[];
            zork_ref["2.2.4"];
            sem_actual[t];
            sem_err["S009", n, "A read-only value cannot be passed as a mut slice"];
            return 1;
        };
        return 0;
    };
}

// a tree of literals and operators only (its type came from context)
export func is_literal_tree[n: i64] return[i64] {
    expr k = node_kind[n];
    if[k == N_INT || k == N_CHAR || k == N_BYTE] {
        return 1;
    };
    if[k == N_UNARY] {
        return is_literal_tree[unary_operand[n]];
    };
    if[k == N_BINARY && is_literal_tree[binary_lhs[n]] == 1 && is_literal_tree[binary_rhs[n]] == 1] {
        return 1;
    };
    return 0;
}

// give every still-untyped node under n the type t
export func concretize[n: i64, t: i64] {
    if[n != 0 && as_ty[t].kind == TY_INT && as_ty[t].a == 64 && as_ty[t].b == 1 && node_ty[n] != 0 && as_ty[node_ty[n]].kind == TY_ULIT && has_big_decimal[n] == 1 && fits_i64[n] == 0] {
        sem_actual[t];
        sem_err["S005", n, msg_types["Value out of range for ", t, "", ty_void[], ""]];
    };
    concretize_in[n, t];
}

// is there a decimal literal of 2^63 or more in the literal expression n? In
// hexadecimal, octal and binary one is a bit pattern, which an i64 may take.
func has_big_decimal[n: i64] return[i64] {
    expr k = node_kind[n];
    if[k == N_UNARY] { return has_big_decimal[unary_operand[n]]; };
    if[k == N_BINARY] { return has_big_decimal[binary_lhs[n]] | has_big_decimal[binary_rhs[n]]; };
    // 2^63 has 19 digits
    if[k != N_INT || node_b[n] < 19 || byte_at[node_a[n], 1] > '_' as i64 || byte_at[node_a[n], 1] == 'X' as i64 || byte_at[node_a[n], 1] == 'B' as i64 || byte_at[node_a[n], 1] == 'O' as i64] {
        return 0;
    };
    // from 20 digits on concretize_in refuses it
    if[lit_is_wide[node_a[n], node_b[n]] == 1] { return 0; };
    return bool_int[bi_fits[bi_parse[node_a[n], node_b[n]], 64, 1] == 0];
}

func fits_i64[n: i64] return[i64] {
    expr v = literal_value[n];
    return bool_int[v != 0 && bi_fits[v, 64, 1] == 1];
}

// the exact value of a literal expression of + - *, as a bigint, or 0: of these
// the 64-bit fold is right whenever the value fits, whatever is on the way to it
func literal_value[n: i64] return[i64] {
    expr k = node_kind[n];
    if[k == N_INT] { return bi_parse[node_a[n], node_b[n]]; };
    if[k == N_UNARY && unary_operator[n] == T_MINUS] {
        expr v = literal_value[unary_operand[n]];
        if[v == 0] { return 0; };
        return bi_neg[v];
    };
    if[k != N_BINARY] { return 0; };
    expr l = literal_value[binary_lhs[n]];
    expr r = literal_value[binary_rhs[n]];
    if[l == 0 || r == 0] { return 0; };
    expr o = binary_operator[n];
    if[o == T_PLUS] { return bi_add[l, r]; };
    if[o == T_MINUS] { return bi_sub[l, r]; };
    if[o == T_STAR] { return bi_mul[l, r]; };
    return 0;
}

func concretize_in[n: i64, t: i64] {
    if[n == 0] {
        return;
    };
    expr nt = node_ty[n];
    if[nt == 0 || (as_ty[nt].kind != TY_ULIT && as_ty[nt].kind != TY_FLIT)] {
        return;
    };
    node_set_ty[n, t];
    expr k = node_kind[n];
    if[k == N_UNARY] {
        expr x = unary_operand[n];
        if[unary_operator[n] == T_MINUS && node_kind[x] == N_INT && as_ty[t].kind == TY_INT && as_ty[t].a > 64 && as_ty[t].b == 1] {
            // checked with its sign: the least value has no positive counterpart
            node_set_ty[x, t];
            wide_literal_fits[n, bi_neg[bi_parse[node_a[x], node_b[x]]], t];
            return;
        };
        concretize_in[x, t];
    } elif[k == N_BINARY] {
        expr o = binary_operator[n];
        if[is_compare_op[o] == 0] {
            concretize_in[binary_lhs[n], t];
            concretize_in[binary_rhs[n], t];
        };
    } elif[k == N_INT && as_ty[t].kind == TY_INT && as_ty[t].a <= 64 && lit_is_wide[node_a[n], node_b[n]] == 1 && (as_ty[t].a != 64 || (as_ty[t].b != 0 && (byte_at[node_a[n], 1] | 32) != 'o' as i64) || lit_fits_u64[node_a[n], node_b[n]] == 0)] {
        sem_actual[t];
        sem_err["S005", n, msg_types["Literal out of range for ", t, "", ty_void[], ""]];
    } elif[k == N_INT && as_ty[t].kind == TY_INT && as_ty[t].a > 64] {
        wide_literal_fits[n, bi_parse[node_a[n], node_b[n]], t];
    };
}

// S005 unless v, the value of the literal n, fits t, wider than 64 bits
func wide_literal_fits[n: i64, v: i64, t: i64] {
    if[bi_fits[v, as_ty[t].a, as_ty[t].b] == 0] {
        sem_actual[t];
        sem_err["S005", n, msg_types["Literal out of range for ", t, "", ty_void[], ""]];
    };
}

export func is_compare_op[o: i64] return[i64] {
    match o {
        _ where o == T_LT || o == T_GT || o == T_LE || o == T_GE || o == T_EQEQ || o == T_NE => return 1,
        _ => return 0,
    };
}

export func set_ty[n: i64, t: i64] return[i64] {
    node_set_ty[n, t];
    return t;
}

// check_expr(n, want) -> the expression's type (want is a hint, may be 0)
export func check_expr[n: i64, want: i64] return[i64] {
    if[n == 0] {
        return ty_error[];
    };
    expr k = node_kind[n];
    if[k == N_INT] {
        return set_ty[n, ty_named[TN_ULIT]];
    };
    if[k == N_FLOAT] {
        return set_ty[n, ty_named[TN_FLIT]];
    };
    if[k == N_STR] {
        if[(node_flags[n] & F_CSTR) != 0 || (want != 0 && as_ty[want].kind == TY_CSTR)] {
            return set_ty[n, ty_named[TN_CSTR]];
        };
        return set_ty[n, ty_named[TN_STR]];
    };
    if[k == N_CHAR] {
        return set_ty[n, ty_named[TN_CHAR]];
    };
    if[k == N_BYTE] {
        return set_ty[n, ty_named[TN_U8]];
    };
    if[k == N_BOOL] {
        return set_ty[n, ty_named[TN_BOOL]];
    };
    if[k == N_NULL] {
        return set_ty[n, ty_named[TN_NULL]];
    };
    if[k == N_BLOCKEXPR && (node_flags[n] & F_QUOTE) != 0] {
        // @ast { ... }: quoted code, checked where it is spliced (22.4)
        return set_ty[n, ty_code[]];
    };
    if[gen_checking[] == 1 && gen_is_type_expr[n] == 1] {
        // a type as a value in a generator (book 22.15.6)
        return check_type_value[n];
    };
    if[k == N_IDENT] {
        if[want != 0 && as_ty[want].kind == TY_UNION && !sym_some[lookup[ident_name[n], ident_name_len[n], gget_G_fn_mark[]]]] {
            // a bare tag-only variant of the expected union: Red
            expr bv = union_find_named[want, ident_name[n], ident_name_len[n]];
            if[bv != 0 && as_variant[bv].payload == 0] {
                node_set_e[n, bv];
                node_set_f[n, AK_VARIANT];
                return set_ty[n, want];
            };
        };
        set G_ident_want = want;
        expr it          = check_ident[n];
        set G_ident_want = 0;
        return it;
    };
    if[k == N_TRY] {
        return check_try[n];
    };
    if[k == N_HANDLE] {
        return check_handle[n, want];
    };
    if[k == N_CATCH] {
        return check_catch[n, want];
    };
    if[k == N_MEMBER] {
        return check_member[n];
    };
    if[k == N_APPLY] {
        return check_apply[n, want];
    };
    if[k == N_UNARY] {
        return check_unary[n, want];
    };
    if[k == N_BINARY] {
        return check_binary[n, want];
    };
    if[k == N_AS] {
        return check_as[n];
    };
    if[k == N_ARRAYLIT] {
        return check_array_lit[n, want];
    };
    if[k == N_TUPLE] {
        return check_tuple_lit[n, want];
    };
    if[k == N_SYMEVAL] {
        return check_sym_eval[n, want];
    };
    if[k == N_COMPTIME] {
        return check_comptime[n, want];
    };
    if[k == N_ADDR] {
        expr at = check_value[addr_operand[n], 0];
        if[is_place[addr_operand[n]] == 0] {
            zork_reason["addr-not-place"];
            sem_err["S006", n, "addr[] needs a place (a variable, field, or element)"];
        };
        expr pl = addr_operand[n];
        if[(node_kind[pl] == N_MEMBER && node_f[pl] == AK_FIELD && node_e[pl] != 0) && (is_bitfield_store[node_binding[pl].owner] == 1)] {
            zork_reason["bitfield-address"];
            sem_err["S006", n, "A bitfield field has no address; read or assign it by name"];
        };
        return set_ty[n, ty_ptr[at]];
    };
    if[k == N_DEREF] {
        expr pt = check_value[deref_operand[n], 0];
        if[as_ty[pt].kind == TY_PTR && deref_width[n] != 0] {
            // deref[p, T] forces the access width (book 9.1): W015; a
            // pointer-bearing or wider T is an unsafe capability (5.15)
            expr dt = resolve_type[deref_width[n]];
            zork_ref["9.1"];
            sem_warn["W015", n, "deref[p, T] forces the access width"];
            if[(ty_bearing[dt] == 1 || ty_size[dt] > ty_size[as_ty[pt].a]) && in_unsafe[] == 0] {
                zork_ref["5.15"];
                sem_actual[dt];
                zork_reason["unsafe-context"];
                sem_err[
                    "S006",
                    n,
                    msg_types[
                        "deref[p, ",
                        dt,
                        "] reinterprets memory: allowed only inside unsafe",
                        ty_void[],
                        "",
                    ],
                ];
            };
            return set_ty[n, dt];
        };
        if[as_ty[pt].kind == TY_PTR] {
            return set_ty[n, as_ty[pt].a];
        };
        if[as_ty[pt].kind == TY_RAWPTR && deref_width[n] != 0] {
            if[in_unsafe[] == 0] {
                zork_ref["5.15"];
                zork_reason["unsafe-context"];
                sem_err["S006", n, "Dereferencing a rawptr is allowed only inside unsafe"];
            };
            return set_ty[n, resolve_type[deref_width[n]]];
        };
        if[as_ty[pt].kind != TY_ERROR] {
            sem_actual[pt];
            zork_reason["deref-not-pointer"];
            sem_err[
                "S006",
                n,
                msg_types["deref[] needs a pointer, not ", pt, "", ty_void[], ""],
            ];
        };
        return set_ty[n, ty_error[]];
    };
    if[k == N_MATCH] {
        return check_match[n, want, 1];
    };
    if[k == N_CLOSURE] {
        return check_closure[n];
    };
    if[k == N_IF] {
        return check_if_expr[n, want];
    };
    zork_reason["unsupported-expression"];
    sem_err["S006", n, "This expression is not supported yet"];
    return set_ty[n, ty_error[]];
}

// a module's canonical name with '::' between its parts: mods::util
func module_path_text[m: i64] return[i64] {
    @unsafe {
        expr name  = cstr_addr[sema_module_name[m]];
        expr b     = buf_new[64];
        mut i: i64 = 0;
        limit[deref[bitcast[name +% i, rawptr], u8] != 0][i +%= 1] {
            if[deref[bitcast[name +% i, rawptr], u8] == 46] {
                buf_cstr[b, "::"];
            } else {
                buf_byte[b, deref[bitcast[name +% i, rawptr], u8] as i64];
            };
        };
        return buf_cstr_copy[b];
    };
}

// the module that exports this name and is not the current one, or 0
func lives_in[name: i64, nlen: i64] return[i64] {
    mut m: i64 = 0;
    limit[m < sema_module_count[]] {
        if[m != cur_module[]] {
            expr s = module_export[m, cstr_at[name], nlen];
            if[sym_some[s] && (s.kind == SK_NS || member_hidden[s.flags, s.module] == 0)] {
                return m +% 1;
            };
        };
        set m +%= 1;
    };
    return 0;
}

// an imported or standard library name: add the import at the top
func hint_import[n: i64, name: i64, nlen: i64, mp: i64] {
    zork_symbol[cstr_at[name], nlen];
    zork_suggestion[name, nlen];
    zork_module[mp, cstr_len[cstr_at[mp]]];
    zork_reason["exported-unimported"];
    expr ub = buf_new[192];
    buf_cstr[ub, "use["];
    buf_mem[ub, name, nlen];
    buf_cstr[ub, " from "];
    buf_cstr[ub, cstr_at[mp]];
    buf_cstr[ub, "];\n"];
    expr at = (1 << 24) | 1;
    zork_edit[at, at, cstr_at[buf_cstr_copy[ub]], 0];
    expr mb = buf_new[192];
    buf_cstr[mb, "Undefined variable '"];
    buf_mem[mb, name, nlen];
    buf_cstr[mb, "': it is exported by "];
    buf_cstr[mb, cstr_at[mp]];
    buf_cstr[mb, "; add use["];
    buf_mem[mb, name, nlen];
    buf_cstr[mb, " from "];
    buf_cstr[mb, cstr_at[mp]];
    buf_cstr[mb, "]."];
    sem_err["C020", n, cstr_at[buf_cstr_copy[mb]]];
}

// the type the place an identifier is checked in expects, or 0: did-you-mean
// prefers a name whose type fits it
mut G_ident_want: i64 = 0;

// a variant a block use[Red from Color] imported (book 18.5.7): the
// identifier becomes Color.Red, checked as that member
func check_use_variant[n: i64, s: ptr[symbol]] return[i64] {
    @unsafe {
        expr src = use_path[s.owner];
        expr obj = node_clone[n];
        node_set_next[obj, 0];
        ident_set_name[obj, cstr_at[node_a[src]]];
        ident_set_name_len[obj, node_b[src]];
        set deref[bitcast[n, rawptr], i64] = N_MEMBER;
        member_set_object[n, obj];
        member_set_name[n, s.aux];
        member_set_name_len[n, s.value];
        return check_member[n];
    };
}

export func check_ident[n: i64] return[i64] {
    @unsafe {
        mut s: ptr[symbol] = lookup[ident_name[n], ident_name_len[n], gget_G_fn_mark[]];
        if[!sym_some[s] || (s.kind != SK_LOCAL && s.kind != SK_PARAM)] {
            // a handler's arm sees the locals around it (book 17.9.5)
            expr as_ = arm_local[ident_name[n], ident_name_len[n]];
            if[sym_some[as_]] {
                set s = as_;
            };
        };
        if[sym_some[s] && s.kind == SK_VARIANT] {
            return check_use_variant[n, s];
        };
        if[gget_G_isolated[] == 1 && sym_some[s] && s.kind == SK_GLOBAL && (s.flags & SF_MUT) != 0] {
            zork_ref["5.13 17.9.1"];
            sem_err[
                "S054",
                n,
                msg_name[
                    "Isolated code touches the mutable global '",
                    ident_name[n],
                    ident_name_len[n],
                    "'",
                ],
            ];
        };
        if[!sym_some[s]] {
            if[node_name_is[n, "io"] == 1] {
                return set_ty[n, ty_named[TN_NS]];
            };
            if[int_name_bits[ident_name[n], ident_name_len[n]] > 0 || node_c[n] != 0 || is_builtin_type_name[n] == 1] {
                return set_ty[n, ty_named[TN_TYPE]];
            };
            if[closure_outer_name[n] == 1] {
                sem_err[
                    "S063",
                    n,
                    msg_name[
                        "'",
                        ident_name[n],
                        ident_name_len[n],
                        "' is used in the closure but not captured: add value[...] or borrow[...]",
                    ],
                ];
                return set_ty[n, ty_error[]];
            };
            expr nsx = ns_exporting[ident_name[n], ident_name_len[n]];
            if[nsx != 0] {
                // a member of an imported module: names from other modules are qualified
                expr alias = as_sym[nsx].name;
                expr alen  = as_sym[nsx].len;
                zork_symbol[cstr_at[ident_name[n]], ident_name_len[n]];
                zork_suggestion[ident_name[n], ident_name_len[n]];
                zork_module[alias, alen];
                zork_reason["imported-member"];
                expr qb = buf_new[64];
                buf_mem[qb, alias, alen];
                buf_cstr[qb, "::"];
                expr qp = node_pos[n];
                zork_edit[qp, qp, cstr_at[buf_cstr_copy[qb]], 0];
                expr mb = buf_new[192];
                buf_cstr[mb, "Undefined variable '"];
                buf_mem[mb, ident_name[n], ident_name_len[n]];
                buf_cstr[mb, "': it is exported by "];
                buf_mem[mb, alias, alen];
                buf_cstr[mb, "; write "];
                buf_mem[mb, alias, alen];
                buf_cstr[mb, "::"];
                buf_mem[mb, ident_name[n], ident_name_len[n]];
                buf_cstr[mb, ", or add use["];
                buf_mem[mb, ident_name[n], ident_name_len[n]];
                buf_cstr[mb, " from "];
                buf_mem[mb, alias, alen];
                buf_cstr[mb, "]."];
                sem_err["C020", n, cstr_at[buf_cstr_copy[mb]]];
                return set_ty[n, ty_error[]];
            };
            expr lm = lives_in[ident_name[n], ident_name_len[n]];
            if[lm != 0] {
                hint_import[n, ident_name[n], ident_name_len[n], module_path_text[lm -% 1]];
                return set_ty[n, ty_error[]];
            };
            expr sm = stdlib_lives_in[ident_name[n], ident_name_len[n]];
            if[sm != 0] {
                hint_import[n, ident_name[n], ident_name_len[n], sm];
                return set_ty[n, ty_error[]];
            };
            expr sg = suggest_want[ident_name[n], ident_name_len[n], G_ident_want];
            if[sg != 0] {
                if[sym_fits[as_sym[sg], G_ident_want] == 1] {
                    sem_types[G_ident_want, ty_h[as_sym[sg].ty]];
                };
                expr sname = as_sym[sg].name;
                expr slen  = as_sym[sg].len;
                zork_symbol[cstr_at[ident_name[n]], ident_name_len[n]];
                zork_suggestion[sname, slen];
                zork_reason["similar-name"];
                expr qp = node_pos[n];
                expr sb = buf_new[slen +% 1];
                buf_mem[sb, sname, slen];
                zork_edit[qp, qp +% ident_name_len[n], cstr_at[buf_cstr_copy[sb]], 0];
                expr mb = buf_new[128];
                buf_cstr[mb, "Undefined variable '"];
                buf_mem[mb, ident_name[n], ident_name_len[n]];
                buf_cstr[mb, "'; did you mean '"];
                buf_mem[mb, sname, slen];
                buf_cstr[mb, "'?"];
                sem_err["C020", n, cstr_at[buf_cstr_copy[mb]]];
                return set_ty[n, ty_error[]];
            };
            zork_symbol[cstr_at[ident_name[n]], ident_name_len[n]];
            sem_err[
                "C020",
                n,
                msg_name["Undefined variable '", ident_name[n], ident_name_len[n], "'"],
            ];
            return set_ty[n, ty_error[]];
        };
        node_set_binding[n, s];
        expr sk = deref[bitcast[sym_h[s], rawptr], i64];
        if[sk == SK_STORE || sk == SK_TYPE] {
            return set_ty[n, ty_named[TN_TYPE]];
        };
        if[sk == SK_FUNC && (s.flags & SF_GENERIC) != 0] {
            sem_err[
                "S049",
                n,
                msg_name[
                    "Generic function '",
                    ident_name[n],
                    ident_name_len[n],
                    "' used without type arguments",
                ],
            ];
            return set_ty[n, ty_error[]];
        };
        effect_uses_symbol[sym_h[s], n];
        if[ty_h[s.ty] == 0 && sk == SK_FUNC && s.decl != 0 && node_kind[s.decl] == N_FUNC] {
            // used before its declaration was resolved (a CTE dimension)
            set s.ty = as_ty[func_signature[s.decl, 0]];
        } elif[ty_h[s.ty] == 0 && sk == SK_CONST && s.owner == 0 && gget_G_fn[] == 0] {
            // a module constant read before pass 4 reached it (a store's
            // array dimension is sized in pass 3): resolved now
            resolve_decl_now[sym_h[s]];
        };
        if[ty_h[s.ty] == 0] {
            return set_ty[n, ty_error[]];
        };
        return set_ty[n, ty_h[s.ty]];
    };
}

// io.out / io.print and store/instance members
export func check_member[n: i64] return[i64] {
    expr obj  = member_object[n];
    expr name = member_name[n];
    expr nlen = member_name_len[n];
    if[node_kind[obj] == N_APPLY && node_kind[node_a[obj]] == N_ATNAME && range_is[node_a[node_a[obj]], node_b[node_a[obj]], "@typeInfo"] == 1] {
        return check_type_info[n, obj, name, nlen];
    };
    if[node_kind[obj] == N_APPLY && node_kind[node_a[obj]] == N_ATNAME && range_is[node_a[node_a[obj]], node_b[node_a[obj]], "@ctx"] == 1] {
        return check_ctx_query[n, name, nlen];
    };
    if[node_kind[obj] == N_APPLY && node_kind[node_a[obj]] == N_ATNAME && range_is[node_a[node_a[obj]], node_b[node_a[obj]], "@syntax"] == 1] {
        return check_syntax_field[n, obj, name, nlen];
    };
    expr ot = check_expr[obj, 0];
    if[as_ty[ot].kind == TY_CODE] {
        return check_code_field[n, name, nlen];
    };
    if[gen_checking[] == 1 && as_ty[ot].kind == TY_TYPE] {
        return check_type_field[n, name, nlen];
    };
    if[as_ty[ot].kind == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    // '::' follows a module and only a module; '.' never does (book 18.5.1)
    mut ispath: i64 = 0;
    if[(node_flags[n] & F_PATH) != 0] {
        set ispath = 1;
    };
    if[ispath == 1 && as_ty[ot].kind != TY_NS] {
        sem_err[
            "C064",
            n,
            msg_name["'::' follows a module name; use '.' for '", name, nlen, "'"],
        ];
        return set_ty[n, ty_error[]];
    };
    if[ispath == 0 && as_ty[ot].kind == TY_NS] {
        sem_err[
            "C063",
            n,
            msg_name[
                "A module member is written with '::': write '",
                0,
                0,
                msg_name[path_text[obj], name, nlen, "'"],
            ],
        ];
        return set_ty[n, ty_error[]];
    };
    if[as_ty[ot].kind == TY_NS && (node_kind[obj] == N_IDENT || node_kind[obj] == N_MEMBER) && node_e[obj] != 0 && node_binding[obj].kind == SK_NS] {
        // module::member (book 18.5.5); obj is a namespace binding, or a
        // namespace another module re-exports (lib::console)
        expr nsym = node_binding[obj];
        if[io_builtin[name, nlen] != 0 && !sym_some[module_export[nsym.aux, cstr_at[name], nlen]] && is_io_module[nsym.aux] == 1] {
            // io.out / io.print / io.in / io.scan: typed I/O the compiler
            // lowers per argument type (book 25.5.2)
            node_set_f[n, io_builtin[name, nlen]];
            effect_io_builtin[n, cur_module[], nsym.aux];
            return set_ty[n, ty_named[TN_NS]];
        };
        expr mm = module_member[node_e[obj], name, nlen, n];
        if[mm == 0] {
            return set_ty[n, ty_error[]];
        };
        node_set_e[n, mm];
        if[as_sym[mm].kind == SK_NS] {
            return set_ty[n, ty_named[TN_NS]];
        };
        node_set_f[n, AK_MODREF];
        effect_uses_symbol[mm, n];
        if[as_sym[mm].kind == SK_STORE || as_sym[mm].kind == SK_TYPE] {
            return set_ty[n, ty_named[TN_TYPE]];
        };
        if[ty_h[as_sym[mm].ty] == 0 && (as_sym[mm].kind == SK_CONST || as_sym[mm].kind == SK_FUNC) && resolve_decl_now[mm] == 1 && ty_h[as_sym[mm].ty] != 0] {
            // a constant of a module later in the order, or a function of a
            // module in an import cycle with this one: resolved now
            return set_ty[n, ty_h[as_sym[mm].ty]];
        };
        if[ty_h[as_sym[mm].ty] == 0 && decl_resolving[mm] == 1] {
            sem_err[
                "S047",
                n,
                msg_name["'", name, nlen, "' depends on itself, through the modules that import each other"],
            ];
            return set_ty[n, ty_error[]];
        };
        if[ty_h[as_sym[mm].ty] == 0] {
            // the member's type is not resolved yet (it is read before
            // pass 4 has reached it): say so, never lower a silent error
            sem_err[
                "S047",
                n,
                msg_name["The type of '", name, nlen, "' is not known yet at this point of the program"],
            ];
            return set_ty[n, ty_error[]];
        };
        return set_ty[n, ty_h[as_sym[mm].ty]];
    };
    if[as_ty[ot].kind == TY_NS && node_name_is[obj, "io"] == 1] {
        if[io_builtin[name, nlen] != 0] {
            node_set_f[n, io_builtin[name, nlen]];
            effect_note[EF_IO, n];
            return set_ty[n, ty_named[TN_NS]];
        };
        zork_reason["unresolved-io"];
        sem_err["C018", n, msg_name["Unresolved operation 'io::", name, nlen, "'"]];
        return set_ty[n, ty_error[]];
    };
    if[as_ty[ot].kind == TY_TYPE] {
        // Store.member: a const or an op used as a function
        expr ss = node_binding[obj];
        if[!sym_some[ss]] {
            sem_err["C028", n, "Member access: this is not a store"];
            return set_ty[n, ty_error[]];
        };
        if[sym_some[ss] && ss.kind == SK_STORE && ss.ty.kind == TY_UNION] {
            // Name.Variant (book 14.1, 23.4.1)
            expr ut = ty_h[ss.ty];
            expr vv = union_find_named[ut, name, nlen];
            if[vv != 0] {
                node_set_e[n, vv];
                node_set_f[n, AK_VARIANT];
                return set_ty[n, ut];
            };
        };
        if[sym_some[ss] && ss.kind == SK_STORE] {
            expr m = member_find[ss.decl, name, nlen];
            if[m == 0] {
                zork_reason["unresolved-op"];
                sem_err["C018", n, msg_name["Unresolved operation '", name, nlen, "'"]];
                return set_ty[n, ty_error[]];
            };
            node_set_e[n, m];
            if[as_sym[m].kind == SK_CONST] {
                node_set_f[n, AK_CONSTREF];
                return set_ty[n, ty_h[as_sym[m].ty]];
            };
            if[as_sym[m].kind == SK_OP] {
                node_set_f[n, AK_FUNCREF];
                effect_uses_symbol[m, n];
                return set_ty[n, ty_h[as_sym[m].ty]];
            };
        };
        sem_err["C028", n, "Member access: this is not a store"];
        return set_ty[n, ty_error[]];
    };
    if[as_ty[ot].kind == TY_UNION && range_is[name, nlen, "tag"] == 1] {
        // the discriminant (book 12.5)
        node_set_f[n, AK_TAG];
        return set_ty[n, union_tag_type[ot]];
    };
    if[as_ty[ot].kind == TY_STR && range_is[name, nlen, "data"] == 1] {
        // a str's data pointer (book 4.4.3: { data: rawptr[u8], len })
        node_set_f[n, AK_FIELD];
        node_set_e[n, 0];
        return set_ty[n, ty_ptr[ty_named[TN_U8]]];
    };
    if[(as_ty[ot].kind == TY_STR || as_ty[ot].kind == TY_ARRAY || as_ty[ot].kind == TY_SLICE) && (range_is[name, nlen, "len"] == 1 || range_is[name, nlen, "length"] == 1)] {
        node_set_f[n, AK_LEN];
        if[as_ty[ot].kind == TY_ARRAY] {
            // a compile-time length: it fits any integer type
            return set_ty[n, ty_named[TN_ULIT]];
        };
        return set_ty[n, ty_named[TN_U64]];
    };
    if[as_ty[ot].kind == TY_IFACE] {
        // v.op[...] on an interface value: a call through its table (book 17.13)
        expr im = member_find[as_ty[ot].c, name, nlen];
        if[im == 0 || as_sym[im].kind != SK_OP] {
            zork_reason["unresolved-op"];
            sem_err["C018", n, msg_name["Interface has no operation '", name, nlen, "'"]];
            return set_ty[n, ty_error[]];
        };
        node_set_e[n, im];
        if[effect_is_decl[as_ty[ot].c]] {
            // E.op[...]: performed by the innermost handler (book 17.9.5)
            node_set_f[n, AK_PERFORM];
            effect_performs[as_ty[ot].c, n];
            return set_ty[n, ty_h[as_sym[im].ty]];
        };
        node_set_f[n, AK_OPCALL];
        return set_ty[n, ty_h[as_sym[im].ty]];
    };
    mut st: i64 = ot;
    if[as_ty[st].kind == TY_PTR && as_ty[as_ty[st].a].kind == TY_STORE] {
        set st = as_ty[st].a;
    };
    if[as_ty[st].kind == TY_STORE] {
        expr m = member_find[as_ty[st].c, name, nlen];
        if[m == 0] {
            sem_err["C029", n, msg_name["Unknown field '", name, nlen, "'"]];
            return set_ty[n, ty_error[]];
        };
        node_set_e[n, m];
        need_cap[obj, 4, n];
        if[as_sym[m].kind == SK_FIELD] {
            check_store_member_public[m, n, name, nlen, "Field '"];
            node_set_f[n, AK_FIELD];
            return set_ty[n, ty_h[as_sym[m].ty]];
        };
        if[as_sym[m].kind == SK_OP] {
            check_store_member_public[m, n, name, nlen, "Store operation '"];
            node_set_f[n, AK_OPCALL];
            effect_uses_symbol[m, n];
            return set_ty[n, ty_h[as_sym[m].ty]];
        };
        if[as_sym[m].kind == SK_CONST] {
            node_set_f[n, AK_CONSTREF];
            return set_ty[n, ty_h[as_sym[m].ty]];
        };
    };
    sem_err["C028", n, msg_types["Member access: ", ot, " is not a store", ty_void[], ""]];
    return set_ty[n, ty_error[]];
}

// is s a builtin type constructor (ptr, array, slice ...)?
func is_type_ctor_word[s: str] return[i64] {
    return match s {
        "ptr" => 1,
        "array" => 1,
        "slice" => 1,
        "vector" => 1,
        "matrix" => 1,
        "tensor" => 1,
        _ => 0,
    };
}

// is n (an argument) a type rather than a value?
export func is_type_expr[n: i64] return[i64] {
    expr k = node_kind[n];
    if[k == N_IDENT] {
        if[node_c[n] != 0] {
            return 1;
        };
        if[int_name_bits[ident_name[n], ident_name_len[n]] > 0] {
            return 1;
        };
        if[is_builtin_type_name[n] == 1] {
            expr s = lookup[ident_name[n], ident_name_len[n], gget_G_fn_mark[]];
            if[!sym_some[s]] {
                return 1;
            };
        };
        expr s2 = lookup[ident_name[n], ident_name_len[n], gget_G_fn_mark[]];
        if[sym_some[s2] && (s2.kind == SK_STORE || s2.kind == SK_TYPE)] {
            return 1;
        };
        return 0;
    };
    if[k == N_APPLY && (is_type_ctor_word[str_of[ident_text[node_a[n]], ident_text_len[node_a[n]]]] == 1)] {
        return 1;
    };
    if[k == N_TYPEFUNC || k == N_TYPEUNION] {
        return 1;
    };
    return 0;
}

// Store[field = v, ...]
func check_store_member_public[m: i64, n: i64, name: i64, nlen: i64, label_text: cstr] {
    expr decl = as_sym[m].decl;
    if[decl != 0 && member_hidden[node_flags[decl], node_src[decl]] == 1] {
        sem_err["C040", n, msg_name[label_text, name, nlen, "' is not public"]];
    };
}

func check_instance_field[n: i64, a: i64, st: i64] {
    expr f = member_find[st, node_a[a], node_b[a]];
    if[f == 0 || as_sym[f].kind != SK_FIELD] {
        sem_err["C029", a, msg_name["Unknown field '", node_a[a], node_b[a], "'"]];
        check_value[node_c[a], 0];
        return;
    };
    node_set_e[a, f];
    check_store_member_public[f, a, node_a[a], node_b[a], "Field '"];
    expr ft = ty_h[as_sym[f].ty];
    expr vt = check_value[node_c[a], ft];
    if[node_d[a] == T_EQ] {
        if[assignable[vt, ft] == 0] {
            sem_types[ft, vt];
            sem_err[
                "S011",
                node_c[a],
                msg_types["Value of type ", vt, " does not fit field type ", ft, ""],
            ];
        };
    } elif[ty_is_numeric[ft] == 0 || ty_is_numeric[vt] == 0] {
        sem_err["S004", a, "A compound field initializer needs numeric operands"];
    };
}

export func check_instance[n: i64, ss: i64] return[i64] {
    expr st = as_sym[ss].decl;
    expr t  = ty_h[as_sym[ss].ty];
    node_set_f[n, AK_INSTANCE];
    node_set_e[n, ss];
    mut a: i64 = apply_args[n];
    limit[a != 0] {
        if[node_kind[a] != N_NAMEDARG] {
            sem_err["S011", a, "A store instance takes field = value entries"];
        } else {
            check_instance_field[n, a, st];
        };
        set a = node_next[a];
    };
    return set_ty[n, t];
}

export func check_unary[n: i64, want: i64] return[i64] {
    expr o = unary_operator[n];
    expr t = check_expr[unary_operand[n], want];
    if[as_ty[t].kind == TY_ERROR] {
        return set_ty[n, t];
    };
    if[ty_math_kind[t] == 4 || ty_math_kind[t] == 5] {
        return check_simd_unary[n, o, t];
    };
    if[o == T_BANG] {
        if[as_ty[t].kind != TY_BOOL] {
            sem_actual[t];
            sem_err["S004", n, msg_types["'!' needs a bool, not ", t, "", ty_void[], ""]];
        };
        return set_ty[n, ty_named[TN_BOOL]];
    };
    if[o == T_TILDE] {
        if[ty_is_int[t] == 0] {
            sem_actual[t];
            sem_err[
                "S004",
                n,
                msg_types["'~' needs an integer, not ", t, "", ty_void[], ""],
            ];
        };
        return set_ty[n, t];
    };
    if[(o == T_MINUS || o == T_MINUSW) && ty_is_complex[t] == 1] {
        node_set_f[n, 7];
        return set_ty[n, t];
    };
    if[o == T_MINUS || o == T_MINUSW] {
        if[ty_is_numeric[t] == 0] {
            sem_actual[t];
            sem_err[
                "S004",
                n,
                msg_types["Unary '-' needs a number, not ", t, "", ty_void[], ""],
            ];
        };
        return set_ty[n, t];
    };
    zork_reason["unsupported"];
    sem_err["S006", n, "This unary operator is not supported yet"];
    return set_ty[n, ty_error[]];
}

export func is_arith_op[o: i64] return[i64] {
    match o {
        _ where o == T_PLUS || o == T_MINUS || o == T_STAR || o == T_SLASH || o == T_PERCENT || o == T_CARET => return 1,
        _ where o == T_PLUSW || o == T_MINUSW || o == T_STARW || o == T_PLUSS || o == T_MINUSS || o == T_STARS => return 1,
        _ => return 0,
    };
}

export func is_bit_op[o: i64] return[i64] {
    match o {
        _ where o == T_AMP || o == T_PIPE || o == T_XOR || o == T_SHL || o == T_SHR || o == T_ROTL || o == T_ROTR => return 1,
        _ => return 0,
    };
}

export func check_binary[n: i64, want: i64] return[i64] {
    expr o = binary_operator[n];
    expr l = binary_lhs[n];
    expr r = binary_rhs[n];
    if[(o == T_EQEQ || o == T_NE) && gen_checking[] == 1 && gen_is_type_expr[r] == 1 && check_expr[l, 0] != 0 && as_ty[node_ty[l]].kind == TY_TYPE] {
        // t == i64, t == num: compared when the generator runs (22.15.6)
        check_expr[r, 0];
        return set_ty[n, ty_named[TN_BOOL]];
    };
    if[o == T_PLUSPLUS && gen_checking[] == 1] {
        // code ++ code: one after the other (book 22.8)
        expr cl = check_expr[l, 0];
        expr cr = check_expr[r, 0];
        if[as_ty[cl].kind == TY_CODE && as_ty[cr].kind == TY_CODE] {
            return set_ty[n, ty_code[]];
        };
        if[as_ty[cl].kind == TY_ARRAY && as_ty[cr].kind == TY_ARRAY && list_elems_join[as_ty[cl].a, as_ty[cr].a] == 1] {
            // list ++ list, list ++ [x]: a longer list (22.15.7)
            return set_ty[n, ty_list[as_ty[cl].a]];
        };
        if[as_ty[cl].kind == TY_STR && as_ty[cr].kind == TY_STR] {
            // str ++ str: a name built at compile time (22.15.6)
            return set_ty[n, ty_named[TN_STR]];
        };
    };
    if[o == T_ANDAND || o == T_OROR || o == KW_XOR || o == KW_NOR] {
        expr lt = check_value[l, ty_named[TN_BOOL]];
        expr rt = check_value[r, ty_named[TN_BOOL]];
        if[(as_ty[lt].kind != TY_BOOL && as_ty[lt].kind != TY_ERROR) || (as_ty[rt].kind != TY_BOOL && as_ty[rt].kind != TY_ERROR)] {
            sem_types[lt, rt];
            sem_err[
                "S004",
                n,
                msg_types["Logical operators need bool operands, found ", lt, " and ", rt, ""],
            ];
        };
        return set_ty[n, ty_named[TN_BOOL]];
    };
    if[(o == T_EQEQ || o == T_NE) && (is_typeof_node[l] == 1 || is_typeof_node[r] == 1 || is_gparam_ident[l] == 1 || is_gparam_ident[r] == 1)] {
        // typeof x == num, and in a generic instance T == f64 (book 1.4)
        return fold_type_compare[n, o, l, r];
    };
    if[is_compare_op[o] == 1] {
        // a chain a < b < c: the left operand is itself a comparison
        if[node_kind[l] == N_BINARY && is_compare_op[node_a[l]] == 1 && o != T_EQEQ && o != T_NE] {
            check_expr[l, 0];
            expr mid = binary_rhs[l];
            expr mt  = node_ty[mid];
            expr rt  = check_expr[r, mt];
            expr u   = ty_unify_num[mt, rt];
            if[u == 0] {
                compare_err[n, mt, rt];
            } else {
                concretize[r, ty_default[u]];
            };
            node_set_flags[n, node_flags[n] | F_RAW];
            return set_ty[n, ty_named[TN_BOOL]];
        };
        expr lt = check_expr[l, 0];
        expr rt = check_expr[r, lt];
        if[ty_math_kind[lt] == 4 || ty_math_kind[rt] == 4] {
            // lane-wise simd compare: a mask (book 2.2.3a)
            return check_simd_binary[n, o, lt, rt];
        };
        if[o != T_EQEQ && o != T_NE] {
            // ordering needs T: num; identity is always allowed (16.2.2)
            need_cap[l, 1, n];
            need_cap[r, 1, n];
        };
        if[ty_is_complex[lt] == 1 || ty_is_complex[rt] == 1] {
            if[lt != rt || (o != T_EQEQ && o != T_NE)] {
                sem_err[
                    "S004",
                    n,
                    "Complex numbers compare only with == and != against another complex",
                ];
            };
            node_set_f[n, 7];
            return set_ty[n, ty_named[TN_BOOL]];
        };
        mut u: i64 = 0;
        if[ty_is_numeric[lt] == 1 && ty_is_numeric[rt] == 1] {
            set u = ty_unify_num[lt, rt];
        } elif[lt == rt && (as_ty[lt].kind == TY_BOOL || as_ty[lt].kind == TY_CHAR || as_ty[lt].kind == TY_PTR || as_ty[lt].kind == TY_RAWPTR)] {
            set u = lt;
        } elif[as_ty[lt].kind == TY_STR && as_ty[rt].kind == TY_STR] {
            // strings compare by byte sequence (book 6.5)
            set u = lt;
        } elif[lt == rt && (o == T_EQEQ || o == T_NE) && as_ty[lt].kind == TY_UNION && as_ty[lt].c != 0 && is_tag_union[lt] == 1] {
            // an enum or errset without payloads: identity of the variant
            set u = lt;
        } elif[as_ty[lt].kind == TY_ERROR || as_ty[rt].kind == TY_ERROR] {
            set u = ty_error[];
        } elif[(as_ty[lt].kind == TY_NULL && as_ty[rt].kind == TY_CSTR) || (as_ty[rt].kind == TY_NULL && as_ty[lt].kind == TY_CSTR)] {
            // a cstr against null: its address against 0 (a cstr is an i64 in sigIL)
            set u = ty_named[TN_CSTR];
        } elif[(as_ty[lt].kind == TY_NULL && (as_ty[rt].kind == TY_PTR || as_ty[rt].kind == TY_RAWPTR)) || (as_ty[rt].kind == TY_NULL && (as_ty[lt].kind == TY_PTR || as_ty[lt].kind == TY_RAWPTR))] {
            set u = ty_named[TN_RAWPTR];
        };
        if[u == 0] {
            compare_err[n, lt, rt];
            return set_ty[n, ty_named[TN_BOOL]];
        };
        expr cu = ty_default[u];
        concretize[l, cu];
        concretize[r, cu];
        if[as_ty[cu].kind == TY_CSTR] {
            // cstr == null: the null is a cstr too, so both sides are ptr(u8)
            if[node_kind[l] == N_NULL] {
                node_set_ty[l, cu];
            };
            if[node_kind[r] == N_NULL] {
                node_set_ty[r, cu];
            };
        };
        node_set_e[n, cu];
        return set_ty[n, ty_named[TN_BOOL]];
    };
    if[is_arith_op[o] == 1 || is_bit_op[o] == 1] {
        expr lt = check_expr[l, want];
        expr rt = check_expr[r, lt];
        if[as_ty[lt].kind == TY_ERROR || as_ty[rt].kind == TY_ERROR] {
            return set_ty[n, ty_error[]];
        };
        if[ty_math_kind[lt] != 0 || ty_math_kind[rt] != 0] {
            return check_math_binary[n, o, lt, rt];
        };
        if[ty_is_complex[lt] == 1 || ty_is_complex[rt] == 1] {
            // complex arithmetic (book 6.x); no implicit conversion in
            if[lt != rt || (o != T_PLUS && o != T_MINUS && o != T_STAR && o != T_SLASH)] {
                sem_types[lt, rt];
                sem_err[
                    "S004",
                    n,
                    msg_types[
                        "Complex arithmetic needs two complex operands and + - * /, found ",
                        lt,
                        " and ",
                        rt,
                        " (convert with as complex)",
                    ],
                ];
                return set_ty[n, ty_error[]];
            };
            node_set_f[n, 7];
            return set_ty[n, lt];
        };
        need_cap[l, 1, n];
        need_cap[r, 1, n];
        if[is_bit_op[o] == 1] {
            if[ty_is_int[lt] == 0 || ty_is_int[rt] == 0] {
                sem_types[lt, rt];
                sem_err[
                    "S004",
                    n,
                    msg_types["Bitwise operators need integers, found ", lt, " and ", rt, ""],
                ];
                return set_ty[n, ty_error[]];
            };
            if[o == T_SHL || o == T_SHR || o == T_ROTL || o == T_ROTR] {
                // the result has the left operand's type; the count adapts
                if[as_ty[lt].kind == TY_ULIT && want != 0 && ty_is_int[want] == 1] {
                    concretize[l, want];
                    node_set_ty[l, want];
                };
                mut ltt: i64 = node_ty[l];
                if[as_ty[ltt].kind == TY_ULIT] {
                    return set_ty[n, ltt];
                };
                concretize[r, ltt];
                return set_ty[n, ltt];
            };
        };
        if[ty_is_numeric[lt] == 0 || ty_is_numeric[rt] == 0] {
            sem_types[lt, rt];
            sem_err[
                "S004",
                n,
                msg_types["Arithmetic needs numbers, found ", lt, " and ", rt, ""],
            ];
            return set_ty[n, ty_error[]];
        };
        // ^ takes an integer exponent: a float base is computed by
        // square and multiply (it was a multiply, 2.0 ^ 3.0 gave 6.0);
        // a float exponent goes through std::core::math::pow (book 6.2)
        if[o == T_CARET && ty_is_float[rt] == 1] {
            sem_types[lt, rt];
            sem_err[
                "S004",
                n,
                msg_types[
                    "^ takes an integer exponent, found ",
                    lt,
                    " and ",
                    rt,
                    "; for a float exponent use std::core::math::pow",
                ],
            ];
            return set_ty[n, ty_error[]];
        };
        expr u = ty_unify_num[lt, rt];
        if[u == 0] {
            sem_types[lt, rt];
            sem_err[
                "S004",
                n,
                msg_types["Mixed operand types ", lt, " and ", rt, " need an explicit cast"],
            ];
            return set_ty[n, ty_error[]];
        };
        if[o == T_PERCENT && ty_is_float[u] == 1] {
            sem_err["S004", n, "'%' needs integer operands"];
        };
        if[as_ty[u].kind != TY_ULIT && as_ty[u].kind != TY_FLIT] {
            concretize[l, u];
            concretize[r, u];
        };
        return set_ty[n, u];
    };
    zork_reason["unsupported"];
    sem_err["S006", n, "This operator is not supported yet"];
    return set_ty[n, ty_error[]];
}

// x as T (book 7.x): numeric conversions and same-size reinterpretation
export func check_as[n: i64] return[i64] {
    @unsafe {
        mut tn: i64 = as_type[n];
        if[tn != 0 && node_kind[tn] == N_TUPLE] {
            // as[T] / as[truncate, T]: the last entry is the type
            mut a: i64 = tuple_elements[tn];
            limit[a != 0 && node_next[a] != 0] {
                if[node_name_is[a, "truncate"] == 1] {
                    node_set_flags[n, node_flags[n] | F_ERR];
                };
                set a = node_next[a];
            };
            set tn = a;
        };
        expr target = concrete_type[resolve_type[tn], tn, "The target of as"];
        expr vt     = check_value[as_operand[n], target];
        if[as_ty[vt].kind == TY_ANY && as_ty[target].kind != TY_ANY] {
            // any as T: checked against the carried type id (book 3.3.10)
            node_set_e[n, target];
            node_set_f[n, AK_ANYAS];
            return set_ty[n, target];
        };
        if[as_ty[vt].kind == TY_UNION && (node_flags[n] & F_RAW) == 0] {
            // u as T: the payload when the tag is T, else R003 (book 12.6)
            expr av = union_find_type[vt, target];
            if[av == 0 || as_variant[av].payload != target] {
                sem_err["S044", n, msg_types["as: ", target, " is not a variant of ", vt, ""]];
            };
            node_set_e[n, target];
            node_set_f[n, AK_VARIANT];
            node_set_variant[n, av];
            return set_ty[n, target];
        };
        if[ty_is_complex[vt] == 1 && ty_is_complex[target] == 0 && ty_is_numeric[target] == 1] {
            // complex -> scalar: the real part, with W019 (book 7.5)
            sem_warn["W019", n, "Converting complex to a scalar discards the imaginary part"];
            expr rp                             = node_clone[n];
            set deref[bitcast[rp, rawptr], i64] = N_MEMBER;
            node_set_a[rp, cstr_at[as_operand[n]]];
            node_set_b[rp, "re"];
            node_set_c[rp, 2];
            node_set_e[rp, 0];
            node_set_f[rp, 0];
            node_set_ty[rp, 0];
            node_set_next[rp, 0];
            as_set_operand[n, rp];
            return check_as[n];
        };
        if[ty_is_complex[target] == 1 && ty_is_complex[vt] == 0 && ty_is_numeric[vt] == 1] {
            return complex_from_scalar[n];
        };
        expr sk = deref[bitcast[vt, rawptr], i64];
        expr dk = deref[bitcast[target, rawptr], i64];
        node_set_e[n, target];
        if[sk == TY_ERROR || dk == TY_ERROR] {
            return set_ty[n, target];
        };
        if[sk == TY_CLOSURE && dk == TY_FUNC] {
            // book 13.16.7: only a zero-capture closure becomes a thin func
            expr cn = as_operand[n];
            if[node_kind[cn] != N_CLOSURE || node_a[cn] != 0] {
                sem_err["S066", n, "Only a closure with no captures converts to a func"];
            } elif[ty_list_eq[as_ty[vt].a, as_ty[target].a] == 0 || as_ty[vt].c != as_ty[target].c] {
                sem_types[target, vt];
                zork_reason["closure-signature"];
                sem_err["S006", n, msg_types["Cannot convert ", vt, " to ", target, ""]];
            };
            node_set_e[n, target];
            return set_ty[n, target];
        };
        mut ok: i64 = 0;
        if[ty_is_numeric[vt] == 1 && ty_is_numeric[target] == 1] {
            set ok = 1;
        };
        if[(sk == TY_CHAR || sk == TY_BOOL) && dk == TY_INT] {
            set ok = 1;
        };
        if[sk == TY_INT && dk == TY_CHAR] {
            set ok = 1;
        };
        if[(sk == TY_PTR || sk == TY_RAWPTR || sk == TY_CSTR) && (dk == TY_PTR || dk == TY_RAWPTR || dk == TY_CSTR)] {
            set ok = 1;
        };
        if[vt == target] {
            set ok = 1;
        };
        if[sk == TY_ARRAY && dk == TY_ARRAY && ty_size[vt] == ty_size[target] && ty_scalar[vt] == ty_scalar[target]] {
            // an array and its mathematical counterpart (book 2.2.3)
            set ok = 1;
        };
        if[(sk == TY_SLICE && as_ty[vt].a == ty_named[TN_U8] && dk == TY_STR) || (sk == TY_STR && dk == TY_SLICE && as_ty[target].a == ty_named[TN_U8])] {
            // bytes and str share { data, len } (book 2.2.4)
            set ok = 1;
        };
        if[ok == 0] {
            sem_types[target, vt];
            zork_reason["convert-impossible"];
            sem_err["S006", n, msg_types["Cannot convert ", vt, " to ", target, " with as"]];
        };
        return set_ty[n, target];
    };
}

// an op of a store without fields (a namespace store such as sys)
export func is_namespace_store_op[s: i64] return[i64] {
    if[s == 0 || as_sym[s].kind != SK_OP] {
        return 0;
    };
    expr st    = as_sym[s].owner;
    mut m: i64 = node_c[st];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD] {
            return 0;
        };
        set m = node_next[m];
    };
    return 1;
}

// the namespace a module path names (io, lib::console), or 0; reports
// nothing (the caller does, or falls back to ordinary checking)
export func path_namespace[c: i64] return[i64] {
    if[node_kind[c] == N_IDENT] {
        expr ns = lookup[ident_name[c], ident_name_len[c], gget_G_fn_mark[]];
        if[sym_some[ns] && ns.kind == SK_NS] {
            return sym_h[ns];
        };
        return 0;
    };
    if[node_kind[c] == N_MEMBER && (node_flags[c] & F_PATH) != 0] {
        expr outer = path_namespace[member_object[c]];
        if[outer == 0] {
            return 0;
        };
        expr inner = module_export[as_sym[outer].aux, cstr_at[member_name[c]], member_name_len[c]];
        if[sym_some[inner] && inner.kind == SK_NS] {
            return sym_h[inner];
        };
    };
    return 0;
}

// "a::b::" for a module path node (C063's fix-it)
export func path_text[c: i64] return[cstr] {
    expr b = buf_new[32];
    path_text_into[b, c];
    return cstr_at[buf_cstr_copy[b]];
}

export func path_text_into[b: i64, c: i64] {
    if[node_kind[c] == N_MEMBER] {
        path_text_into[b, member_object[c]];
        buf_mem[b, member_name[c], member_name_len[c]];
        buf_cstr[b, "::"];
    } elif[node_kind[c] == N_IDENT] {
        buf_mem[b, ident_name[c], ident_name_len[c]];
        buf_cstr[b, "::"];
    };
}

// C040 for a private member of another module (book 18.7)
export func check_private_member[m: i64, at: i64] {
    if[member_hidden[node_flags[as_sym[m].decl], as_sym[m].module] == 1] {
        sem_err[
            "C040",
            at,
            msg_name["Module member '", node_b[at], node_c[at], "' is not public"],
        ];
    };
}

/*
 * x[a..b], x[..b], x[a..], x[:], x[a until b]: a view of an array,
 * slice, or str (book 6.10). Bounds are inclusive except until's end,
 * which is excluded; constant bounds on an array are
 * checked here (S093), the rest at run time (R001).
 */
export func check_slicing[n: i64, ct: i64, r: i64] return[i64] {
    @unsafe {
        expr ck = deref[bitcast[ct, rawptr], i64];
        if[ck != TY_ARRAY && ck != TY_SLICE && ck != TY_STR] {
            sem_err[
                "C027",
                r,
                msg_types["A value of type ", ct, " cannot be sliced", ty_void[], ""],
            ];
            return set_ty[n, ty_error[]];
        };
        mut lo: i64      = 0 -% 1;
        mut hi: i64      = 0 -% 1;
        mut hiknown: i64 = 0;
        if[node_a[r] != 0] {
            expr lt = check_value[node_a[r], ty_named[TN_I64]];
            if[ty_is_int[lt] == 0 && as_ty[lt].kind != TY_ERROR] {
                sem_err["C027", node_a[r], "A slice bound must be an integer"];
            };
            if[eval_const[node_a[r]] == 1] {
                set lo = gget_G_cv[];
            };
        };
        if[node_b[r] != 0] {
            expr ht = check_value[node_b[r], ty_named[TN_I64]];
            if[ty_is_int[ht] == 0 && as_ty[ht].kind != TY_ERROR] {
                sem_err["C027", node_b[r], "A slice bound must be an integer"];
            };
            if[eval_const[node_b[r]] == 1] {
                set hi = gget_G_cv[];
                if[(node_flags[r] & F_UNTIL) != 0] {
                    // a until b: the last element is b - 1
                    set hi -= 1;
                    set hiknown = 1;
                };
            };
        };
        if[hi >= 0] {
            set hiknown = 1;
        };
        if[lo >= 0 && hiknown == 1 && hi +% 1 < lo] {
            if[(node_flags[r] & F_UNTIL) != 0] {
                sem_err["S093", r, "This slice range is reversed: the end is below the start"];
            } else {
                sem_err[
                    "S093",
                    r,
                    "This slice range is reversed: the end is more than one below the start",
                ];
            };
        };
        if[ck == TY_ARRAY && (lo >= as_ty[ct].b +% 1 || hi >= as_ty[ct].b)] {
            sem_err["S093", r, "This slice range is outside the array"];
        };
        node_set_f[n, AK_SLICE];
        if[ck == TY_STR] {
            return set_ty[n, ty_named[TN_STR]];
        };
        // the view writes when what it views can be written (book 2.2.4)
        expr elem = as_ty[ct].a;
        if[(ck == TY_ARRAY && place_is_mut[apply_callee[n]] == 1) || (ck == TY_SLICE && ty_slice_is_mut[ct] == 1)] {
            return set_ty[n, ty_mut_slice[elem]];
        };
        return set_ty[n, ty_slice[elem]];
    };
}

// (a, b, ...): a tuple (book 2.2.2). Each member takes its type from the
// expected tuple's slot when there is one, else its own (literals default).
export func check_tuple_lit[n: i64, want: i64] return[i64] {
    @unsafe {
        mut wm: i64 = 0;
        if[want != 0 && as_ty[want].kind == TY_TUPLE] {
            set wm = as_ty[want].a;
        };
        expr head      = fe_alloc[8];
        mut x: i64     = tuple_elements[n];
        mut count: i64 = 0;
        limit[x != 0] {
            mut mw: i64 = 0;
            if[wm != 0] {
                set mw = as_ty[wm].a;
            };
            mut xt: i64 = check_value[x, mw];
            if[mw != 0 && assignable[xt, mw] == 1] {
                set xt = mw;
            } elif[as_ty[xt].kind == TY_ULIT || as_ty[xt].kind == TY_FLIT] {
                set xt = ty_default[xt];
                concretize[x, xt];
            };
            list_append_ty[head, xt];
            set count += 1;
            if[wm != 0] {
                set wm = as_ty[wm].b;
            };
            set x = node_next[x];
        };
        return set_ty[n, ty_tuple[deref[bitcast[head, rawptr], i64]]];
    };
}

// [a, b, c]: a fixed array (book 10.x patterns, 2.2): the element type
// comes from the expected array or slice, else from the first element
export func check_array_lit[n: i64, want: i64] return[i64] {
    mut et: i64 = 0;
    if[want != 0 && (as_ty[want].kind == TY_ARRAY || as_ty[want].kind == TY_SLICE)] {
        set et = as_ty[want].a;
    };
    mut count: i64 = 0;
    mut x: i64     = arraylit_elements[n];
    limit[x != 0] {
        expr xt = check_value[x, et];
        if[et == 0] {
            set et = xt;
        } elif[assignable[xt, et] == 0 && as_ty[xt].kind != TY_ERROR] {
            sem_types[et, xt];
            zork_reason["array-element"];
            sem_err[
                "S007",
                x,
                msg_types["Array element: expected ", et, ", found ", xt, ""],
            ];
        };
        set count += 1;
        set x = node_next[x];
    };
    if[et == 0] {
        zork_reason["empty-array"];
        sem_err["S006", n, "The element type of an empty array literal is unknown here"];
        return set_ty[n, ty_error[]];
    };
    if[want != 0 && as_ty[want].kind == TY_ARRAY && as_ty[want].b != count && as_ty[want].a == et] {
        sem_actual[want];
        zork_reason["array-count"];
        sem_err[
            "S007",
            n,
            msg_types["This array literal does not fill ", want, "", ty_void[], ""],
        ];
    };
    return set_ty[n, ty_array[et, count]];
}

// the decimal text of 2^bits - 1, for any width
export func pow2_minus1_text[bits: i64] return[cstr] {
    @unsafe {
        expr dg                            = fe_alloc[bits / 3 +% 8]; // little-endian decimal digits
        mut nd: i64                        = 1;
        set deref[bitcast[dg, rawptr], u8] = (1) as u8;
        mut i: i64                         = 0;
        limit[i < bits][i +%= 1] {
            mut carry: i64 = 0;
            mut j: i64     = 0;
            limit[j < nd][j +%= 1] {
                expr d                                  = byte_at[dg, j] *% 2 +% carry;
                set deref[bitcast[dg +% j, rawptr], u8] = (d % 10) as u8;
                set carry                               = d / 10;
            };
            if[carry != 0] {
                set deref[bitcast[dg +% nd, rawptr], u8] = (carry) as u8;
                set nd += 1;
            };
        };
        // 2^bits ends in 2, 4, 6 or 8 (or is 1): subtract one in place
        set deref[bitcast[dg, rawptr], u8] = (byte_of[dg] -% 1) as u8;
        expr b                             = buf_new[nd +% 1];
        mut top: i64                       = nd -% 1;
        limit[top > 0 && byte_at[dg, top] == 0][top -%= 1] {
        };
        limit[top >= 0][top -%= 1] {
            buf_byte[b, 48 +% byte_at[dg, top]];
        };
        return cstr_at[buf_cstr_copy[b]];
    };
}

// replace n by an integer literal with the given decimal text
export func fold_int_text[n: i64, text_text: cstr, neg: i64] {
    @unsafe {
        expr nxt                             = node_next[n];
        expr lit                             = node_clone[n];
        set deref[bitcast[lit, rawptr], i64] = N_INT;
        node_set_a[lit, text_text];
        node_set_b[lit, cstr_at[cstr_len[text_text]]];
        node_set_next[lit, 0];
        node_set_ty[lit, 0];
        if[neg == 1] {
            set deref[bitcast[n, rawptr], i64] = N_UNARY;
            node_set_a[n, cstr_at[T_MINUS]];
            node_set_b[n, cstr_at[lit]];
        } else {
            node_copy[n, lit];
        };
        node_set_c[n, 0];
        node_set_d[n, 0];
        node_set_e[n, 0];
        node_set_f[n, 0];
        node_set_ty[n, 0];
        node_set_next[n, nxt];
    };
}

// decimal text plus one
export func inc_text[t: i64] return[cstr] {
    @unsafe {
        expr len       = cstr_len[cstr_at[t]];
        expr out       = fe_alloc[len +% 2];
        mut carry: i64 = 1;
        mut i: i64     = len -% 1;
        limit[i >= 0][i -%= 1] {
            expr d                                        = byte_at[t, i] -% 48 +% carry;
            set deref[bitcast[out +% i +% 1, rawptr], u8] = (48 +% d % 10) as u8;
            set carry                                     = d / 10;
        };
        if[carry != 0] {
            set deref[bitcast[out, rawptr], u8] = (49) as u8;
            return cstr_at[out];
        };
        return cstr_at[out +% 1];
    };
}

// Does an integer literal fit in u64, independent of its source radix?
export func lit_fits_u64[p: i64, n: i64] return[i64] {
    mut radix: i64 = 10;
    mut k: i64     = 0;
    if[n > 2 && byte_of[p] == '0' as i64 && (byte_at[p, 1] == 'x' as i64 || byte_at[p, 1] == 'X' as i64)] {
        set radix = 16;
        set k     = 2;
    } elif[n > 2 && byte_of[p] == '0' as i64 && (byte_at[p, 1] == 'b' as i64 || byte_at[p, 1] == 'B' as i64)] {
        set radix = 2;
        set k     = 2;
    } elif[n > 2 && byte_of[p] == '0' as i64 && (byte_at[p, 1] == 'o' as i64 || byte_at[p, 1] == 'O' as i64)] {
        set radix = 8;
        set k     = 2;
    };
    expr b          = buf_new[32];
    mut digits: i64 = 0;
    mut first: i64  = 0;
    limit[k < n][k +%= 1] {
        expr c = byte_at[p, k];
        if[c != 95] {
            mut d: i64 = 0 -% 1;
            if[c >= 48 && c <= 57] {
                set d = c -% 48;
            } elif[c >= 97 && c <= 102] {
                set d = c -% 87;
            } elif[c >= 65 && c <= 70] {
                set d = c -% 55;
            };
            if[d < 0 || d >= radix] {
                return 0;
            };
            if[digits != 0 || d != 0] {
                if[digits == 0] {
                    set first = d;
                };
                set digits += 1;
                if[radix == 10] {
                    buf_byte[b, c];
                };
            };
        };
    };
    if[radix == 16] {
        return (digits <= 16) as i64;
    };
    if[radix == 2] {
        return (digits <= 64) as i64;
    };
    if[radix == 8] {
        return (digits < 22 || (digits == 22 && first <= 1)) as i64;
    };
    if[digits < 20] {
        return 1;
    };
    if[digits > 20] {
        return 0;
    };
    return digits_le[buf_data[b], "18446744073709551615", 20];
}

// two n-digit decimal strings: a <= lim
export func digits_le[a: i64, lim_text: cstr, n: i64] return[i64] {
    expr lim   = cstr_addr[lim_text];
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr x = byte_at[a, i];
        expr y = byte_at[lim, i];
        if[x < y] {
            return 1;
        };
        if[x > y] {
            return 0;
        };
    };
    return 1;
}

// @fieldNames[S] (book 22.5): ["f1", "f2", ...] as array[str, N]
export func check_field_names[n: i64, args: i64, want: i64] return[i64] {
    @unsafe {
        expr t = resolve_type[args];
        if[as_ty[t].kind != TY_STORE || as_ty[t].c == 0] {
            sem_actual[t];
            zork_reason["fieldnames-store"];
            sem_err[
                "S007",
                args,
                msg_types["@fieldNames needs a store, not ", t, "", ty_void[], ""],
            ];
            return set_ty[n, ty_error[]];
        };
        expr head  = fe_alloc[8];
        mut m: i64 = node_c[as_ty[t].c];
        limit[m != 0] {
            if[node_kind[m] == N_FIELD] {
                expr sn = node_clone[n];
                node_set_next[sn, 0];
                make_str_lit[sn, cstr_at[field_name[m]], field_name_len[m]];
                list_append[head, sn];
            };
            set m = node_next[m];
        };
        expr nxt                           = node_next[n];
        set deref[bitcast[n, rawptr], i64] = N_ARRAYLIT;
        apply_set_callee[n, deref[bitcast[head, rawptr], i64]];
        apply_set_args[n, 0];
        node_set_e[n, 0];
        node_set_f[n, 0];
        node_set_next[n, nxt];
        return check_expr[n, want];
    };
}

// @typeName[v]: the name of v's type, as a str (book 22.5); in a generic
// body, the bound type's name (ProcError, not E)
export func check_type_name[n: i64, args: i64, want: i64] return[i64] {
    if[node_next[args] != 0] {
        zork_ref["22.5"];
        sem_err["S007", args, "@typeName takes one value: @typeName[v]"];
        return set_ty[n, ty_error[]];
    };
    mut t: i64 = 0;
    if[node_kind[args] == N_IDENT && gbind_find[ident_name[args], ident_name_len[args]] != 0] {
        set t = gbind_find[ident_name[args], ident_name_len[args]];
    } elif[is_type_expr[args] == 1] {
        set t = resolve_type[args];
    } else {
        set t = check_value[args, 0];
    };
    if[as_ty[t].kind == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    if[as_ty[t].kind == TY_TYPE && gen_checking[] == 1] {
        // a type value a generator holds: its name is known when it runs
        @unsafe {
            set deref[bitcast[n, rawptr], i64] = N_MEMBER;
        };
        member_set_object[n, args];
        member_set_name[n, cstr_addr["name"]];
        member_set_name_len[n, 4];
        return check_expr[n, want];
    };
    expr tn = ty_name[t];
    make_str_lit[n, tn, cstr_len[tn]];
    return check_expr[n, want];
}

// @tagName[v]: the variant name of an enum, errset or union value, as a
// str (book 22.5). Rewritten to ["A", "B", ...][v.tag]; the table is
// indexed by the variant's tag, so aliases share their variant's name.
export func check_tag_name[n: i64, args: i64, want: i64] return[i64] {
    @unsafe {
        if[node_next[args] != 0] {
            zork_ref["22.5"];
            zork_reason["tagname-union"];
            sem_err["S007", args, "@tagName takes one value: @tagName[v]"];
            return set_ty[n, ty_error[]];
        };
        expr t = check_value[args, 0];
        if[as_ty[t].kind == TY_ERROR] {
            return set_ty[n, ty_error[]];
        };
        if[as_ty[t].kind != TY_UNION] {
            sem_actual[t];
            zork_ref["22.5"];
            zork_reason["tagname-union"];
            sem_err[
                "S007",
                args,
                msg_types["@tagName needs an enum, errset or union value, not ", t, "", ty_void[], ""],
            ];
            return set_ty[n, ty_error[]];
        };
        // one slot per tag, 0 .. the largest VIDX
        mut top: i64 = 0;
        mut v: i64   = as_ty[t].a;
        limit[v != 0] {
            if[as_variant[v].discriminant > top] {
                set top = as_variant[v].discriminant;
            };
            set v = as_variant[v].next;
        };
        expr slots = fe_alloc[(top +% 1) *% 8];
        mut i: i64 = 0;
        limit[i <= top][i +%= 1] {
            set deref[bitcast[slots +% i *% 8, rawptr], i64] = 0;
        };
        set v = as_ty[t].a;
        limit[v != 0] {
            expr ix = as_variant[v].discriminant;
            if[deref[bitcast[slots +% ix *% 8, rawptr], i64] == 0] {
                expr sn = node_clone[n];
                node_set_next[sn, 0];
                if[as_variant[v].name != 0] {
                    make_str_lit[
                        sn,
                        cstr_at[as_variant[v].name],
                        as_variant[v].len,
                    ];
                } else {
                    expr tn = ty_name[as_variant[v].payload];
                    make_str_lit[sn, tn, cstr_len[tn]];
                };
                set deref[bitcast[slots +% ix *% 8, rawptr], i64] = sn;
            };
            set v = as_variant[v].next;
        };
        expr head = fe_alloc[8];
        set i     = 0;
        limit[i <= top][i +%= 1] {
            mut sn: i64 = deref[bitcast[slots +% i *% 8, rawptr], i64];
            if[sn == 0] {
                set sn = fe_alloc[NODE_SIZE];
                node_copy[sn, n];
                node_set_next[sn, 0];
                make_str_lit[sn, "?", 1];
            };
            list_append[head, sn];
        };
        expr arr                             = node_clone[n];
        set deref[bitcast[arr, rawptr], i64] = N_ARRAYLIT;
        apply_set_callee[arr, deref[bitcast[head, rawptr], i64]];
        apply_set_args[arr, 0];
        node_set_e[arr, 0];
        node_set_f[arr, 0];
        node_set_next[arr, 0];
        // v.tag (args is already checked; the member check reuses its type)
        expr mem                             = node_clone[n];
        set deref[bitcast[mem, rawptr], i64] = N_MEMBER;
        node_set_a[mem, cstr_at[args]];
        node_set_b[mem, "tag"];
        node_set_c[mem, 3];
        node_set_d[mem, 0];
        node_set_e[mem, 0];
        node_set_f[mem, 0];
        node_set_next[mem, 0];
        node_set_ty[mem, 0];
        apply_set_callee[n, arr];
        apply_set_args[n, mem];
        node_set_ty[n, 0];
        return check_expr[n, want];
    };
}

// @hasOp[T, "name"]: does store T declare op name? (book 21.7). A
// compile-time bool, so `if[@hasOp[T, "fix"]] { ... }` in a generic body
// keeps only the taken branch for each instance.
export func check_has_op[n: i64, args: i64] return[i64] {
    @unsafe {
        expr nm = node_next[args];
        if[nm == 0 || node_kind[nm] != N_STR || node_b[nm] < 2 || node_next[nm] != 0] {
            zork_ref["22.5"];
            zork_reason["hasop-args"];
            sem_err["S007", args, "@hasOp takes a type and an op name: @hasOp[T, \"name\"]"];
            return set_ty[n, ty_error[]];
        };
        expr t = resolve_type[args];
        if[as_ty[t].kind == TY_ERROR] {
            return set_ty[n, ty_error[]];
        };
        mut found: i64 = 0;
        if[as_ty[t].kind == TY_STORE && as_ty[t].c != 0] {
            mut m: i64 = node_c[as_ty[t].c];
            limit[m != 0 && found == 0] {
                if[node_kind[m] == N_OPDECL && node_b[m] == node_b[nm] -% 2 && mem_eq[node_a[m], node_b[m], cstr_at[node_a[nm] +% 1], node_b[m]] == 1] {
                    set found = 1;
                };
                set m = node_next[m];
            };
        };
        expr nxt                           = node_next[n];
        set deref[bitcast[n, rawptr], i64] = N_BOOL;
        node_set_a[n, cstr_at[found]];
        node_set_b[n, cstr_at[0]];
        node_set_c[n, 0];
        node_set_ty[n, 0];
        node_set_next[n, nxt];
        return check_expr[n, 0];
    };
}

// the compiler intrinsics of book 21.7 / 22.10; 0 when n is not one
export func check_intrinsic[n: i64, want: i64] return[i64] {
    @unsafe {
        expr callee = apply_callee[n];
        expr args   = apply_args[n];
        if[node_kind[callee] == N_APPLY] {
            // @fits[T][x]: does the constant x fit T?
            expr an = apply_callee[callee];
            if[range_is[node_a[an], node_b[an], "@fits"] == 0 || args == 0] {
                return 0;
            };
            expr ft = resolve_type[apply_args[callee]];
            check_value[args, 0];
            if[eval_const[args] == 0] {
                sem_err["S052", args, "@fits needs a compile-time value"];
                return set_ty[n, ty_error[]];
            };
            mut fits: i64 = 1;
            if[as_ty[ft].kind == TY_INT && as_ty[ft].a <= 64] {
                set fits = int_fits[
                    sema_const_value[],
                    as_ty[ft].a,
                    as_ty[ft].b,
                ];
            };
            expr nxt                           = node_next[n];
            set deref[bitcast[n, rawptr], i64] = N_BOOL;
            apply_set_callee[n, fits];
            node_set_f[n, 0];
            node_set_next[n, nxt];
            return check_expr[n, want];
        };
        expr cn = node_a[callee];
        expr cl = node_b[callee];
        if[range_is[cn, cl, "@insert"] == 1] {
            // @insert[gen[...]] (book 22.15): the generator's expression
            if[args == 0 || node_next[args] != 0 || gen_call_target[args] == 0] {
                sem_err["S062", n, "@insert takes one generator call"];
                return set_ty[n, ty_error[]];
            };
            expr inx = node_next[n];
            node_copy[n, args];
            node_set_next[n, inx];
            node_set_f[n, AK_INSERT];
            return check_expr[n, want];
        };
        if[range_is[cn, cl, "@decls"] == 1 && args == 0] {
            // @decls[] (book 22.16): the module's declarations as code
            return check_decls_value[n];
        };
        if[(range_is[cn, cl, "@make_store"] == 1 || range_is[cn, cl, "@make_enum"] == 1) && gen_checking[] == 1] {
            // @make_store[name, fields] / @make_enum[name, names] in a
            // generator (book 22.15.6): a declaration, as code
            return check_make_value[n];
        };
        if[range_is[cn, cl, "@list"] == 1 && gen_checking[] == 1 && args != 0] {
            // @list[T] (book 22.15.7): an empty compile-time list
            node_set_f[n, AK_CODE];
            return set_ty[n, ty_list[resolve_type[args]]];
        };
        if[range_is[cn, cl, "@field"] == 1 && gen_checking[] == 1] {
            // @field[name, T] (book 22.15.6): one store field, as code
            return check_field_value[n, args];
        };
        if[range_is[cn, cl, "@fields"] == 1 && args != 0] {
            // @fields[T] (book 22.15.5): each field of the store as code
            return check_fields_value[n, args];
        };
        if[range_is[cn, cl, "@syntax"] == 1 && gen_checking[] == 1] {
            // @syntax[x] in a generator: the declaration as code (22.7)
            return check_syntax_value[n, args];
        };
        if[range_is[cn, cl, "@compileLog"] == 1] {
            // print at compile time (book 22.10). Inside a comptime
            // function (a generator, a listener) the values exist only when
            // it runs, so it prints then (features/comptime/eval: AK_CLOG)
            expr cfn = gget_G_fn[];
            if[cfn != 0 && (node_flags[cfn] & F_COMPTIME) != 0] {
                mut ca: i64 = args;
                limit[ca != 0][ca = node_next[ca]] {
                    check_value[ca, 0];
                };
                node_set_f[n, AK_CLOG];
                return set_ty[n, ty_void[]];
            };
            err_cstr["[Zork][CompileLog] "];
            mut a: i64 = args;
            limit[a != 0] {
                check_value[a, 0];
                if[node_kind[a] == N_STR && node_b[a] >= 2] {
                    err_mem[str_token[a] +% 1, str_token_len[a] -% 2];
                } elif[eval_const[a] == 1] {
                    err_int[sema_const_value[]];
                } else {
                    err_cstr["<run-time value>"];
                };
                set a = node_next[a];
                if[a != 0] {
                    err_cstr[" "];
                };
            };
            err_cstr["\n"];
            return set_ty[n, ty_void[]];
        };
        if[range_is[cn, cl, "@line"] == 1] {
            expr lb = buf_new[24];
            buf_int[lb, node_pos[n] >> 24];
            fold_int_text[n, cstr_at[buf_cstr_copy[lb]], 0];
            return check_expr[n, want];
        };
        if[range_is[cn, cl, "@file"] == 1] {
            expr fp: cstr = cstr_at[zork_source_path[node_src[n]]];
            make_str_lit[n, fp, cstr_len[fp]];
            return check_expr[n, want];
        };
        if[range_is[cn, cl, "@zork"] == 1] {
            // a compile-time diagnostic (book 23.21, features/zork/check)
            return set_ty[n, zork_lang_raise[n, args]];
        };
        if[range_is[cn, cl, "@embedFile"] == 1] {
            return check_embed[n, args, want];
        };
        if[range_is[cn, cl, "@tagName"] == 1 && args != 0] {
            return check_tag_name[n, args, want];
        };
        if[range_is[cn, cl, "@typeName"] == 1 && args != 0] {
            return check_type_name[n, args, want];
        };
        if[range_is[cn, cl, "@hasOp"] == 1 && args != 0] {
            return check_has_op[n, args];
        };
        if[range_is[cn, cl, "@fieldNames"] == 1 && args != 0] {
            return check_field_names[n, args, want];
        };
        mut which: i64 = 0;
        if[range_is[cn, cl, "@widthOf"] == 1] {
            set which = 1;
        } elif[range_is[cn, cl, "@minVal"] == 1] {
            set which = 2;
        } elif[range_is[cn, cl, "@maxVal"] == 1] {
            set which = 3;
        };
        if[which == 0 || args == 0] {
            return 0;
        };
        expr t = resolve_type[args];
        if[as_ty[t].kind == TY_ERROR] {
            return set_ty[n, ty_error[]];
        };
        mut bits: i64 = ty_size[t] *% 8;
        mut sgn: i64  = 0;
        if[as_ty[t].kind == TY_INT] {
            set bits = as_ty[t].a;
            set sgn  = as_ty[t].b;
        } elif[as_ty[t].kind == TY_BOOL] {
            set bits = 1;
        } elif[as_ty[t].kind == TY_CHAR] {
            set bits = 32;
        } elif[which != 1] {
            sem_actual[t];
            zork_reason["minmax-int"];
            sem_err[
                "S007",
                args,
                msg_types["@minVal / @maxVal need an integer type, not ", t, "", ty_void[], ""],
            ];
            return set_ty[n, ty_error[]];
        };
        if[which == 1] {
            expr wb = buf_new[24];
            buf_int[wb, bits];
            fold_int_text[n, cstr_at[buf_cstr_copy[wb]], 0];
        } elif[which == 2] {
            if[sgn == 0] {
                fold_int_text[n, "0", 0];
            } elif[bits == 64] {
                // -2^63 has no literal: -(2^63 - 1) - 1
                expr nxt   = node_next[n];
                expr inner = node_clone[n];
                node_set_next[inner, 0];
                fold_int_text[inner, "9223372036854775807", 1];
                expr one = node_clone[n];
                node_set_next[one, 0];
                fold_int_text[one, "1", 0];
                set deref[bitcast[n, rawptr], i64] = N_BINARY;
                apply_set_callee[n, T_MINUS];
                apply_set_args[n, inner];
                node_set_c[n, one];
                node_set_d[n, 0];
                node_set_e[n, 0];
                node_set_f[n, 0];
                node_set_ty[n, 0];
                node_set_next[n, nxt];
            } else {
                // -(2^(bits-1)) = -((2^(bits-1) - 1) + 1)
                expr mt = pow2_minus1_text[bits -% 1];
                expr mb = buf_new[64];
                buf_cstr[mb, mt];
                fold_int_text[n, inc_text[buf_cstr_copy[mb]], 1];
            };
        } else {
            mut mx: i64 = bits;
            if[sgn == 1] {
                set mx = bits -% 1;
            };
            fold_int_text[n, pow2_minus1_text[mx], 0];
        };
        return check_expr[n, want];
    };
}

// S004 for a comparison of two types that do not unify, with the usual fix
export func compare_err[n: i64, lt: i64, rt: i64] {
    mut hint: i64 = cstr_addr[""];
    if[(ty_is_byte[lt] == 1 && as_ty[rt].kind == TY_CHAR) || (as_ty[lt].kind == TY_CHAR && ty_is_byte[rt] == 1)] {
        set hint = cstr_addr[": a str element is a byte, so compare it with a byte literal (b'x'), or convert with `as char`"];
    } elif[as_ty[lt].kind == TY_INT && as_ty[rt].kind == TY_INT && as_ty[lt].b != as_ty[rt].b] {
        zork_ref["3.3.2"];
        set hint = cstr_addr[": signedness never changes implicitly, so convert one side with `as`"];
    } elif[(as_ty[lt].kind == TY_UNION && as_ty[rt].kind == TY_NULL) || (as_ty[lt].kind == TY_NULL && as_ty[rt].kind == TY_UNION)] {
        zork_fix["Test for presence with match: match x { null => {}, _ => {}, };"];
    };
    sem_types[lt, rt];
    sem_err["S004", n, msg_types["Cannot compare ", lt, " with ", rt, cstr_at[hint]]];
}

// u8, the type of a str element and of a byte literal b'x'
export func ty_is_byte[t: i64] return[i64] {
    if[as_ty[t].kind == TY_INT && as_ty[t].a == 8 && as_ty[t].b == 0] {
        return 1;
    };
    return 0;
}

// shared state: reads of G_isolated from other modules
export func gget_G_isolated[] return[i64] {
    return G_isolated;
}

export func gset_G_isolated[v: i64] {
    set G_isolated = v;
}

// shared state: reads of G_fn_mark from other modules
export func gget_G_fn_mark[] return[i64] {
    return G_fn_mark;
}

export func gset_G_fn_mark[v: i64] {
    set G_fn_mark = v;
}

// may a list of a's elements take b's (the same type, or a literal that
// fits a number)?
export func list_elems_join[a: i64, b: i64] return[i64] {
    @unsafe {
        if[a == b] {
            return 1;
        };
        expr bk = deref[bitcast[b, rawptr], i64];
        if[(bk == TY_ULIT || bk == TY_FLIT) && ty_is_numeric[a] == 1] {
            return 1;
        };
        return 0;
    };
}

// a name that is a type parameter of the instance being checked (and not
// shadowed by a value): `T` in `if[T == f64]` is a type, not a variable
export func is_gparam_ident[x: i64] return[i64] {
    if[x == 0 || node_kind[x] != N_IDENT] {
        return 0;
    };
    if[gbind_find[ident_name[x], ident_name_len[x]] == 0 || sym_some[lookup[ident_name[x], ident_name_len[x], gget_G_fn_mark[]]]] {
        return 0;
    };
    return 1;
}

// does unchecked condition c compare a type parameter (T == f64, T != u)
// through !, && and ||? Checking folds those to bool literals
export func has_gparam_compare[c: i64] return[i64] {
    if[c == 0] {
        return 0;
    };
    if[node_kind[c] == N_UNARY && unary_operator[c] == T_BANG] {
        return has_gparam_compare[unary_operand[c]];
    };
    if[node_kind[c] == N_BINARY && (binary_operator[c] == T_ANDAND || binary_operator[c] == T_OROR)] {
        if[has_gparam_compare[binary_lhs[c]] == 1] {
            return 1;
        };
        return has_gparam_compare[binary_rhs[c]];
    };
    if[node_kind[c] == N_BINARY && (binary_operator[c] == T_EQEQ || binary_operator[c] == T_NE) && (is_gparam_ident[binary_lhs[c]] == 1 || is_gparam_ident[binary_rhs[c]] == 1)] {
        return 1;
    };
    return 0;
}
