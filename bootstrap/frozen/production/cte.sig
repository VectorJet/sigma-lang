// compiler/production/cte.sig — compile-time execution (book ch. 21, 22.1-22.2): an
// interpreter for the pure subset of Sigma over the checked AST.
//
// Work arrives from sema as pending items, run once every body is checked:
//   1  a const whose initializer calls a function (or holds a comptime
//      block): its value is computed and the initializer becomes a literal
//   2  a comptime { ... } expression inside a function: folded to a literal
//   3  a comptime { ... } statement: run for its effects (none yet)
//   4  a call to a comptime func: folded, or S060
//
// Values are arbitrary-precision integers (bigint.sig; bool and char as
// integers), as the book's CTV_Int is: a result is range-checked only when
// it materializes into a typed slot. The other CTVs of book 21.1 are boxed
// records told apart by their first word (a bigint's is its sign, 0 or 1):
//   [CV_FLOAT, bits]                    an f64 (exact IEEE arithmetic)
//   [CV_STR, data, len]                 a str
//   [CV_AGG, store type, n, fields...]  a store instance (or a payload tuple)
//   [CV_UNION, union type, variant, payload]

declare op[cte_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text

// IEEE double arithmetic on bit patterns (book 21.1: CTV_Float is an f64)
cf_add:
    movq xmm0, rdi
    movq xmm1, rsi
    addsd xmm0, xmm1
    movq rax, xmm0
    ret
cf_sub:
    movq xmm0, rdi
    movq xmm1, rsi
    subsd xmm0, xmm1
    movq rax, xmm0
    ret
cf_mul:
    movq xmm0, rdi
    movq xmm1, rsi
    mulsd xmm0, xmm1
    movq rax, xmm0
    ret
cf_div:
    movq xmm0, rdi
    movq xmm1, rsi
    divsd xmm0, xmm1
    movq rax, xmm0
    ret
// -1 less, 0 equal, 1 greater, 2 unordered
cf_cmp:
    movq xmm0, rdi
    movq xmm1, rsi
    ucomisd xmm0, xmm1
    jp .unord
    jb .less
    ja .greater
    xor eax, eax
    ret
.less:
    mov rax, -1
    ret
.greater:
    mov eax, 1
    ret
.unord:
    mov eax, 2
    ret
cf_from_int:
    cvtsi2sd xmm0, rdi
    movq rax, xmm0
    ret
cf_to_int:
    movq xmm0, rdi
    cvttsd2si rax, xmm0
    ret
// round to f32 and back
cf_round32:
    movq xmm0, rdi
    cvtsd2ss xmm0, xmm0
    cvtss2sd xmm0, xmm0
    movq rax, xmm0
    ret
};

extern func[cf_add(a[int], b[int])] return[int];
extern func[cf_sub(a[int], b[int])] return[int];
extern func[cf_mul(a[int], b[int])] return[int];
extern func[cf_div(a[int], b[int])] return[int];
extern func[cf_cmp(a[int], b[int])] return[int];
extern func[cf_from_int(a[int])] return[int];
extern func[cf_to_int(a[int])] return[int];
extern func[cf_round32(a[int])] return[int];

const[int][CV_FLOAT] = 77;
const[int][CV_STR] = 78;
const[int][CV_AGG] = 79;
const[int][CV_UNION] = 80;

const[int][CTE_MAX_DEPTH] = 1024;      // book 21.3 (-Z cte-depth=N)
const[int][CTE_MAX_OPS] = 10000000;    // book 21.3: per module (-Z cte-ops=N)
const[int][CTE_ENV_CAP] = 65536;

expr[G_cte_env] = 0;     // [binding, value] entries
expr[G_cte_n] = 0;
expr[G_cte_base] = 0;    // the first entry of the current call
expr[G_cte_depth] = 0;
expr[G_cte_ops] = 0;      // per module id (1024): the operations each module's evaluations ran
expr[G_cte_mod] = 0;      // the module the running evaluation is charged to
expr[G_cte_maxops] = 0;   // -Z cte-ops=N, else CTE_MAX_OPS
expr[G_cte_maxdepth] = 0; // -Z cte-depth=N, else CTE_MAX_DEPTH
expr[G_cte_failed] = 0;
expr[G_cte_v] = 0;       // the value of the last expression
expr[G_cte_sig] = 0;     // control: 0 next, 1 return, 2 break, 3 continue
expr[G_cte_ret] = 0;
expr[G_cte_mut] = 0;     // 1 inside comptime code: local mutation and loops
expr[G_cte_rtcode] = 0;  // the code for "depends on a runtime value"
expr[G_cte_pend] = 0;    // pending items: [kind, node, symbol]
expr[G_cte_pendcap] = 0;
expr[G_cte_envcap] = 0;
expr[G_cte_npend] = 0;

// ── pending work (from sema) ────────────────────────────────────────────

declare func[cte_defer(kind[int], n[ptr], s[ptr])] return[void] {
    if[G_cte_pend == 0] {
        op set[G_cte_pend] = fe_alloc[4096 * 24];
        op set[G_cte_pendcap] = 4096;
    };
    if[G_cte_npend >= G_cte_pendcap] {
        op set[G_cte_pend] = fe_grow[G_cte_pend, G_cte_pendcap * 24];
        op set[G_cte_pendcap] = G_cte_pendcap * 2;
    };
    op set[qword[G_cte_pend + G_cte_npend * 24]] = kind;
    op set[qword[G_cte_pend + G_cte_npend * 24 + 8]] = n;
    op set[qword[G_cte_pend + G_cte_npend * 24 + 16]] = s;
    op set[G_cte_npend] += 1;
}

// does evaluating n need the interpreter (a call or a comptime block)?
declare func[cte_needs(n[ptr])] return[int] {
    if[n == 0] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_APPLY || k == N_COMPTIME] {
        return 1;
    };
    if[k == N_BINARY] {
        if[cte_needs[qword[n + NB]] == 1 || cte_needs[qword[n + NC]] == 1] {
            return 1;
        };
        return 0;
    };
    if[k == N_UNARY] {
        return cte_needs[qword[n + NB]];
    };
    if[k == N_AS || k == N_EVALEXPR] {
        return cte_needs[qword[n + NA]];
    };
    return 0;
}

// ── failure ─────────────────────────────────────────────────────────────

expr[G_cte_quiet] = 0;   // 1: a failure only means "not provable here"

declare func[cte_fail(code[ptr], n[ptr], msg[ptr])] return[int] {
    if[G_cte_failed == 0 && G_cte_quiet == 0] {
        eval sem_err[code, n, msg];
    };
    op set[G_cte_failed] = 1;
    return 0;
}

// one operation, charged to the module that started the evaluation: the
// budget is per module (book 21.3), whatever its comptime is split into
declare func[cte_tick(n[ptr])] return[int] {
    if[G_cte_ops == 0] {
        op set[G_cte_ops] = fe_alloc[1024 * 8];
    };
    expr[slot] = G_cte_ops + G_cte_mod * 8;
    op set[qword[slot]] = qword[slot] + 1;
    if[qword[slot] > cte_max_ops[]] {
        expr[b] = buf_new[96];
        eval buf_cstr[b, "Compile-time evaluation exceeded the operation budget of module "];
        eval buf_cstr[b, sema_module_name[G_cte_mod]];
        eval buf_cstr[b, " ("];
        eval buf_int[b, cte_max_ops[]];
        eval buf_cstr[b, "; -Z cte-ops=N)"];
        return cte_fail["S053", n, buf_cstr_copy[b]];
    };
    return 1;
}

declare func[cte_max_ops()] return[int] {
    if[G_cte_maxops > 0] {
        return G_cte_maxops;
    };
    return CTE_MAX_OPS;
}

declare func[cte_max_depth()] return[int] {
    if[G_cte_maxdepth > 0] {
        return G_cte_maxdepth;
    };
    return CTE_MAX_DEPTH;
}

// -Z cte-ops=N (1) / -Z cte-depth=N (2)
declare func[cte_set_limit(which[int], v[int])] return[void] {
    if[which == 1] {
        op set[G_cte_maxops] = v;
    } else {
        op set[G_cte_maxdepth] = v;
    };
}

// ── the environment ─────────────────────────────────────────────────────

declare func[cte_bind(s[ptr], v[int])] return[void] {
    if[G_cte_n >= G_cte_envcap] {
        op set[G_cte_env] = fe_grow[G_cte_env, G_cte_envcap * 16];
        op set[G_cte_envcap] = G_cte_envcap * 2;
    };
    op set[qword[G_cte_env + G_cte_n * 16]] = s;
    op set[qword[G_cte_env + G_cte_n * 16 + 8]] = v;
    op set[G_cte_n] += 1;
}

// the entry of binding s in the current call, or 0
declare func[cte_slot(s[ptr])] return[ptr] {
    mut expr[i] = G_cte_n - 1;
    limit[][i >= G_cte_base][i -= 1] {
        if[qword[G_cte_env + i * 16] == s] {
            return G_cte_env + i * 16;
        };
    };
    return 0;
}

// ── expressions ─────────────────────────────────────────────────────────

declare func[cte_wide(n[ptr])] return[int] {
    return cte_fail["S053", n, "Compile-time evaluation produced an integer too large to represent (over a million bits)"];
}

declare func[cte_bool(c[bool])] return[int] {
    if[c] {
        op set[G_cte_v] = bi_from[1];
    } else {
        op set[G_cte_v] = bi_from[0];
    };
    return 1;
}

declare func[cte_true()] return[int] {
    if[cv_kind[G_cte_v] != 0] {
        return 1;
    };
    return 1 - bi_is_zero[G_cte_v];
}

// a small non-negative operand (a shift count or an exponent)
declare func[cte_small(n[ptr], v[ptr])] return[int] {
    if[qword[v] == 1 || bi_bits[v] > 20] {
        eval cte_fail["P031", n, "A shift count or exponent must be between 0 and 2^20 at compile time"];
        return 0 - 1;
    };
    return bi_to_i64[v];
}

// a wrapping operator's result, reduced to its type's width
declare func[cte_wrap(v[ptr], t[ptr])] return[ptr] {
    if[t == 0 || qword[t] != TY_INT] {
        return v;
    };
    expr[bits] = qword[t + TA];
    expr[m] = bi_pow2[bits];
    mut expr[q] = bi_divmod[v, m];
    mut expr[rr] = bi_rem[];
    if[qword[rr] == 1] {
        op set[rr] = bi_add[rr, m];
    };
    if[qword[t + TB] == 1 && bi_cmp[rr, bi_pow2[bits - 1]] >= 0] {
        op set[rr] = bi_sub[rr, m];
    };
    return rr;
}

declare func[cte_binary(n[ptr])] return[int] {
    expr[o] = qword[n + NA];
    if[o == T_ANDAND || o == T_OROR] {
        if[cte_expr[qword[n + NB]] == 0] {
            return 0;
        };
        if[(o == T_ANDAND && cte_true[] == 0) || (o == T_OROR && cte_true[] == 1)] {
            return 1;
        };
        if[cte_expr[qword[n + NC]] == 0] {
            return 0;
        };
        return cte_bool[cte_true[] == 1];
    };
    if[cte_expr[qword[n + NB]] == 0] {
        return 0;
    };
    expr[l] = G_cte_v;
    if[cte_expr[qword[n + NC]] == 0] {
        return 0;
    };
    expr[r] = G_cte_v;
    return cte_apply_op[n, o, l, r];
}

// l o r, exact
declare func[cte_apply_op(n[ptr], o[int], l[ptr], r[ptr])] return[int] {
    expr[lk] = cv_kind[l];
    expr[rk] = cv_kind[r];
    if[lk == CV_FLOAT || rk == CV_FLOAT] {
        return cte_float_op[n, o, l, r];
    };
    if[lk == CV_STR && rk == CV_STR] {
        expr[same] = mem_eq[qword[l + 8], qword[l + 16], qword[r + 8], qword[r + 16]];
        if[o == T_EQEQ] { return cte_bool[same == 1]; };
        if[o == T_NE] { return cte_bool[same == 0]; };
        return cte_fail["P031", n, "Strings compare with == and != at compile time"];
    };
    if[lk != 0 || rk != 0] {
        return cte_fail["P031", n, "This operator does not apply to these compile-time values"];
    };
    if[o == T_PLUS || o == T_PLUSW] {
        op set[G_cte_v] = bi_add[l, r];
        if[o == T_PLUSW] {
            op set[G_cte_v] = cte_wrap[G_cte_v, qword[n + NTY]];
        };
        return 1;
    };
    if[o == T_MINUS || o == T_MINUSW] {
        op set[G_cte_v] = bi_sub[l, r];
        if[o == T_MINUSW] {
            op set[G_cte_v] = cte_wrap[G_cte_v, qword[n + NTY]];
        };
        return 1;
    };
    if[o == T_STAR || o == T_STARW] {
        op set[G_cte_v] = bi_mul[l, r];
        if[o == T_STARW] {
            op set[G_cte_v] = cte_wrap[G_cte_v, qword[n + NTY]];
        };
        return 1;
    };
    if[o == T_SLASH || o == T_PERCENT] {
        if[bi_is_zero[r] == 1] {
            return cte_fail["P031", n, "Compile-time evaluation failed: division by zero"];
        };
        expr[q] = bi_divmod[l, r];
        if[o == T_SLASH] {
            op set[G_cte_v] = q;
        } else {
            op set[G_cte_v] = bi_rem[];
        };
        return 1;
    };
    if[o == T_CARET] {
        expr[e] = cte_small[n, r];
        if[e < 0] {
            return 0;
        };
        expr[pw] = bi_pow[l, e];
        if[pw == 0] {
            return cte_wide[n];
        };
        op set[G_cte_v] = pw;
        return 1;
    };
    if[o == T_AMP] { op set[G_cte_v] = bi_bitwise[l, r, 1]; return 1; };
    if[o == T_PIPE] { op set[G_cte_v] = bi_bitwise[l, r, 2]; return 1; };
    if[o == T_XOR] { op set[G_cte_v] = bi_bitwise[l, r, 3]; return 1; };
    if[o == T_SHL || o == T_SHR] {
        expr[k] = cte_small[n, r];
        if[k < 0] {
            return 0;
        };
        if[o == T_SHL] {
            op set[G_cte_v] = bi_shl[l, k];
        } else {
            op set[G_cte_v] = bi_shr[l, k];
        };
        return 1;
    };
    expr[c] = bi_cmp[l, r];
    if[o == T_EQEQ] { return cte_bool[c == 0]; };
    if[o == T_NE] { return cte_bool[c != 0]; };
    if[o == T_LT] { return cte_bool[c < 0]; };
    if[o == T_GT] { return cte_bool[c > 0]; };
    if[o == T_LE] { return cte_bool[c <= 0]; };
    if[o == T_GE] { return cte_bool[c >= 0]; };
    return cte_fail["P031", n, "This operator is not supported in compile-time evaluation yet"];
}

declare func[cte_unary(n[ptr])] return[int] {
    if[cte_expr[qword[n + NB]] == 0] {
        return 0;
    };
    expr[o] = qword[n + NA];
    if[cv_kind[G_cte_v] == CV_FLOAT && o == T_MINUS] {
        op set[G_cte_v] = cv_float[qword[G_cte_v + 8] ^ (0 - 9223372036854775807 - 1)];
        return 1;
    };
    if[cv_kind[G_cte_v] != 0] {
        return cte_fail["P031", n, "This operator does not apply to this compile-time value"];
    };
    if[o == T_MINUS || o == T_MINUSW] {
        op set[G_cte_v] = bi_neg[G_cte_v];
        return 1;
    };
    if[o == T_TILDE] {
        op set[G_cte_v] = bi_sub[bi_neg[G_cte_v], bi_from[1]];
        return 1;
    };
    if[o == T_BANG] {
        return cte_bool[cte_true[] == 0];
    };
    return cte_fail["P031", n, "This operator is not supported in compile-time evaluation yet"];
}

// a const symbol's value, computing it on first use
declare func[cte_const(s[ptr], n[ptr])] return[int] {
    if[qword[s + SKNOWN] == 1] {
        op set[G_cte_v] = bi_from[qword[s + SVAL]];
        return 1;
    };
    expr[d] = qword[s + SDECL];
    if[d == 0 || qword[d + ND] == 0] {
        return cte_fail[G_cte_rtcode, n, "This constant has no compile-time value"];
    };
    if[G_cte_depth >= cte_max_depth[]] {
        return cte_fail["S053", n, "Compile-time evaluation exceeded its recursion limit (1024; -Z cte-depth=N)"];
    };
    op set[G_cte_depth] += 1;
    expr[save_base] = G_cte_base;
    op set[G_cte_base] = G_cte_n;
    expr[ok] = cte_expr[qword[d + ND]];
    op set[G_cte_base] = save_base;
    op set[G_cte_depth] -= 1;
    if[ok == 1 && cv_kind[G_cte_v] == 0 && bi_fits[G_cte_v, 64, 1] == 1] {
        op set[qword[s + SVAL]] = bi_to_i64[G_cte_v];
        op set[qword[s + SKNOWN]] = 1;
    };
    return ok;
}

declare func[cte_ident(n[ptr], s[ptr])] return[int] {
    if[s == 0] {
        return cte_fail[G_cte_rtcode, n, "This name has no compile-time value"];
    };
    if[qword[s] == SK_CONST] {
        expr[cs] = cte_slot[s];
        if[cs != 0] {
            op set[G_cte_v] = qword[cs + 8];
            return 1;
        };
        return cte_const[s, n];
    };
    if[qword[s] == SK_LOCAL || qword[s] == SK_PARAM] {
        expr[en] = cte_slot[s];
        if[en != 0] {
            op set[G_cte_v] = qword[en + 8];
            return 1;
        };
    };
    return cte_fail[G_cte_rtcode, n, msg_name["Compile-time evaluation depends on the run-time value of '", qword[s + SNAME], qword[s + SLEN], "'"]];
}

// a numeric conversion: the value must fit the target (book 7.x)
declare func[cte_as(n[ptr])] return[int] {
    if[cte_expr[qword[n + NA]] == 0] {
        return 0;
    };
    expr[t] = qword[n + NTY];
    expr[vk] = cv_kind[G_cte_v];
    if[t != 0 && (qword[t] == TY_F64 || qword[t] == TY_F32)] {
        // to a float: exact from an int that fits 64 bits, rounded to f32
        mut expr[fb] = 0;
        if[vk == CV_FLOAT] {
            op set[fb] = qword[G_cte_v + 8];
        } elif[vk == 0 && bi_fits[G_cte_v, 64, 1] == 1] {
            op set[fb] = cf_from_int[bi_to_i64[G_cte_v]];
        } else {
            return cte_fail["P031", n, "This value cannot become a float at compile time"];
        };
        if[qword[t] == TY_F32] {
            op set[fb] = cf_round32[fb];
        };
        op set[G_cte_v] = cv_float[fb];
        return 1;
    };
    if[vk == CV_FLOAT && t != 0 && qword[t] == TY_INT] {
        // a float to an integer: truncated toward zero, and it must fit
        expr[fbits] = qword[G_cte_v + 8];
        expr[big] = cf_from_int[4611686018427387904];
        expr[c1] = cf_cmp[fbits, cf_mul[big, cf_from_int[2]]];
        expr[c2] = cf_cmp[fbits, cf_sub[0, cf_mul[big, cf_from_int[2]]]];
        if[c1 == 2 || c1 >= 0 || c2 < 0] {
            return cte_fail["P031", n, msg_types["The value does not fit ", t, "", ty_void[], ""]];
        };
        op set[G_cte_v] = bi_from[cf_to_int[fbits]];
    } elif[vk != 0] {
        return 1;
    };
    if[t != 0 && qword[t] == TY_INT && bi_fits[G_cte_v, qword[t + TA], qword[t + TB]] == 0] {
        return cte_fail["P031", n, msg_types["The value does not fit ", t, "", ty_void[], ""]];
    };
    if[t != 0 && qword[t] == TY_BOOL] {
        return cte_bool[cte_true[] == 1];
    };
    return 1;
}

declare func[cte_expr(n[ptr])] return[int] {
    if[n == 0 || G_cte_failed == 1] {
        return 0;
    };
    expr[k] = qword[n];
    if[k == N_INT] {
        op set[G_cte_v] = bi_parse[qword[n + NA], qword[n + NB]];
        return 1;
    };
    if[k == N_BOOL] {
        op set[G_cte_v] = bi_from[qword[n + NA]];
        return 1;
    };
    if[k == N_FLOAT] {
        if[cte_parse_float[qword[n + NA], qword[n + NB]] == 0] {
            return cte_fail["P031", n, "This float literal cannot be read at compile time"];
        };
        op set[G_cte_v] = cv_float[G_cte_fbits];
        return 1;
    };
    if[k == N_STR] {
        return cte_string[n];
    };
    if[k == N_NULL] {
        op set[G_cte_v] = bi_from[0];
        return 1;
    };
    if[k == N_MATCH] {
        return cte_match[n, 1];
    };
    if[k == N_MEMBER && qword[n + NF] == AK_FIELD] {
        return cte_field[n];
    };
    if[k == N_MEMBER && qword[n + NF] == AK_LEN] {
        if[cte_expr[qword[n + NA]] == 0] {
            return 0;
        };
        if[cv_kind[G_cte_v] != CV_STR] {
            return cte_fail["P031", n, "len at compile time needs a str"];
        };
        op set[G_cte_v] = bi_from[qword[G_cte_v + 16]];
        return 1;
    };
    if[k == N_MEMBER && qword[n + NF] == AK_VARIANT] {
        op set[G_cte_v] = cv_union[qword[n + NTY], qword[qword[n + NE] + VIDX], 0];
        return 1;
    };
    if[k == N_CHAR || k == N_BYTE] {
        op set[G_cte_v] = bi_from[char_lit_value[n]];
        return 1;
    };
    if[k == N_IDENT] {
        return cte_ident[n, qword[n + NE]];
    };
    if[k == N_MEMBER && (qword[n + NF] == AK_CONSTREF || qword[n + NF] == AK_MODREF)] {
        return cte_ident[n, qword[n + NE]];
    };
    if[k == N_UNARY] {
        return cte_unary[n];
    };
    if[k == N_BINARY] {
        return cte_binary[n];
    };
    if[k == N_AS] {
        return cte_as[n];
    };
    if[k == N_EVALEXPR] {
        return cte_expr[qword[n + NA]];
    };
    if[k == N_COMPTIME] {
        return cte_comptime[n];
    };
    if[k == N_APPLY] {
        expr[ak] = qword[n + NF];
        if[ak == AK_CALL] {
            return cte_call_node[n];
        };
        if[ak == AK_OUT || ak == AK_PRINT || ak == AK_IN || ak == AK_SCAN] {
            return cte_fail["S054", n, "I/O cannot run at compile time"];
        };
        if[ak == AK_SIZEOF] {
            op set[G_cte_v] = bi_from[ty_size[qword[n + NE]]];
            return 1;
        };
        if[ak == AK_INSTANCE] {
            return cte_instance[n];
        };
        if[ak == AK_VARIANT] {
            return cte_variant[n];
        };
        if[ak == AK_INDEX] {
            return cte_index[n];
        };
    };
    return cte_fail["P031", n, "This expression is not supported in compile-time evaluation yet"];
}

// ── calls ───────────────────────────────────────────────────────────────

declare func[cte_call_node(n[ptr])] return[int] {
    if[cte_tick[n] == 0] {
        return 0;
    };
    expr[callee] = qword[n + NA];
    mut expr[s] = 0;
    if[qword[callee] == N_IDENT || qword[callee] == N_MEMBER] {
        op set[s] = qword[callee + NE];
    };
    if[s == 0 || qword[s] != SK_FUNC] {
        return cte_fail["P031", n, "Only direct calls of functions run at compile time"];
    };
    expr[fn] = qword[s + SDECL];
    if[fn != 0 && qword[fn] == N_FUNC] {
        eval sema_ensure_checked[fn];
    };
    if[fn == 0 || qword[fn] != N_FUNC || qword[fn + NE] == 0] {
        return cte_fail["P031", n, "This function has no body to run at compile time"];
    };
    if[(qword[fn + NFLAGS] & F_RAWBODY) != 0] {
        return cte_fail["S054", n, msg_name["'", qword[fn + NA], qword[fn + NB], "' has a @sigil / @asm body and cannot run at compile time"]];
    };
    // the arguments, in the caller's environment
    expr[vals] = fe_alloc[(count_args[qword[n + NB]] + 1) * 8];
    mut expr[cnt] = 0;
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        if[cte_expr[a] == 0] {
            return 0;
        };
        op set[qword[vals + cnt * 8]] = G_cte_v;
        op set[cnt] += 1;
        op set[a] = qword[a + NNEXT];
    };
    if[G_cte_depth >= cte_max_depth[]] {
        return cte_fail["S053", n, "Compile-time evaluation exceeded its recursion limit (1024; -Z cte-depth=N)"];
    };
    // a new frame: the parameters
    expr[save_base] = G_cte_base;
    expr[save_n] = G_cte_n;
    expr[save_mut] = G_cte_mut;
    op set[G_cte_base] = G_cte_n;
    op set[G_cte_depth] += 1;
    if[(qword[fn + NFLAGS] & F_COMPTIME) == 0] {
        op set[G_cte_mut] = 0;
    } else {
        op set[G_cte_mut] = 1;
    };
    mut expr[i] = 0;
    mut expr[p] = qword[fn + NC];
    limit[][p != 0][] {
        mut expr[pv] = bi_from[0];
        if[i < cnt] {
            op set[pv] = qword[vals + i * 8];
        };
        eval cte_bind[qword[p + NE], pv];
        op set[i] += 1;
        op set[p] = qword[p + NNEXT];
    };
    op set[G_cte_sig] = 0;
    eval cte_stmts[qword[qword[fn + NE] + NA]];
    mut expr[ok] = 1;
    if[G_cte_failed == 1] {
        op set[ok] = 0;
    } elif[G_cte_sig == 1] {
        op set[G_cte_v] = G_cte_ret;
    } else {
        op set[G_cte_v] = bi_from[0];
    };
    op set[G_cte_sig] = 0;
    op set[G_cte_depth] -= 1;
    op set[G_cte_n] = save_n;
    op set[G_cte_base] = save_base;
    op set[G_cte_mut] = save_mut;
    return ok;
}

// comptime { ... } as a value (book 22.1): its return, or its last
// expression
declare func[cte_comptime(n[ptr])] return[int] {
    expr[save_n] = G_cte_n;
    expr[save_mut] = G_cte_mut;
    op set[G_cte_mut] = 1;
    op set[G_cte_sig] = 0;
    eval cte_stmts[qword[qword[n + NA] + NA]];
    mut expr[ok] = 1;
    if[G_cte_failed == 1] {
        op set[ok] = 0;
    } elif[G_cte_sig == 1] {
        op set[G_cte_v] = G_cte_ret;
    } else {
        op set[G_cte_v] = bi_from[0];
    };
    op set[G_cte_sig] = 0;
    op set[G_cte_n] = save_n;
    op set[G_cte_mut] = save_mut;
    return ok;
}

// ── statements ──────────────────────────────────────────────────────────

declare func[cte_stmts(first[ptr])] return[void] {
    mut expr[s] = first;
    limit[][s != 0 && G_cte_sig == 0 && G_cte_failed == 0][] {
        if[cte_tick[s] == 0] {
            return;
        };
        eval cte_stmt[s];
        op set[s] = qword[s + NNEXT];
    };
}

// a nested block: its bindings end with it
declare func[cte_block(b[ptr])] return[void] {
    if[b == 0] {
        return;
    };
    expr[save_n] = G_cte_n;
    if[qword[b] == N_BLOCK] {
        eval cte_stmts[qword[b + NA]];
    } else {
        eval cte_stmt[b];
    };
    op set[G_cte_n] = save_n;
}

declare func[cte_impure(s[ptr], what[ptr])] return[void] {
    eval cte_fail["S054", s, what];
}

// set x = v / x op= v on a binding of the current call
declare func[cte_assign(s[ptr])] return[void] {
    if[G_cte_mut == 0] {
        eval cte_impure[s, "A function that mutates state (set) cannot run at compile time"];
        return;
    };
    expr[place] = qword[s + NA];
    if[qword[place] != N_IDENT] {
        eval cte_fail["P031", s, "Compile-time code can assign only local bindings"];
        return;
    };
    if[cte_expr[qword[s + NB]] == 0] {
        return;
    };
    mut expr[v] = G_cte_v;
    expr[bsym] = qword[place + NE];
    mut expr[en] = cte_slot[bsym];
    if[(qword[s + NFLAGS] & F_RAW) != 0 && qword[s] == N_ASSIGN] {
        // a limit init slot declares its variable
        eval cte_bind[bsym, v];
        return;
    };
    if[en == 0] {
        eval cte_fail[G_cte_rtcode, s, msg_name["Compile-time code cannot assign '", qword[bsym + SNAME], qword[bsym + SLEN], "', which is not one of its bindings"]];
        return;
    };
    expr[o] = qword[s + NC];
    if[o != T_EQ && o != 0] {
        if[cte_apply_op[s, o - T_ASSIGN_OFS, qword[en + 8], v] == 0] {
            return;
        };
        op set[v] = G_cte_v;
    };
    op set[qword[en + 8]] = v;
}

declare func[cte_stmt(s[ptr])] return[void] {
    expr[k] = qword[s];
    if[k == N_BIND] {
        mut expr[v] = bi_from[0];
        if[qword[s + ND] != 0] {
            if[cte_expr[qword[s + ND]] == 0] {
                return;
            };
            op set[v] = G_cte_v;
        };
        eval cte_bind[qword[s + NE], v];
        return;
    };
    if[k == N_CONST] {
        if[cte_expr[qword[s + ND]] == 0] {
            return;
        };
        eval cte_bind[qword[s + NE], G_cte_v];
        return;
    };
    if[k == N_SET || k == N_ASSIGN] {
        eval cte_assign[s];
        return;
    };
    if[k == N_RETURN] {
        mut expr[rv] = bi_from[0];
        if[qword[s + NA] != 0] {
            if[cte_expr[qword[s + NA]] == 0] {
                return;
            };
            op set[rv] = G_cte_v;
        };
        op set[G_cte_ret] = rv;
        op set[G_cte_sig] = 1;
        return;
    };
    if[k == N_EXPRSTMT && (qword[s + NFLAGS] & F_RAW) != 0] {
        // an implicit return
        if[cte_expr[qword[s + NA]] == 0] {
            return;
        };
        op set[G_cte_ret] = G_cte_v;
        op set[G_cte_sig] = 1;
        return;
    };
    if[k == N_IF] {
        if[cte_expr[qword[s + NA]] == 0] {
            return;
        };
        if[cte_true[] == 1] {
            eval cte_block[qword[s + NB]];
        } else {
            eval cte_block[qword[s + NC]];
        };
        return;
    };
    if[k == N_BLOCK] {
        eval cte_block[s];
        return;
    };
    if[k == N_BREAK] {
        op set[G_cte_sig] = 2;
        return;
    };
    if[k == N_CONTINUE] {
        op set[G_cte_sig] = 3;
        return;
    };
    if[k == N_GUARD] {
        if[cte_expr[qword[s + NA]] == 0] {
            return;
        };
        if[cte_true[] == 0] {
            eval cte_block[qword[s + NB]];
        };
        return;
    };
    if[k == N_LIMIT] {
        eval cte_limit[s];
        return;
    };
    if[k == N_MATCH] {
        eval cte_match[s, 0];
        return;
    };
    if[k == N_EXPRSTMT && qword[s + NA] != 0 && qword[qword[s + NA]] == N_MATCH] {
        eval cte_match[qword[s + NA], 0];
        return;
    };
    if[k == N_OVER] {
        eval cte_over[s];
        return;
    };
    if[k == N_EVAL || k == N_EXPRSTMT] {
        eval cte_expr[qword[s + NA]];
        return;
    };
    if[k == N_OPSTMT] {
        eval cte_impure[s, "An op statement (I/O or state) cannot run at compile time"];
        return;
    };
    if[k == N_HALT] {
        eval cte_impure[s, "halt cannot run at compile time"];
        return;
    };
    eval cte_fail["P031", s, "This statement is not supported in compile-time evaluation yet"];
}

declare func[cte_loop_ok(s[ptr])] return[int] {
    if[G_cte_mut == 0] {
        eval cte_impure[s, "A loop mutates its variables and cannot run in a pure compile-time call (use a comptime block or recursion)"];
        return 0;
    };
    return 1;
}

declare func[cte_limit(s[ptr])] return[void] {
    if[cte_loop_ok[s] == 0] {
        return;
    };
    expr[save_n] = G_cte_n;
    if[qword[s + NA] != 0] {
        eval cte_stmt[qword[s + NA]];
    };
    limit[][G_cte_failed == 0][] {
        if[cte_tick[s] == 0] {
            break;
        };
        if[qword[s + NB] != 0] {
            if[cte_expr[qword[s + NB]] == 0] {
                break;
            };
            if[cte_true[] == 0] {
                break;
            };
        };
        eval cte_block[qword[s + ND]];
        if[G_cte_sig == 2] {
            op set[G_cte_sig] = 0;
            break;
        };
        if[G_cte_sig == 1 || G_cte_failed == 1] {
            break;
        };
        if[G_cte_sig == 3] {
            op set[G_cte_sig] = 0;
        };
        if[qword[s + NC] != 0] {
            eval cte_stmt[qword[s + NC]];
        };
    };
    op set[G_cte_n] = save_n;
}

// over[i = a to b step k reverse]: inclusive (book 10.8.1)
declare func[cte_over(s[ptr])] return[void] {
    if[cte_loop_ok[s] == 0] {
        return;
    };
    if[cte_expr[qword[s + NC]] == 0] {
        return;
    };
    if[bi_fits[G_cte_v, 64, 1] == 0] {
        eval cte_fail["P031", s, "Compile-time loop bounds must fit 64 bits"];
        return;
    };
    mut expr[cur] = bi_to_i64[G_cte_v];
    if[cte_expr[qword[s + ND]] == 0] {
        return;
    };
    if[bi_fits[G_cte_v, 64, 1] == 0] {
        eval cte_fail["P031", s, "Compile-time loop bounds must fit 64 bits"];
        return;
    };
    expr[last] = bi_to_i64[G_cte_v];
    mut expr[stepv] = 1;
    if[qword[s + NE] != 0] {
        if[cte_expr[qword[s + NE]] == 0] {
            return;
        };
        op set[stepv] = bi_to_i64[G_cte_v];
    };
    expr[rev] = qword[s + NFLAGS] & F_REVERSE;
    expr[save_n] = G_cte_n;
    eval cte_bind[qword[s + NB], bi_from[cur]];
    expr[slot0] = G_cte_env + (G_cte_n - 1) * 16;
    limit[][G_cte_failed == 0][] {
        if[(rev == 0 && cur > last) || (rev != 0 && cur < last)] {
            break;
        };
        if[(qword[s + NFLAGS] & F_UNTIL) != 0 && cur == last] {
            break;
        };
        if[cte_tick[s] == 0] {
            break;
        };
        op set[qword[slot0 + 8]] = bi_from[cur];
        eval cte_block[qword[s + NF]];
        if[G_cte_sig == 2] {
            op set[G_cte_sig] = 0;
            break;
        };
        if[G_cte_sig == 1] {
            break;
        };
        if[G_cte_sig == 3] {
            op set[G_cte_sig] = 0;
        };
        if[rev == 0] {
            op set[cur] += stepv;
        } else {
            op set[cur] -= stepv;
        };
    };
    op set[G_cte_n] = save_n;
}

// ── folding ─────────────────────────────────────────────────────────────

// replace node n by the literal v (its type is kept)
declare func[cte_fold(n[ptr], v[ptr])] return[void] {
    expr[t] = qword[n + NTY];
    expr[nxt] = qword[n + NNEXT];
    if[cv_kind[v] != 0] {
        expr[lit] = cte_literal[v, t, n];
        if[lit != 0] {
            eval fe_copy[n, lit, NODE_SIZE];
            op set[qword[n + NNEXT]] = nxt;
        };
        return;
    };
    if[t != 0 && qword[t] == TY_BOOL] {
        op set[qword[n]] = N_BOOL;
        op set[qword[n + NA]] = 1 - bi_is_zero[v];
        op set[qword[n + NE]] = 0;
        op set[qword[n + NF]] = 0;
        return;
    };
    expr[neg] = qword[v];
    expr[mag] = bi_with_sign[bi_add[v, bi_from[0]], 0];
    if[neg == 1 && (t == 0 || qword[t] != TY_INT || qword[t + TA] <= 64) && bi_fits[mag, 64, 1] == 0] {
        // i64's minimum has no literal of its own: keep the expression
        return;
    };
    expr[txt] = bi_text[mag];
    expr[lit] = fe_alloc[NODE_SIZE];
    eval fe_copy[lit, n, NODE_SIZE];
    op set[qword[lit]] = N_INT;
    op set[qword[lit + NA]] = txt;
    op set[qword[lit + NB]] = cstr_len[txt];
    op set[qword[lit + NC]] = 0;
    op set[qword[lit + ND]] = 0;
    op set[qword[lit + NE]] = 0;
    op set[qword[lit + NF]] = 0;
    op set[qword[lit + NNEXT]] = 0;
    if[neg == 1] {
        op set[qword[n]] = N_UNARY;
        op set[qword[n + NA]] = T_MINUS;
        op set[qword[n + NB]] = lit;
    } else {
        eval fe_copy[n, lit, NODE_SIZE];
    };
    op set[qword[n + NNEXT]] = nxt;
    op set[qword[n + NC]] = 0;
    op set[qword[n + ND]] = 0;
    op set[qword[n + NE]] = 0;
    op set[qword[n + NF]] = 0;
}

// run one pending item from a clean state
declare func[cte_run(kind[int], n[ptr], s[ptr])] return[void] {
    op set[G_cte_n] = 0;
    op set[G_cte_base] = 0;
    op set[G_cte_depth] = 0;
    op set[G_cte_mod] = cur_module[];
    op set[G_cte_failed] = 0;
    op set[G_cte_sig] = 0;
    op set[G_cte_mut] = 0;
    op set[G_cte_rtcode] = "S052";
    if[kind == 1] {
        if[qword[s + SKNOWN] == 0] {
            eval cte_const_value[n, s];
        };
        return;
    };
    if[kind == 5] {
        eval cte_check_pre[n];
        return;
    };
    if[kind == 4] {
        op set[G_cte_rtcode] = "S060";
    };
    if[kind == 3] {
        op set[G_cte_mut] = 1;
        eval cte_stmts[qword[qword[n + NA] + NA]];
        return;
    };
    if[cte_expr[n] == 1] {
        eval cte_fold[n, G_cte_v];
    } elif[kind == 4 && G_cte_failed == 1] {
        // the cause was reported; a comptime func must fold (book 22.2)
    };
}

declare func[cte_run_pending()] return[void] {
    if[G_cte_env == 0] {
        op set[G_cte_env] = fe_alloc[CTE_ENV_CAP * 16];
        op set[G_cte_envcap] = CTE_ENV_CAP;
    };
    mut expr[i] = 0;
    limit[][i < G_cte_npend][i += 1] {
        expr[it] = G_cte_pend + i * 24;
        eval cte_run[qword[it], qword[it + 8], qword[it + 16]];
    };
    op set[G_cte_npend] = 0;
}

// S081 (book 17.12): with constant arguments, a precondition that
// evaluates to false can never hold at this call
declare func[cte_check_pre(n[ptr])] return[void] {
    op set[G_cte_quiet] = 1;
    expr[callee] = qword[n + NA];
    expr[fn] = qword[qword[callee + NE] + SDECL];
    expr[vals] = fe_alloc[(count_args[qword[n + NB]] + 1) * 8];
    mut expr[cnt] = 0;
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        if[cte_expr[a] == 0] {
            op set[G_cte_quiet] = 0;
            eval pre_runtime[n, fn];
            return;
        };
        op set[qword[vals + cnt * 8]] = G_cte_v;
        op set[cnt] += 1;
        op set[a] = qword[a + NNEXT];
    };
    op set[G_cte_base] = G_cte_n;
    mut expr[i] = 0;
    mut expr[p] = qword[fn + NC];
    limit[][p != 0][] {
        if[i < cnt] {
            eval cte_bind[qword[p + NE], qword[vals + i * 8]];
        };
        op set[i] += 1;
        op set[p] = qword[p + NNEXT];
    };
    mut expr[c] = qword[fn + NCON];
    mut expr[undecided] = 0;
    limit[][c != 0][] {
        if[range_is[qword[c + NA], qword[c + NB], "pre"] == 1] {
            op set[G_cte_failed] = 0;
            expr[ok] = cte_expr[qword[c + NC]];
            if[ok == 1 && cte_true[] == 0] {
                op set[G_cte_quiet] = 0;
                eval sem_err["S081", n, msg_name["Contract violation: a precondition of '", qword[fn + NA], qword[fn + NB], "' cannot be satisfied with these arguments"]];
                return;
            };
            if[ok == 0] {
                op set[undecided] = 1;
            };
        };
        op set[c] = qword[c + NNEXT];
    };
    op set[G_cte_quiet] = 0;
    if[undecided == 1] {
        eval pre_runtime[n, fn];
    };
}

// a call whose precondition stays a runtime check (book 17.4, 17.13):
// S084 under -Z deny-unchecked, W031 under -Z report-checks
declare func[pre_runtime(n[ptr], fn[ptr])] return[void] {
    if[opt_on[OPT_CONTRACT_OFF] == 1 || (qword[fn + NFLAGS] & F_CONTRACT_OFF) != 0] {
        return;
    };
    mut expr[has] = 0;
    mut expr[c] = qword[fn + NCON];
    limit[][c != 0][] {
        if[range_is[qword[c + NA], qword[c + NB], "pre"] == 1] {
            op set[has] = 1;
        };
        op set[c] = qword[c + NNEXT];
    };
    if[has == 0] {
        return;
    };
    if[opt_on[OPT_DENY_UNCHECKED] == 1] {
        eval sem_err["S084", n, msg_name["A precondition of '", qword[fn + NA], qword[fn + NB], "' cannot be verified here, and -Z deny-unchecked forbids a runtime check"]];
    } elif[opt_on[OPT_REPORT_CHECKS] == 1] {
        expr[b] = buf_new[96];
        eval buf_cstr[b, "Runtime contract check inserted: precondition of '"];
        eval buf_mem[b, qword[fn + NA], qword[fn + NB]];
        eval buf_cstr[b, "'"];
        eval diag_report[PH_WARNING, "W031", buf_cstr_copy[b], qword[n + NSRC], qword[n + NPOS]];
    };
}

// evaluate n now (an array dimension during checking); 1 on success
declare func[cte_eval_now(n[ptr])] return[int] {
    if[G_cte_env == 0] {
        op set[G_cte_env] = fe_alloc[CTE_ENV_CAP * 16];
        op set[G_cte_envcap] = CTE_ENV_CAP;
    };
    op set[G_cte_n] = 0;
    op set[G_cte_base] = 0;
    op set[G_cte_depth] = 0;
    op set[G_cte_mod] = cur_module[];
    op set[G_cte_failed] = 0;
    op set[G_cte_sig] = 0;
    op set[G_cte_mut] = 0;
    op set[G_cte_quiet] = 0;
    op set[G_cte_rtcode] = "P031";
    return cte_expr[n];
}

declare func[cte_value()] return[int] {
    if[cv_kind[G_cte_v] != 0 || bi_fits[G_cte_v, 63, 1] == 0] {
        return 0 - 1;
    };
    return bi_to_i64[G_cte_v];
}

// a const's value (book 21.2): exact, range-checked against its type, the
// initializer folded to the literal; 0 when it cannot be computed
declare func[cte_const_value(n[ptr], s[ptr])] return[int] {
    expr[init] = qword[n + ND];
    if[cte_expr[init] == 0] {
        return 0;
    };
    expr[t] = qword[s + STYPE];
    if[cv_kind[G_cte_v] != 0] {
        eval cte_fold[init, G_cte_v];
        return 1;
    };
    if[t != 0 && qword[t] == TY_INT && bi_fits[G_cte_v, qword[t + TA], qword[t + TB]] == 0] {
        eval sem_err["S005", init, msg_types["Value out of range for ", t, "", ty_void[], ""]];
        return 1;
    };
    if[bi_fits[G_cte_v, 64, 1] == 1] {
        op set[qword[s + SVAL]] = bi_to_i64[G_cte_v];
        op set[qword[s + SKNOWN]] = 1;
    };
    eval cte_fold[init, G_cte_v];
    return 1;
}

// evaluate a const of literals and operators now, exactly; quietly 0 when
// it cannot be computed here
declare func[cte_const_now(n[ptr], s[ptr])] return[int] {
    if[G_cte_env == 0] {
        op set[G_cte_env] = fe_alloc[CTE_ENV_CAP * 16];
        op set[G_cte_envcap] = CTE_ENV_CAP;
    };
    op set[G_cte_n] = 0;
    op set[G_cte_base] = 0;
    op set[G_cte_depth] = 0;
    op set[G_cte_mod] = cur_module[];
    op set[G_cte_failed] = 0;
    op set[G_cte_sig] = 0;
    op set[G_cte_mut] = 0;
    op set[G_cte_rtcode] = "S052";
    op set[G_cte_quiet] = 1;
    expr[ok] = cte_expr[qword[n + ND]];
    op set[G_cte_quiet] = 0;
    if[ok == 0] {
        return 0;
    };
    op set[G_cte_failed] = 0;
    return cte_const_value[n, s];
}

// the truth of a checked boolean expression at compile time: 1, 0, or -1
// when it cannot be computed (quietly)
declare func[cte_try_bool(n[ptr])] return[int] {
    if[G_cte_env == 0] {
        op set[G_cte_env] = fe_alloc[CTE_ENV_CAP * 16];
        op set[G_cte_envcap] = CTE_ENV_CAP;
    };
    op set[G_cte_n] = 0;
    op set[G_cte_base] = 0;
    op set[G_cte_depth] = 0;
    op set[G_cte_mod] = cur_module[];
    op set[G_cte_failed] = 0;
    op set[G_cte_sig] = 0;
    op set[G_cte_mut] = 0;
    op set[G_cte_rtcode] = "S052";
    op set[G_cte_quiet] = 1;
    expr[ok] = cte_expr[n];
    op set[G_cte_quiet] = 0;
    op set[G_cte_failed] = 0;
    if[ok == 0] {
        return 0 - 1;
    };
    return cte_true[];
}

// ── boxed compile-time values (book 21.1) ───────────────────────────────

declare func[cv_kind(v[ptr])] return[int] {
    if[v == 0] {
        return 0;
    };
    expr[w] = qword[v];
    if[w == CV_FLOAT || w == CV_STR || w == CV_AGG || w == CV_UNION] {
        return w;
    };
    return 0;
}

declare func[cv_float(bits[int])] return[ptr] {
    expr[v] = fe_alloc[16];
    op set[qword[v]] = CV_FLOAT;
    op set[qword[v + 8]] = bits;
    return v;
}

declare func[cv_str(p[ptr], n[int])] return[ptr] {
    expr[v] = fe_alloc[24];
    op set[qword[v]] = CV_STR;
    op set[qword[v + 8]] = p;
    op set[qword[v + 16]] = n;
    return v;
}

declare func[cv_agg(t[ptr], n[int])] return[ptr] {
    expr[v] = fe_alloc[24 + n * 8];
    op set[qword[v]] = CV_AGG;
    op set[qword[v + 8]] = t;
    op set[qword[v + 16]] = n;
    return v;
}

declare func[cv_union(t[ptr], idx[int], payload[ptr])] return[ptr] {
    expr[v] = fe_alloc[32];
    op set[qword[v]] = CV_UNION;
    op set[qword[v + 8]] = t;
    op set[qword[v + 16]] = idx;
    op set[qword[v + 24]] = payload;
    return v;
}

// ── floats ──────────────────────────────────────────────────────────────

expr[G_cte_fbits] = 0;

// 2^k as an f64 bit pattern (k in the normal range)
declare func[cf_pow2(k[int])] return[int] {
    return (k + 1023) << 52;
}

// 10^k, exact for k <= 22
declare func[cf_pow10(k[int])] return[int] {
    mut expr[r] = cf_from_int[1];
    expr[ten] = cf_from_int[10];
    mut expr[i] = 0;
    limit[][i < k][i += 1] {
        op set[r] = cf_mul[r, ten];
    };
    return r;
}

declare func[cte_hexd(c[int])] return[int] {
    if[c >= 48 && c <= 57] { return c - 48; };
    if[c >= 97 && c <= 102] { return c - 87; };
    if[c >= 65 && c <= 70] { return c - 55; };
    return 0 - 1;
}

// a float literal's text -> G_cte_fbits: decimal (d.d, d.de+x) and the hex
// form compile-time folding writes (0x1.8p+1)
declare func[cte_parse_float(p[ptr], n[int])] return[int] {
    mut expr[i] = 0;
    mut expr[neg] = 0;
    if[i < n && deref[p] == 45] {
        op set[neg] = 1;
        op set[i] = 1;
    };
    if[i + 1 < n && deref[p + i] == 48 && (deref[p + i + 1] == 120 || deref[p + i + 1] == 88)] {
        op set[i] += 2;
        mut expr[mant] = 0;
        mut expr[fd] = 0;
        mut expr[seen_dot] = 0;
        limit[][i < n && deref[p + i] != 112 && deref[p + i] != 80][i += 1] {
            expr[c] = deref[p + i];
            if[c == 46] {
                op set[seen_dot] = 1;
            } elif[c != 95] {
                expr[d] = cte_hexd[c];
                if[d < 0] {
                    return 0;
                };
                op set[mant] = mant * 16 + d;
                if[seen_dot == 1] {
                    op set[fd] += 1;
                };
            };
        };
        mut expr[ex] = 0;
        mut expr[eneg] = 0;
        if[i < n] {
            op set[i] += 1;
            if[i < n && deref[p + i] == 45] {
                op set[eneg] = 1;
                op set[i] += 1;
            } elif[i < n && deref[p + i] == 43] {
                op set[i] += 1;
            };
            limit[][i < n][i += 1] {
                op set[ex] = ex * 10 + deref[p + i] - 48;
            };
        };
        if[eneg == 1] {
            op set[ex] = 0 - ex;
        };
        op set[ex] -= fd * 4;
        mut expr[f] = cf_from_int[mant];
        // scale by 2^ex in steps that stay normal
        limit[][ex > 0][] {
            mut expr[st] = ex;
            if[st > 1000] { op set[st] = 1000; };
            op set[f] = cf_mul[f, cf_pow2[st]];
            op set[ex] -= st;
        };
        limit[][ex < 0][] {
            mut expr[st2] = 0 - ex;
            if[st2 > 1000] { op set[st2] = 1000; };
            op set[f] = cf_mul[f, cf_pow2[0 - st2]];
            op set[ex] += st2;
        };
        if[neg == 1] {
            op set[f] = f ^ (0 - 9223372036854775807 - 1);
        };
        op set[G_cte_fbits] = f;
        return 1;
    };
    // decimal: up to 18 significant digits exactly, then a power of ten
    mut expr[m] = 0;
    mut expr[digits] = 0;
    mut expr[scale] = 0;
    mut expr[dot] = 0;
    limit[][i < n && deref[p + i] != 101 && deref[p + i] != 69][i += 1] {
        expr[c] = deref[p + i];
        if[c == 46] {
            op set[dot] = 1;
        } elif[c >= 48 && c <= 57] {
            if[digits < 18] {
                op set[m] = m * 10 + c - 48;
                if[m > 0] {
                    op set[digits] += 1;
                };
                if[dot == 1] {
                    op set[scale] -= 1;
                };
            } elif[dot == 0] {
                op set[scale] += 1;
            };
        } elif[c != 95] {
            return 0;
        };
    };
    if[i < n] {
        op set[i] += 1;
        mut expr[ex] = 0;
        mut expr[eneg] = 0;
        if[i < n && deref[p + i] == 45] {
            op set[eneg] = 1;
            op set[i] += 1;
        } elif[i < n && deref[p + i] == 43] {
            op set[i] += 1;
        };
        limit[][i < n][i += 1] {
            op set[ex] = ex * 10 + deref[p + i] - 48;
        };
        if[eneg == 1] {
            op set[ex] = 0 - ex;
        };
        op set[scale] += ex;
    };
    mut expr[f] = cf_from_int[m];
    limit[][scale > 0][] {
        mut expr[st] = scale;
        if[st > 22] { op set[st] = 22; };
        op set[f] = cf_mul[f, cf_pow10[st]];
        op set[scale] -= st;
    };
    limit[][scale < 0][] {
        mut expr[st2] = 0 - scale;
        if[st2 > 22] { op set[st2] = 22; };
        op set[f] = cf_div[f, cf_pow10[st2]];
        op set[scale] += st2;
    };
    if[neg == 1] {
        op set[f] = f ^ (0 - 9223372036854775807 - 1);
    };
    op set[G_cte_fbits] = f;
    return 1;
}

// the f64 bits of a value (a float, or an int that fits 64 bits); -1 flag
// in G_cte_failed when it has none
declare func[cte_as_fbits(n[ptr], v[ptr])] return[int] {
    if[cv_kind[v] == CV_FLOAT] {
        return qword[v + 8];
    };
    if[cv_kind[v] == 0 && bi_fits[v, 64, 1] == 1] {
        return cf_from_int[bi_to_i64[v]];
    };
    eval cte_fail["P031", n, "This value is not a number at compile time"];
    return 0;
}

declare func[cte_float_op(n[ptr], o[int], l[ptr], r[ptr])] return[int] {
    expr[a] = cte_as_fbits[n, l];
    expr[b] = cte_as_fbits[n, r];
    if[G_cte_failed == 1] {
        return 0;
    };
    if[o == T_PLUS] { op set[G_cte_v] = cv_float[cf_add[a, b]]; return 1; };
    if[o == T_MINUS] { op set[G_cte_v] = cv_float[cf_sub[a, b]]; return 1; };
    if[o == T_STAR] { op set[G_cte_v] = cv_float[cf_mul[a, b]]; return 1; };
    if[o == T_SLASH] { op set[G_cte_v] = cv_float[cf_div[a, b]]; return 1; };
    expr[c] = cf_cmp[a, b];
    if[o == T_EQEQ] { return cte_bool[c == 0]; };
    if[o == T_NE] { return cte_bool[c != 0]; };
    if[o == T_LT] { return cte_bool[c == 0 - 1]; };
    if[o == T_GT] { return cte_bool[c == 1]; };
    if[o == T_LE] { return cte_bool[c == 0 - 1 || c == 0]; };
    if[o == T_GE] { return cte_bool[c == 1 || c == 0]; };
    return cte_fail["P031", n, "This operator does not apply to floats at compile time"];
}

// an f64 as exact hex-float text: [-]0x1.<13 hex>p<exp>
declare func[float_text(bits[int])] return[ptr] {
    expr[b] = buf_new[32];
    if[bits < 0] {
        eval buf_byte[b, 45];
    };
    expr[ex] = (bits >> 52) & 2047;
    expr[frac] = bits & 4503599627370495;
    if[ex == 2047] {
        return 0;
    };
    if[ex == 0 && frac == 0] {
        eval buf_cstr[b, "0x0p+0"];
        return buf_cstr_copy[b];
    };
    if[ex == 0] {
        eval buf_cstr[b, "0x0."];
    } else {
        eval buf_cstr[b, "0x1."];
    };
    mut expr[sh] = 48;
    limit[][sh >= 0][sh -= 4] {
        expr[d] = (frac >> sh) & 15;
        if[d < 10] {
            eval buf_byte[b, 48 + d];
        } else {
            eval buf_byte[b, 87 + d];
        };
    };
    eval buf_byte[b, 112];
    mut expr[e2] = ex - 1023;
    if[ex == 0] {
        op set[e2] = 0 - 1022;
    };
    if[e2 < 0] {
        eval buf_byte[b, 45];
        eval buf_int[b, 0 - e2];
    } else {
        eval buf_byte[b, 43];
        eval buf_int[b, e2];
    };
    return buf_cstr_copy[b];
}

// ── strings ─────────────────────────────────────────────────────────────

// a string literal's bytes (escapes decoded)
declare func[cte_string(n[ptr])] return[int] {
    expr[p] = qword[n + NA];
    expr[len] = qword[n + NB];
    if[len < 2 || deref[p] != 34] {
        return cte_fail["P031", n, "This string literal form is not supported at compile time"];
    };
    expr[b] = buf_new[len];
    mut expr[i] = 1;
    limit[][i < len - 1][i += 1] {
        expr[c] = deref[p + i];
        if[c == 92 && i + 1 < len - 1] {
            op set[i] += 1;
            expr[x] = deref[p + i];
            if[x == 110] {
                eval buf_byte[b, 10];
            } elif[x == 116] {
                eval buf_byte[b, 9];
            } elif[x == 114] {
                eval buf_byte[b, 13];
            } elif[x == 48] {
                eval buf_byte[b, 0];
            } elif[x == 120 && i + 2 < len - 1] {
                eval buf_byte[b, cte_hexd[deref[p + i + 1]] * 16 + cte_hexd[deref[p + i + 2]]];
                op set[i] += 2;
            } elif[x == 92 || x == 34 || x == 39] {
                eval buf_byte[b, x];
            } else {
                return cte_fail["P031", n, "This escape is not supported at compile time"];
            };
        } else {
            eval buf_byte[b, c];
        };
    };
    op set[G_cte_v] = cv_str[buf_data[b], buf_len[b]];
    return 1;
}

// a str's bytes as literal text, quoted and escaped
declare func[str_text(p[ptr], n[int])] return[ptr] {
    expr[b] = buf_new[n + 8];
    eval buf_byte[b, 34];
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        expr[c] = deref[p + i];
        if[c == 34 || c == 92] {
            eval buf_byte[b, 92];
            eval buf_byte[b, c];
        } elif[c == 10] {
            eval buf_cstr[b, "\\n"];
        } elif[c == 9] {
            eval buf_cstr[b, "\\t"];
        } elif[c < 32 || c >= 127] {
            eval buf_cstr[b, "\\x"];
            eval buf_byte[b, hex_char[c / 16]];
            eval buf_byte[b, hex_char[c % 16]];
        } else {
            eval buf_byte[b, c];
        };
    };
    eval buf_byte[b, 34];
    return buf_cstr_copy[b];
}

// s[i] on a compile-time str: the byte
declare func[cte_index(n[ptr])] return[int] {
    if[cte_expr[qword[n + NA]] == 0] {
        return 0;
    };
    expr[sv] = G_cte_v;
    if[cte_expr[qword[n + NB]] == 0] {
        return 0;
    };
    if[cv_kind[sv] != CV_STR || cv_kind[G_cte_v] != 0] {
        return cte_fail["P031", n, "Only a str can be indexed at compile time"];
    };
    if[bi_fits[G_cte_v, 63, 1] == 0 || bi_to_i64[G_cte_v] < 0 || bi_to_i64[G_cte_v] >= qword[sv + 16]] {
        return cte_fail["P031", n, "Index out of bounds at compile time"];
    };
    op set[G_cte_v] = bi_from[deref[qword[sv + 8] + bi_to_i64[G_cte_v]]];
    return 1;
}

// ── stores and unions ───────────────────────────────────────────────────

// the field position of (p, n) in store declaration sd, or -1
declare func[field_pos(sd[ptr], p[ptr], n[int])] return[int] {
    mut expr[i] = 0;
    mut expr[m] = qword[sd + NC];
    limit[][m != 0][] {
        if[qword[m] == N_FIELD] {
            if[mem_eq[qword[m + NA], qword[m + NB], p, n] == 1] {
                return i;
            };
            op set[i] += 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    return 0 - 1;
}

declare func[field_count(sd[ptr])] return[int] {
    mut expr[i] = 0;
    mut expr[m] = qword[sd + NC];
    limit[][m != 0][] {
        if[qword[m] == N_FIELD] {
            op set[i] += 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    return i;
}

// store[f = v, ...]: an instance; omitted fields take their initializer
// or zero (book 5.14)
declare func[cte_instance(n[ptr])] return[int] {
    expr[t] = qword[n + NTY];
    if[t == 0 || qword[t] != TY_STORE] {
        return cte_fail["P031", n, "Only store instances are built at compile time"];
    };
    expr[sd] = qword[t + TC];
    expr[nf] = field_count[sd];
    expr[v] = cv_agg[t, nf];
    expr[set_mask] = fe_alloc[nf * 8 + 8];
    mut expr[pos] = 0;
    mut expr[a] = qword[n + NB];
    limit[][a != 0][] {
        mut expr[fi] = pos;
        mut expr[av] = a;
        if[qword[a] == N_NAMEDARG] {
            op set[fi] = field_pos[sd, qword[a + NA], qword[a + NB]];
            op set[av] = qword[a + NC];
            if[qword[a + ND] != T_EQ && qword[a + ND] != 0] {
                return cte_fail["P031", n, "Compound field initializers are not supported at compile time"];
            };
        };
        if[fi < 0 || fi >= nf] {
            return cte_fail["P031", a, "No such field at compile time"];
        };
        if[cte_expr[av] == 0] {
            return 0;
        };
        op set[qword[v + 24 + fi * 8]] = G_cte_v;
        op set[qword[set_mask + fi * 8]] = 1;
        op set[pos] += 1;
        op set[a] = qword[a + NNEXT];
    };
    mut expr[i] = 0;
    mut expr[m] = qword[sd + NC];
    limit[][m != 0][] {
        if[qword[m] == N_FIELD] {
            if[qword[set_mask + i * 8] == 0] {
                if[qword[m + ND] != 0] {
                    if[cte_expr[qword[m + ND]] == 0] {
                        return 0;
                    };
                    op set[qword[v + 24 + i * 8]] = G_cte_v;
                } elif[qword[qword[m + NTY]] == TY_F64 || qword[qword[m + NTY]] == TY_F32] {
                    op set[qword[v + 24 + i * 8]] = cv_float[0];
                } else {
                    op set[qword[v + 24 + i * 8]] = bi_from[0];
                };
            };
            op set[i] += 1;
        };
        op set[m] = qword[m + NNEXT];
    };
    op set[G_cte_v] = v;
    return 1;
}

declare func[cte_field(n[ptr])] return[int] {
    if[cte_expr[qword[n + NA]] == 0] {
        return 0;
    };
    expr[v] = G_cte_v;
    if[cv_kind[v] != CV_AGG || qword[v + 8] == 0] {
        return cte_fail["P031", n, "A field is read at compile time only from a store instance"];
    };
    expr[fi] = field_pos[qword[qword[v + 8] + TC], qword[n + NB], qword[n + NC]];
    if[fi < 0] {
        return cte_fail["P031", n, "No such field at compile time"];
    };
    op set[G_cte_v] = qword[v + 24 + fi * 8];
    return 1;
}

// Name.Variant[payload] / Ok[v]: a union value
declare func[cte_variant(n[ptr])] return[int] {
    expr[vrt] = qword[n + NE];
    expr[args] = qword[n + NB];
    if[args == 0] {
        op set[G_cte_v] = cv_union[qword[n + NTY], qword[vrt + VIDX], 0];
        return 1;
    };
    if[qword[args + NNEXT] == 0] {
        mut expr[a1] = args;
        if[qword[args] == N_NAMEDARG] {
            op set[a1] = qword[args + NC];
        };
        if[cte_expr[a1] == 0] {
            return 0;
        };
        op set[G_cte_v] = cv_union[qword[n + NTY], qword[vrt + VIDX], G_cte_v];
        return 1;
    };
    // a payload tuple: an anonymous aggregate
    mut expr[cnt] = 0;
    mut expr[a] = args;
    limit[][a != 0][] {
        op set[cnt] += 1;
        op set[a] = qword[a + NNEXT];
    };
    expr[tup] = cv_agg[0, cnt];
    op set[a] = args;
    mut expr[i] = 0;
    limit[][a != 0][] {
        mut expr[av] = a;
        if[qword[a] == N_NAMEDARG] {
            op set[av] = qword[a + NC];
        };
        if[cte_expr[av] == 0] {
            return 0;
        };
        op set[qword[tup + 24 + i * 8]] = G_cte_v;
        op set[i] += 1;
        op set[a] = qword[a + NNEXT];
    };
    op set[G_cte_v] = cv_union[qword[n + NTY], qword[vrt + VIDX], tup];
    return 1;
}

// ── match (book 21.3: match on constants) ───────────────────────────────

declare func[cte_equal(a[ptr], b[ptr])] return[int] {
    expr[ka] = cv_kind[a];
    expr[kb] = cv_kind[b];
    if[ka == 0 && kb == 0] {
        if[bi_cmp[a, b] == 0] {
            return 1;
        };
        return 0;
    };
    if[ka == CV_STR && kb == CV_STR] {
        return mem_eq[qword[a + 8], qword[a + 16], qword[b + 8], qword[b + 16]];
    };
    if[ka == CV_FLOAT || kb == CV_FLOAT] {
        if[ka == 0 && bi_fits[a, 64, 1] == 0] {
            return 0;
        };
        if[kb == 0 && bi_fits[b, 64, 1] == 0] {
            return 0;
        };
        mut expr[fa] = 0;
        mut expr[fb] = 0;
        if[ka == CV_FLOAT] { op set[fa] = qword[a + 8]; } else { op set[fa] = cf_from_int[bi_to_i64[a]]; };
        if[kb == CV_FLOAT] { op set[fb] = qword[b + 8]; } else { op set[fb] = cf_from_int[bi_to_i64[b]]; };
        if[cf_cmp[fa, fb] == 0] {
            return 1;
        };
        return 0;
    };
    return 0;
}

// does pattern pat match value sv? binds its names; -1 on a failure
declare func[cte_pat(pat[ptr], sv[ptr])] return[int] {
    expr[pk] = qword[pat];
    if[pk == N_WILD] {
        return 1;
    };
    if[cv_kind[sv] == CV_UNION] {
        if[(qword[pat + NFLAGS] & F_RAW) != 0 && qword[pat + NE] != 0 && qword[pat + NSYM] == 0] {
            // a catch-all binding of the whole union
            eval cte_bind[qword[pat + NE], sv];
            return 1;
        };
        expr[vrt] = qword[pat + NSYM];
        if[vrt == 0] {
            return 0;
        };
        if[qword[vrt + VIDX] != qword[sv + 16]] {
            return 0;
        };
        expr[pay] = qword[sv + 24];
        if[pk == N_APPLY] {
            mut expr[a] = qword[pat + NB];
            if[cv_kind[pay] == CV_AGG && qword[pay + 8] == 0] {
                mut expr[i] = 0;
                limit[][a != 0 && i < qword[pay + 16]][i += 1] {
                    if[qword[a] == N_IDENT && qword[a + NE] != 0] {
                        eval cte_bind[qword[a + NE], qword[pay + 24 + i * 8]];
                    };
                    op set[a] = qword[a + NNEXT];
                };
            } elif[a != 0 && qword[a] == N_IDENT && qword[a + NE] != 0] {
                eval cte_bind[qword[a + NE], pay];
            };
        } elif[qword[pat + NE] != 0 && pay != 0] {
            // i64 => : the scrutinee's name is the payload
            eval cte_bind[qword[pat + NE], pay];
        };
        return 1;
    };
    if[pk == N_IDENT && (qword[pat + NFLAGS] & F_RAW) != 0 && qword[pat + NE] != 0] {
        eval cte_bind[qword[pat + NE], sv];
        return 1;
    };
    if[pk == N_RANGE] {
        if[qword[pat + NA] != 0] {
            if[cte_expr[qword[pat + NA]] == 0] {
                return 0 - 1;
            };
            if[cv_kind[G_cte_v] != 0 || cv_kind[sv] != 0 || bi_cmp[sv, G_cte_v] < 0] {
                return 0;
            };
        };
        if[qword[pat + NB] != 0] {
            if[cte_expr[qword[pat + NB]] == 0] {
                return 0 - 1;
            };
            if[cv_kind[G_cte_v] != 0 || cv_kind[sv] != 0 || bi_cmp[sv, G_cte_v] > 0] {
                return 0;
            };
        };
        return 1;
    };
    if[pk == N_TYPEUNION] {
        mut expr[alt] = qword[pat + NA];
        limit[][alt != 0][] {
            if[cte_expr[alt] == 0] {
                return 0 - 1;
            };
            if[cte_equal[sv, G_cte_v] == 1] {
                return 1;
            };
            op set[alt] = qword[alt + NNEXT];
        };
        return 0;
    };
    if[cte_expr[pat] == 0] {
        return 0 - 1;
    };
    return cte_equal[sv, G_cte_v];
}

// match as a value (is_value 1) or a statement
declare func[cte_match(n[ptr], is_value[int])] return[int] {
    if[cte_expr[qword[n + NA]] == 0] {
        return 0;
    };
    expr[sv] = G_cte_v;
    mut expr[arm] = qword[n + NB];
    limit[][arm != 0][] {
        expr[save_n] = G_cte_n;
        mut expr[m] = cte_pat[qword[arm + NA], sv];
        if[m < 0] {
            return 0;
        };
        if[m == 1 && qword[arm + NB] != 0] {
            if[cte_expr[qword[arm + NB]] == 0] {
                return 0;
            };
            if[cte_true[] == 0] {
                op set[m] = 0;
            };
        };
        if[m == 1] {
            expr[body] = qword[arm + NC];
            expr[bk] = qword[body];
            mut expr[ok] = 1;
            if[bk == N_BLOCK] {
                eval cte_block[body];
            } elif[bk == N_SET || bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_GUARD || bk == N_HALT || bk == N_OPSTMT || bk == N_EVAL || bk == N_ASSIGN] {
                eval cte_stmt[body];
            } else {
                op set[ok] = cte_expr[body];
            };
            if[G_cte_failed == 1] {
                op set[ok] = 0;
            };
            op set[G_cte_n] = save_n;
            return ok;
        };
        op set[G_cte_n] = save_n;
        op set[arm] = qword[arm + NNEXT];
    };
    if[is_value == 1] {
        return cte_fail["P031", n, "No arm of this match applies at compile time"];
    };
    return 1;
}

// ── materialization (book 21.5) ─────────────────────────────────────────

// a checked literal node of type t for a boxed value, or 0
declare func[cte_literal(v[ptr], t[ptr], like[ptr])] return[ptr] {
    expr[k] = cv_kind[v];
    expr[lit] = fe_alloc[NODE_SIZE];
    eval fe_copy[lit, like, NODE_SIZE];
    op set[qword[lit + NNEXT]] = 0;
    op set[qword[lit + NC]] = 0;
    op set[qword[lit + ND]] = 0;
    op set[qword[lit + NE]] = 0;
    op set[qword[lit + NF]] = 0;
    op set[qword[lit + NFLAGS]] = 0;
    op set[qword[lit + NTY]] = t;
    if[k == 0] {
        eval cte_fold[lit, v];
        op set[qword[lit + NTY]] = t;
        return lit;
    };
    if[k == CV_FLOAT] {
        mut expr[bits] = qword[v + 8];
        expr[txt] = float_text[bits];
        if[txt == 0] {
            return 0;
        };
        op set[qword[lit]] = N_FLOAT;
        op set[qword[lit + NA]] = txt;
        op set[qword[lit + NB]] = cstr_len[txt];
        return lit;
    };
    if[k == CV_STR] {
        expr[stxt] = str_text[qword[v + 8], qword[v + 16]];
        op set[qword[lit]] = N_STR;
        op set[qword[lit + NA]] = stxt;
        op set[qword[lit + NB]] = cstr_len[stxt];
        return lit;
    };
    if[k == CV_AGG && t != 0 && qword[t] == TY_STORE && qword[v + 8] != 0] {
        // store[f = literal, ...]
        expr[sd] = qword[t + TC];
        expr[head] = fe_alloc[8];
        mut expr[i] = 0;
        mut expr[m] = qword[sd + NC];
        limit[][m != 0][] {
            if[qword[m] == N_FIELD] {
                expr[fv] = cte_literal[qword[v + 24 + i * 8], qword[m + NTY], like];
                if[fv == 0] {
                    return 0;
                };
                expr[na] = fe_alloc[NODE_SIZE];
                eval fe_copy[na, like, NODE_SIZE];
                op set[qword[na]] = N_NAMEDARG;
                op set[qword[na + NA]] = qword[m + NA];
                op set[qword[na + NB]] = qword[m + NB];
                op set[qword[na + NC]] = fv;
                op set[qword[na + ND]] = T_EQ;
                op set[qword[na + NE]] = qword[m + NSYM];
                op set[qword[na + NF]] = 0;
                op set[qword[na + NNEXT]] = 0;
                op set[qword[na + NTY]] = qword[m + NTY];
                eval list_append[head, na];
                op set[i] += 1;
            };
            op set[m] = qword[m + NNEXT];
        };
        op set[qword[lit]] = N_APPLY;
        op set[qword[lit + NA]] = 0;
        op set[qword[lit + NB]] = qword[head];
        op set[qword[lit + NF]] = AK_INSTANCE;
        return lit;
    };
    return 0;
}

declare func[hex_char(d[int])] return[int] {
    if[d < 10] {
        return 48 + d;
    };
    return 87 + d;
}
