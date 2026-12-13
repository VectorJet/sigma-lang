// sigc/codegen.sig — the sigc code generator, written in Sigma.
//
// Replaces seed/codegen.sig and must emit byte-identical assembly: the same
// BSS/data layout pass, the same text pass, the same labels and counters,
// and the same diagnostics.
//
// ── Interface ───────────────────────────────────────────────────────────
//   codegen_run(AST_PROGRAM) -> 1 ok / 0 failed (the output file is
//       removed on failure)
//   ident_equal(a, b) -> 1 if the two lexer-style identifiers match;
//   resolve_ns_alias(name) -> the real module name for a use[x as y]
//       alias, else name.
//   out_path_ptr (qword: the output path, set by `-o`), object_mode
//       (qword: 1 for --object).
//
// Output is buffered and written in large chunks; the seed made one write
// syscall per string (one per byte for @asm bodies). Only the bytes of
// the output file are observable, and on failure the file is removed.
//
// ── Layout ──────────────────────────────────────────────────────────────
// The @asm block is the ABI shim: the exported data, the tables and output
// buffer (reached through the cg_addrs table) and the syscall primitive.
// The entry points are plain Sigma functions. build.sh keeps only sigc/codegen.exports global.

declare op[codegen_abi] = @asm {
extern char_class
extern member_private_flag
extern dcolon_deprecated_flag
extern g_zork_line
extern g_zork_col
extern g_zork_name1
extern g_zork_name2
extern g_zork_type1
extern g_zork_type2
extern g_zork_count1
extern g_zork_count2
extern g_zork_node
extern g_zork_scope

global out_path_ptr
global object_mode

section .data
cg_out_file_name db "build/output.s", 0
align 8
out_path_ptr dq cg_out_file_name
cg_addrs:
    dq char_class               // +0
    dq member_private_flag      // +8
    dq dcolon_deprecated_flag   // +16
    dq g_zork_line              // +24
    dq g_zork_col               // +32
    dq g_zork_name1             // +40
    dq g_zork_name2             // +48
    dq g_zork_type1             // +56
    dq g_zork_type2             // +64
    dq g_zork_count1            // +72
    dq g_zork_count2            // +80
    dq g_zork_node              // +88
    dq g_zork_scope             // +96
    dq out_path_ptr             // +104
    dq object_mode              // +112
    dq cg_tables                // +120

section .bss
alignb 8
ffi_align_slot   resq 1         // scratch for Sigma's extern-call alignment
object_mode      resq 1
cg_tables:
    resq 2000                   // +0       bss_defined_names
    resq 3 * 256                // +16000   vec_len_init_rows
    resq 96                     // +22144   declared_ns_pointers
    resq 256                    // +22912   alias_table (128 x [alias, real])
    resq 600                    // +24960   store_op_table [store, op, decl]
    resq 800                    // +29760   store_var_reg_table [store, var]
    resq 200                    // +36160   (unused; func names live at +154080)
    resq 100                    // +37760   extern_name_table
    resq 800                    // +38560   func_var_table [name, owner]
    resb 400 * 128              // +44960   mangled_name_pool
    resq 800                    // +96160   mangled_name_keys [module, name]
    resq 200                    // +102560  func_field_table [store, field]
    resq 1600                   // +104160  local_sym_table [name, off, type, elem]
    resq 512                    // +116960  mut_sym_table [name, mutable]
    resq 200                    // +121056  nullable_var_table
    resq 40                     // +122656  break_label_stack
    resq 400                    // +122976  store_inst_table [name, store]
    resq 400                    // +126176  bss_store_inst_table [name, store]
    resq 3072                   // +129376  obj_global_pool [kind, a, b]
    resb 128                    // +153952  scratch name buffer
    resq 1000                   // +154080  func_name_table
    resb 67108864               // +162080  output buffer (64 MB)

section .text
cg_addrs_ptr:
    lea rax, [cg_addrs]
    ret

// cg_sys3(n, a, b, c) -> raw syscall result
cg_sys3:
    mov rax, rdi
    mov rdi, rsi
    mov rsi, rdx
    mov rdx, rcx
    syscall
    ret
};

extern func[cg_addrs_ptr()] return[ptr];
extern func[cg_sys3(n[int], a[int], b[int], c[int])] return[int];
extern func[ast_alloc(n[int])] return[ptr];
extern func[module_of_decl(d[ptr])] return[ptr];
extern func[is_module_name(name[ptr])] return[int];
extern func[module_member_lookup(md[ptr], name[ptr])] return[ptr];
extern func[module_func_lookup(md[ptr], name[ptr])] return[ptr];
extern func[module_store_lookup(md[ptr], name[ptr])] return[ptr];
extern func[use_decl_src(i[int])] return[void];
extern func[zork_emit(phase[int], kind[int], ctx[int])] return[void];

// table offsets in cg_tables
const[int][TB_BSS_NAMES] = 0;
const[int][TB_VEC_ROWS] = 16000;
const[int][TB_NS] = 22144;
const[int][TB_ALIAS] = 22912;
const[int][TB_STORE_OPS] = 24960;
const[int][TB_STORE_VARS] = 29760;
const[int][TB_FUNC_NAMES] = 154080;
const[int][TB_EXTERNS] = 37760;
const[int][TB_FUNC_VARS] = 38560;
const[int][TB_MANGLED] = 44960;
const[int][TB_MANGLED_KEYS] = 96160;
const[int][TB_FUNC_FIELDS] = 102560;
const[int][TB_LOCALS] = 104160;
const[int][TB_MUT] = 116960;
const[int][TB_NULLABLE] = 121056;
const[int][TB_BREAKS] = 122656;
const[int][TB_INST] = 122976;
const[int][TB_BSS_INST] = 126176;
const[int][TB_OBJ] = 129376;
const[int][TB_SCRATCH] = 153952;
const[int][TB_OUT] = 162080;
const[int][OUT_FLUSH_AT] = 62914560;

// Zork reporting globals (in semantic) — offsets in cg_addrs
const[int][ZA_LINE] = 24;
const[int][ZA_COL] = 32;
const[int][ZA_NAME1] = 40;
const[int][ZA_NAME2] = 48;
const[int][ZA_TYPE1] = 56;
const[int][ZA_TYPE2] = 64;
const[int][ZA_COUNT1] = 72;
const[int][ZA_COUNT2] = 80;
const[int][ZA_NODE] = 88;
const[int][ZA_SCOPE] = 96;

// legacy type ids (local_sym_table)
const[int][TYPE_INT] = 1;
const[int][TYPE_STR] = 2;
const[int][TYPE_BYTE] = 4;

// state (zero at load; codegen_run runs once per process)
expr[G_a] = 0;              // cg_addrs
expr[G_t] = 0;              // cg_tables
expr[G_cc] = 0;             // char_class
expr[G_obj] = 0;            // --object
expr[G_ob] = 0;             // output buffer
expr[G_op] = 0;             // output write position
expr[G_fd] = 0;             // output fd
expr[G_prog] = 0;           // the program node
expr[G_label] = 0;          // label_counter
expr[G_bss_cnt] = 0;        // bss_defined_count
expr[G_vec_cnt] = 0;        // vec_len_init_count
expr[G_ns_cnt] = 0;         // declared_ns_count
expr[G_alias_cnt] = 0;
expr[G_sop_cnt] = 0;        // store_op_table_count
expr[G_svr_cnt] = 0;        // store_var_reg_count
expr[G_err] = 0;            // codegen_error_flag
expr[G_fn_cnt] = 0;         // func_name_count
expr[G_ext_cnt] = 0;        // extern_name_count
expr[G_ffi_call] = 0;       // ffi_call_flag
expr[G_ffi_bytes] = 0;      // ffi_stack_bytes
expr[G_fv_cnt] = 0;         // func_var_count
expr[G_scope] = 0;          // current_func_scope_ptr
expr[G_mod] = 0;            // current_module_ptr
expr[G_owner] = 0;          // g_mod_owner_ptr
expr[G_mp_cnt] = 0;         // mangled_pool_count
expr[G_ff_cnt] = 0;         // func_field_count
expr[G_store] = 0;          // current_store_name_ptr
expr[G_loc_cnt] = 0;        // local_sym_count
expr[G_stack] = 0;          // local_stack_size
expr[G_epi] = 0;            // current_func_epilogue_label
expr[G_mut_cnt] = 0;        // mut_sym_count
expr[G_null_cnt] = 0;       // nullable_var_count
expr[G_brk_cnt] = 0;        // break_label_count
expr[G_inst_cnt] = 0;       // store_inst_count
expr[G_binst_cnt] = 0;      // bss_store_inst_count
expr[G_obj_cnt] = 0;        // obj_global_count
expr[G_want_bounds] = 0;    // object mode: fail blocks referenced
expr[G_want_null] = 0;
expr[G_want_nullval] = 0;
expr[G_want_neglen] = 0;
expr[G_println] = 0;        // println_flag
expr[G_stderr] = 0;         // stderr_flag
expr[G_vstr_pending] = 0;   // variadic_str_pending
expr[G_resolved] = 0;       // store_var_resolved
expr[G_jt_lo] = 0;          // match jump table bounds
expr[G_jt_hi] = 0;
expr[G_ison_store] = 0;     // is_store_op_name results
expr[G_ison_op] = 0;

// ── output ──────────────────────────────────────────────────────────────

declare func[out_flush()] return[void] {
    mut expr[p] = G_ob;
    limit[][p < G_op][] {
        expr[r] = cg_sys3[1, G_fd, p, G_op - p];
        if[r <= 0] {
            break;
        };
        op set[p] += r;
    };
    op set[G_op] = G_ob;
}

declare func[ws(s[ptr])] return[void] {
    mut expr[p] = G_op;
    mut expr[q] = s;
    limit[][deref[q] != 0][q += 1] {
        op set[deref[p]] = deref[q];
        op set[p] += 1;
    };
    op set[G_op] = p;
    if[p - G_ob >= OUT_FLUSH_AT] {
        eval out_flush[];
    };
}

declare func[wc(c[int])] return[void] {
    op set[deref[G_op]] = c;
    op set[G_op] += 1;
}

// a lexer identifier (bytes of class alpha/digit, which includes >= 128)
declare func[wsl(s[ptr])] return[void] {
    mut expr[p] = G_op;
    mut expr[q] = s;
    limit[][(deref[G_cc + deref[q]] | 1) == 3][q += 1] {
        op set[deref[p]] = deref[q];
        op set[p] += 1;
    };
    op set[G_op] = p;
}

declare func[wi(v[int])] return[void] {
    // digits from the remainders of a non-positive value, so INT64_MIN works
    mut expr[n] = v;
    if[n < 0] {
        eval wc[45];
    } else {
        op set[n] = 0 - n;
    };
    expr[tmp] = G_t + TB_SCRATCH;
    mut expr[k] = 0;
    limit[][][] {
        op set[deref[tmp + k]] = 48 - (n % 10);
        op set[k] += 1;
        op set[n] = n / 10;
        if[n == 0] {
            break;
        };
    };
    limit[][k > 0][] {
        op set[k] -= 1;
        eval wc[deref[tmp + k]];
    };
}

// the templates object mode tracks (shared fail blocks it must emit)
declare func[ws_bounds_jae()] return[void] {
    op set[G_want_bounds] = 1;
    eval ws["    jae L_bounds_check_fail\n"];
}

declare func[ws_null_deref_cmp()] return[void] {
    op set[G_want_null] = 1;
    eval ws["    cmp rax, 0\n    je L_null_deref_fail\n"];
}

declare func[ws_null_value_cmp()] return[void] {
    op set[G_want_nullval] = 1;
    eval ws["    cmp rax, 0\n    je L_null_value_fail\n"];
}

declare func[ws_neg_len_js()] return[void] {
    op set[G_want_neglen] = 1;
    eval ws["    js L_neg_len_fail\n"];
}

declare func[ws_ffi_prologue()] return[void] {
    eval ws["    mov rax, rsp\n    and rax, 15\n    sub rsp, rax\n    mov [ffi_align_slot], rax\n    xor eax, eax\n"];
}

declare func[ws_ffi_epilogue()] return[void] {
    eval ws["    mov rcx, [ffi_align_slot]\n    add rsp, rcx\n"];
}

// ── reporting ───────────────────────────────────────────────────────────

declare func[zset(off[int], v[int])] return[void] {
    op set[qword[qword[G_a + off]]] = v;
}

// a C string straight to stdout
declare func[cg_print(s[ptr])] return[void] {
    mut expr[n] = 0;
    limit[][deref[s + n] != 0][n += 1] { };
    eval cg_sys3[1, 1, s + 0, n];
}

declare func[cg_emit(kind[int])] return[void] {
    eval zork_emit[2, kind, 0];
}

// abort after a reported error: discard the output, remove the file, exit 1
declare func[codegen_error_exit()] return[void] {
    op set[G_op] = G_ob;
    eval cg_sys3[3, G_fd, 0, 0];
    eval cg_sys3[87, qword[qword[G_a + 104]], 0, 0];
    eval cg_sys3[60, 1, 0, 0];
}

declare func[fatal(kind[int])] return[void] {
    eval cg_emit[kind];
    op set[G_err] = 1;
    eval codegen_error_exit[];
}

// ── identifiers ─────────────────────────────────────────────────────────

declare func[is_ident_char(c[int])] return[int] {
    if[c >= 128] {
        return 0;
    };
    if[(deref[G_cc + c] | 1) == 3] {
        return 1;
    };
    return 0;
}

declare func[ident_equal(a[ptr], b[ptr])] return[int] {
    if[G_cc == 0] {
        eval cg_setup[];
    };
    mut expr[k] = 0;
    limit[][][k += 1] {
        expr[ca] = deref[a + k];
        expr[cb] = deref[b + k];
        expr[ia] = is_ident_char[ca];
        if[ia != is_ident_char[cb]] {
            return 0;
        };
        if[ia == 0] {
            return 1;
        };
        if[ca != cb] {
            return 0;
        };
    };
    return 0;
}

declare func[ident_eq(a[ptr], b[ptr])] return[int] {
    return ident_equal[a, b];
}

// djb2 over the identifier's bytes, 128 buckets
declare func[alias_hash(p[ptr])] return[int] {
    mut expr[h] = 5381;
    limit[k = 0][is_ident_char[deref[p + k]]][k += 1] {
        op set[h] = h * 33 + deref[p + k];
    };
    return h & 127;
}

declare func[resolve_ns_alias(name[ptr])] return[ptr] {
    if[G_alias_cnt == 0] {
        return name;
    };
    expr[tb0] = G_t + TB_ALIAS;
    mut expr[e] = tb0 + alias_hash[name] * 16;
    limit[probe = 0][probe < 128][probe += 1] {
        if[qword[e] == 0] {
            return name;
        };
        if[ident_eq[qword[e], name] == 1] {
            return qword[e + 8];
        };
        op set[e] += 16;
        if[e >= tb0 + 2048] {
            op set[e] = tb0;
        };
    };
    return name;
}

declare func[is_ns_declared(name[ptr])] return[int] {
    limit[i = 0][i < G_ns_cnt][i += 1] {
        if[ident_eq[name, qword[G_t + TB_NS + i * 8]] == 1] {
            return 1;
        };
    };
    return 0;
}

// "<module>_<name>" for an imported-module decl (just the name otherwise),
// pooled so repeated calls return the same pointer
declare func[build_mangled_name(name[ptr])] return[ptr] {
    expr[keys] = G_t + TB_MANGLED_KEYS;
    limit[i = 0][i < G_mp_cnt][i += 1] {
        if[qword[keys + i * 16] == G_mod] {
            if[qword[keys + i * 16 + 8] == name] {
                return G_t + TB_MANGLED + i * 128;
            };
        };
    };
    if[G_mp_cnt >= 400] {
        return G_t + TB_MANGLED + 399 * 128;
    };
    op set[qword[keys + G_mp_cnt * 16]] = G_mod;
    op set[qword[keys + G_mp_cnt * 16 + 8]] = name;
    expr[slot] = G_t + TB_MANGLED + G_mp_cnt * 128;
    op set[G_mp_cnt] += 1;
    mut expr[o] = slot;
    if[G_mod != 0] {
        limit[k = 0][(deref[G_cc + deref[G_mod + k]] | 1) == 3][k += 1] {
            op set[deref[o]] = deref[G_mod + k];
            op set[o] += 1;
        };
        op set[deref[o]] = 95;
        op set[o] += 1;
    };
    limit[k = 0][(deref[G_cc + deref[name + k]] | 1) == 3][k += 1] {
        op set[deref[o]] = deref[name + k];
        op set[o] += 1;
    };
    op set[deref[o]] = 0;
    return slot;
}

// ── symbol tables ───────────────────────────────────────────────────────

declare func[local_sym_register(name[ptr], nbytes[int], ty[int], elem[int])] return[int] {
    expr[tb] = G_t + TB_LOCALS;
    limit[i = 0][i < G_loc_cnt][i += 1] {
        if[ident_eq[qword[tb + i * 32], name] == 1] {
            return qword[tb + i * 32 + 8];
        };
    };
    op set[G_stack] += nbytes;
    expr[off] = 0 - G_stack;
    if[G_loc_cnt < 400] {
        expr[e] = tb + G_loc_cnt * 32;
        op set[qword[e]] = name;
        op set[qword[e + 8]] = off;
        op set[qword[e + 16]] = ty;
        op set[qword[e + 24]] = elem;
        op set[G_loc_cnt] += 1;
    };
    return off;
}

// the local's table entry, or 0
declare func[local_entry(name[ptr])] return[ptr] {
    expr[tb] = G_t + TB_LOCALS;
    limit[i = 0][i < G_loc_cnt][i += 1] {
        if[ident_eq[qword[tb + i * 32], name] == 1] {
            return tb + i * 32;
        };
    };
    return 0;
}

declare func[local_sym_lookup(name[ptr])] return[int] {
    expr[e] = local_entry[name];
    if[e == 0] {
        return 0;
    };
    return qword[e + 8];
}

declare func[local_sym_type(name[ptr])] return[int] {
    expr[e] = local_entry[name];
    if[e == 0] {
        return TYPE_INT;
    };
    return qword[e + 16];
}

// a global (or store) vec declared vec[byte...]
declare func[lookup_global_byte_vec(name[ptr])] return[int] {
    if[G_prog == 0] {
        return 0;
    };
    expr[body] = qword[G_prog + 16];
    expr[n] = qword[G_prog + 24];
    limit[i = 0][i < n][i += 1] {
        expr[d] = qword[body + i * 8];
        if[d != 0 && (qword[d] & 4294967295) == 35] {
            if[ident_eq[name, qword[d + 24]] == 1] {
                expr[et] = qword[d + 16];
                if[et != 0 && deref[et] == 98] {
                    return 1;
                };
            };
        };
    };
    limit[i = 0][i < n][i += 1] {
        expr[d] = qword[body + i * 8];
        if[d != 0 && (qword[d] & 4294967295) == 3] {
            expr[fields] = qword[d + 24];
            limit[j = 0][j < qword[d + 32]][j += 1] {
                expr[f] = qword[fields + j * 8];
                if[f != 0 && (qword[f] & 4294967295) == 35] {
                    if[ident_eq[name, qword[f + 24]] == 1] {
                        expr[et] = qword[f + 16];
                        if[et != 0 && deref[et] == 98] {
                            return 1;
                        };
                    };
                };
            };
        };
    };
    return 0;
}

declare func[local_sym_elem_size(name[ptr])] return[int] {
    expr[e] = local_entry[name];
    if[e != 0] {
        return qword[e + 24];
    };
    if[lookup_global_byte_vec[name] == 1] {
        return 1;
    };
    return 8;
}

declare func[name_in(tb[ptr], n[int], name[ptr])] return[int] {
    limit[i = 0][i < n][i += 1] {
        if[ident_eq[name, qword[tb + i * 8]] == 1] {
            return 1;
        };
    };
    return 0;
}

declare func[is_func_name(name[ptr])] return[int] {
    return name_in[G_t + TB_FUNC_NAMES, G_fn_cnt, name];
}

declare func[is_extern_func(name[ptr])] return[int] {
    return name_in[G_t + TB_EXTERNS, G_ext_cnt, name];
}

// function-pointer variables, scoped to the function that declares them
// (owner 0 = global, visible everywhere)
declare func[func_var_register(name[ptr])] return[void] {
    expr[tb] = G_t + TB_FUNC_VARS;
    expr[scope] = G_scope;
    expr[cnt] = G_fv_cnt;
    limit[i = 0][i < cnt][i += 1] {
        if[ident_eq[qword[tb + i * 16], name] != 0] {
            expr[owner] = qword[tb + i * 16 + 8];
            if[owner == scope] {
                return;
            };
            if[owner != 0 && scope != 0] {
                if[ident_eq[owner, scope] != 0] {
                    return;
                };
            };
        };
    };
    if[cnt >= 400] {
        return;
    };
    op set[qword[tb + cnt * 16]] = name;
    op set[qword[tb + cnt * 16 + 8]] = scope;
    op set[G_fv_cnt] = cnt + 1;
}

declare func[func_var_lookup(name[ptr])] return[int] {
    expr[tb] = G_t + TB_FUNC_VARS;
    limit[i = 0][i < G_fv_cnt][i += 1] {
        if[ident_eq[qword[tb + i * 16], name] != 0] {
            expr[owner] = qword[tb + i * 16 + 8];
            if[owner == 0] {
                return 1;
            };
            if[G_scope != 0] {
                if[ident_eq[owner, G_scope] != 0] {
                    return 1;
                };
            };
        };
    };
    return 0;
}

declare func[func_field_lookup(sn[ptr], field[ptr])] return[int] {
    expr[tb] = G_t + TB_FUNC_FIELDS;
    limit[i = 0][i < G_ff_cnt][i += 1] {
        if[ident_eq[qword[tb + i * 16], sn] != 0] {
            if[ident_eq[qword[tb + i * 16 + 8], field] != 0] {
                return 1;
            };
        };
    };
    return 0;
}

declare func[func_field_register(sn[ptr], field[ptr])] return[void] {
    if[func_field_lookup[sn, field] != 0] {
        return;
    };
    if[G_ff_cnt >= 100] {
        return;
    };
    expr[tb] = G_t + TB_FUNC_FIELDS;
    op set[qword[tb + G_ff_cnt * 16]] = sn;
    op set[qword[tb + G_ff_cnt * 16 + 8]] = field;
    op set[G_ff_cnt] += 1;
}

// an AST type node that is func[...] or a union with a func branch
declare func[type_node_is_func(tn[ptr])] return[int] {
    if[tn == 0] {
        return 0;
    };
    expr[ty] = qword[tn] & 4294967295;
    if[ty == 48] {
        return 1;
    };
    if[ty != 40] {
        return 0;
    };
    if[type_node_is_func[qword[tn + 8]] != 0] {
        return 1;
    };
    return type_node_is_func[qword[tn + 16]];
}

declare func[pair_lookup(tb[ptr], n[int], name[ptr])] return[ptr] {
    limit[i = 0][i < n][i += 1] {
        if[ident_eq[qword[tb + i * 16], name] == 1] {
            return qword[tb + i * 16 + 8];
        };
    };
    return 0;
}

declare func[store_inst_lookup(name[ptr])] return[ptr] {
    return pair_lookup[G_t + TB_INST, G_inst_cnt, name];
}

declare func[bss_store_inst_lookup(name[ptr])] return[ptr] {
    return pair_lookup[G_t + TB_BSS_INST, G_binst_cnt, name];
}

declare func[inst_add(tb[ptr], is_bss[int], name[ptr], sn[ptr])] return[void] {
    mut expr[n] = G_inst_cnt;
    if[is_bss != 0] {
        op set[n] = G_binst_cnt;
    };
    if[n >= 200] {
        return;
    };
    op set[qword[tb + n * 16]] = name;
    op set[qword[tb + n * 16 + 8]] = sn;
    if[is_bss != 0] {
        op set[G_binst_cnt] += 1;
    } else {
        op set[G_inst_cnt] += 1;
    };
}

// bind: expr[name] = v (with optional type). Registers function-pointer
// binds: a func type, addr[func], a copy of a func var, or a copy of a
// func-typed store field (store[f] or a store instance's p.f).
declare func[maybe_register_func_var(b[ptr])] return[void] {
    expr[tn] = qword[b + 32];
    if[tn != 0] {
        if[type_node_is_func[tn] != 0] {
            eval func_var_register[qword[b + 16]];
            return;
        };
    };
    expr[v] = qword[b + 24];
    if[v == 0] {
        return;
    };
    expr[vty] = qword[v] & 4294967295;
    mut expr[yes] = 0;
    if[vty == 33] {
        expr[t] = qword[v + 16];
        if[t != 0 && (qword[t] & 4294967295) == 25] {
            op set[yes] = is_func_name[qword[t + 16]];
        };
    } elif[vty == 25] {
        op set[yes] = func_var_lookup[qword[v + 16]];
    } elif[vty == 26] {
        expr[bnode] = qword[v + 8];
        if[(qword[bnode] & 4294967295) != 25] {
            return;
        };
        if[qword[v + 24] == 1] {
            expr[a] = qword[qword[v + 16]];
            if[(qword[a] & 4294967295) != 25] {
                return;
            };
            op set[yes] = func_field_lookup[qword[bnode + 16], qword[a + 16]];
        } elif[((qword[v] >> 32) & 4294967295) == 1] {
            expr[sn] = bss_store_inst_lookup[qword[bnode + 16]];
            if[sn == 0] {
                return;
            };
            op set[yes] = func_field_lookup[sn, qword[v + 16]];
        };
    };
    if[yes != 0] {
        eval func_var_register[qword[b + 16]];
    };
}

// an op name of some store (the matching store/op names in G_ison_*)
declare func[is_store_op_name(name[ptr])] return[int] {
    expr[tb] = G_t + TB_STORE_OPS;
    limit[i = 0][i < G_sop_cnt][i += 1] {
        if[ident_eq[qword[tb + i * 24 + 8], name] == 1] {
            op set[G_ison_store] = qword[tb + i * 24];
            op set[G_ison_op] = qword[tb + i * 24 + 8];
            return 1;
        };
    };
    return 0;
}

declare func[mut_sym_define(name[ptr], mutable[int])] return[void] {
    if[G_mut_cnt >= 256] {
        return;
    };
    expr[tb] = G_t + TB_MUT;
    op set[qword[tb + G_mut_cnt * 16]] = name;
    op set[qword[tb + G_mut_cnt * 16 + 8]] = mutable;
    op set[G_mut_cnt] += 1;
}

// 0 = unknown, else 1 + mutable flag (first definition wins)
declare func[mut_sym_lookup(name[ptr])] return[int] {
    expr[tb] = G_t + TB_MUT;
    limit[i = 0][i < G_mut_cnt][i += 1] {
        if[ident_eq[qword[tb + i * 16], name] == 1] {
            return qword[tb + i * 16 + 8] + 1;
        };
    };
    return 0;
}

declare func[store_var_lookup(sn[ptr], vname[ptr])] return[int] {
    expr[tb] = G_t + TB_STORE_VARS;
    limit[i = 0][i < G_svr_cnt][i += 1] {
        if[ident_eq[qword[tb + i * 16], sn] == 1] {
            if[ident_eq[qword[tb + i * 16 + 8], vname] == 1] {
                return 1;
            };
        };
    };
    return 0;
}

declare func[is_store_name(name[ptr])] return[int] {
    expr[tb] = G_t + TB_STORE_VARS;
    limit[i = 0][i < G_svr_cnt][i += 1] {
        if[ident_eq[qword[tb + i * 16], name] == 1] {
            return 1;
        };
    };
    return 0;
}

declare func[find_store_node(sn[ptr])] return[ptr] {
    if[G_prog == 0] {
        return 0;
    };
    expr[body] = qword[G_prog + 16];
    limit[i = 0][i < qword[G_prog + 24]][i += 1] {
        expr[d] = qword[body + i * 8];
        if[d != 0 && (qword[d] & 4294967295) == 3] {
            if[ident_eq[sn, qword[d + 16]] == 1] {
                return d;
            };
        };
    };
    return 0;
}

// byte offset of a store's data field (field decls and consts take a slot
// each, in order), or -1
declare func[find_store_field_offset(sn[ptr], field[ptr])] return[int] {
    expr[d] = find_store_node[sn];
    if[d == 0] {
        return 0 - 1;
    };
    expr[fields] = qword[d + 24];
    mut expr[slot] = 0;
    limit[i = 0][i < qword[d + 32]][i += 1] {
        expr[f] = qword[fields + i * 8];
        expr[fty] = qword[f] & 4294967295;
        mut expr[fname] = 0;
        if[fty == 30] {
            op set[fname] = qword[f + 16];
        } elif[fty == 12] {
            op set[fname] = qword[f + 24];
        };
        if[fname != 0] {
            if[ident_eq[fname, field] == 1] {
                return slot * 8;
            };
            op set[slot] += 1;
        };
    };
    return 0 - 1;
}

// 1 if the named store field (or vec) is declared public, 0 otherwise
declare func[store_field_is_public(sn[ptr], field[ptr])] return[int] {
    if[G_prog == 0] {
        return 0;
    };
    expr[body] = qword[G_prog + 16];
    limit[i = 0][i < qword[G_prog + 24]][i += 1] {
        expr[d] = qword[body + i * 8];
        if[d != 0 && (qword[d] & 4294967295) == 3] {
            if[ident_eq[sn, qword[d + 16]] == 1] {
                expr[fields] = qword[d + 24];
                limit[j = 0][j < qword[d + 32]][j += 1] {
                    expr[f] = qword[fields + j * 8];
                    if[f != 0] {
                        expr[fty] = qword[f] & 4294967295;
                        mut expr[fname] = 0;
                        if[fty == 30] {
                            op set[fname] = qword[f + 16];
                        } elif[fty == 35] {
                            op set[fname] = qword[f + 24];
                        };
                        if[fname != 0] {
                            if[ident_eq[field, fname] == 1] {
                                if[((qword[f] >> 32) & 2) != 0] {
                                    return 1;
                                };
                                return 0;
                            };
                        };
                    };
                };
            };
        };
    };
    return 0;
}

declare func[is_global_var_declared(name[ptr])] return[int] {
    if[G_store != 0] {
        if[store_var_lookup[G_store, name] == 1] {
            return 1;
        };
    };
    return name_in[G_t + TB_BSS_NAMES, G_bss_cnt, name];
}

declare func[is_nullable_type(tn[ptr])] return[int] {
    if[tn == 0] {
        return 0;
    };
    expr[ty] = qword[tn] & 4294967295;
    if[ty == 31] {
        if[ident_eq[qword[tn + 8], "null"] != 0] {
            return 1;
        };
        return 0;
    };
    if[ty == 40] {
        if[is_nullable_type[qword[tn + 8]] != 0] {
            return 1;
        };
        if[is_nullable_type[qword[tn + 16]] != 0] {
            return 1;
        };
    };
    return 0;
}

declare func[register_nullable_var(name[ptr])] return[void] {
    expr[tb] = G_t + TB_NULLABLE;
    if[name_in[tb, G_null_cnt, name] != 0] {
        return;
    };
    if[G_null_cnt >= 100] {
        return;
    };
    op set[qword[tb + G_null_cnt * 8]] = name;
    op set[G_null_cnt] += 1;
}

declare func[is_nullable_var(name[ptr])] return[int] {
    return name_in[G_t + TB_NULLABLE, G_null_cnt, name];
}

declare func[record_vec_len_init(sn[ptr], name[ptr], count[int])] return[void] {
    if[G_vec_cnt >= 256] {
        return;
    };
    expr[e] = G_t + TB_VEC_ROWS + G_vec_cnt * 24;
    op set[qword[e]] = sn;
    op set[qword[e + 8]] = name;
    op set[qword[e + 16]] = count;
    op set[G_vec_cnt] += 1;
}

declare func[obj_record(a[ptr], b[ptr], kind[int])] return[void] {
    if[G_obj_cnt >= 1024] {
        return;
    };
    expr[e] = G_t + TB_OBJ + G_obj_cnt * 24;
    op set[qword[e]] = kind;
    op set[qword[e + 8]] = a;
    op set[qword[e + 16]] = b;
    op set[G_obj_cnt] += 1;
}

// ── emission helpers ────────────────────────────────────────────────────

declare func[w_var(name[ptr])] return[void] {
    eval ws["var_"];
    eval wsl[name];
}

// var_<store>_<name>
declare func[w_svar(sn[ptr], name[ptr])] return[void] {
    eval ws["var_"];
    eval wsl[sn];
    eval ws["_"];
    eval wsl[name];
}

declare func[w_label(prefix[ptr], n[int])] return[void] {
    eval ws[prefix];
    eval wi[n];
    eval ws[":\n"];
}

declare func[w_jump(prefix[ptr], n[int])] return[void] {
    eval ws[prefix];
    eval wi[n];
    eval ws["\n"];
}

declare func[next_label()] return[int] {
    expr[n] = G_label;
    op set[G_label] += 1;
    return n;
}

declare func[emit_local_var_load(name[ptr], off[int])] return[void] {
    if[local_sym_type[name] == TYPE_BYTE] {
        eval ws["    movzx rax, byte [rbp "];
    } else {
        eval ws["    mov rax, [rbp "];
    };
    eval wi[off];
    eval ws["]\n"];
}

declare func[emit_local_var_store(name[ptr], off[int])] return[void] {
    if[local_sym_type[name] == TYPE_BYTE] {
        eval ws["    pop rbx\n    mov byte [rbp "];
        eval wi[off];
        eval ws["], bl\n"];
    } else {
        eval ws["    pop rax\n    mov [rbp "];
        eval wi[off];
        eval ws["], rax\n"];
    };
}

// a string literal's bytes as a NASM backtick string, with its _len equ
declare func[emit_string_data(n[ptr], counter[int])] return[void] {
    eval ws["\nsection .data\nstr_lit_"];
    eval wi[counter];
    eval ws[" db `"];
    expr[s] = qword[n + 16];
    expr[len] = qword[n + 24];
    limit[i = 0][i < len][i += 1] {
        expr[c] = deref[s + i];
        if[c == 0] {
            eval ws["\\0"];
        } elif[c == 9] {
            eval ws["\\t"];
        } elif[c == 10] {
            eval ws["\\n"];
        } elif[c == 13] {
            eval ws["\\r"];
        } elif[c == 92] {
            eval ws["\\\\"];
        } elif[c == 96] {
            eval ws["\\`"];
        } elif[c < 32 || c > 126] {
            eval wc[92];
            eval wc[120];
            expr[hi] = c >> 4;
            expr[lo] = c & 15;
            if[hi < 10] {
                eval wc[hi + 48];
            } else {
                eval wc[hi + 87];
            };
            if[lo < 10] {
                eval wc[lo + 48];
            } else {
                eval wc[lo + 87];
            };
        } else {
            eval wc[c];
        };
    };
    eval ws["`, 0\nstr_lit_"];
    eval wi[counter];
    eval ws["_len equ $ - str_lit_"];
    eval wi[counter];
    eval ws[" - 1\nsection .text\n"];
}

// does needle (a C string) occur in the len bytes at p
declare func[obj_scan_needle(p[ptr], len[int], needle[ptr])] return[int] {
    mut expr[n] = 0;
    limit[][deref[needle + n] != 0][n += 1] { };
    if[len - n < 0] {
        return 0;
    };
    limit[i = 0][i <= len - n][i += 1] {
        mut expr[j] = 0;
        limit[][j < n][j += 1] {
            if[deref[p + i + j] != deref[needle + j]] {
                break;
            };
        };
        if[j == n] {
            return 1;
        };
    };
    return 0;
}

declare func[asm_body_marks_fails(p[ptr], len[int])] return[void] {
    if[obj_scan_needle[p, len, "L_bounds_check_fail"]] {
        op set[G_want_bounds] = 1;
    };
    if[obj_scan_needle[p, len, "L_null_deref_fail"]] {
        op set[G_want_null] = 1;
    };
    if[obj_scan_needle[p, len, "L_null_value_fail"]] {
        op set[G_want_nullval] = 1;
    };
    if[obj_scan_needle[p, len, "L_neg_len_fail"]] {
        op set[G_want_neglen] = 1;
    };
}

// an @asm body, with // comments turned into ;
declare func[write_asm_block(p[ptr], len[int])] return[void] {
    if[G_obj != 0] {
        eval asm_body_marks_fails[p, len];
    };
    mut expr[i] = 0;
    mut expr[o] = G_op;
    limit[][i < len][] {
        expr[c] = deref[p + i];
        if[c == 47 && i + 1 < len && deref[p + i + 1] == 47] {
            op set[deref[o]] = 59;
            op set[deref[o + 1]] = 32;
            op set[o] += 2;
            op set[i] += 2;
        } else {
            op set[deref[o]] = c;
            op set[o] += 1;
            op set[i] += 1;
        };
        if[o - G_ob >= OUT_FLUSH_AT] {
            op set[G_op] = o;
            eval out_flush[];
            op set[o] = G_op;
        };
    };
    op set[G_op] = o;
}

// the body's last non-blank line is a bare `ret`
declare func[asm_body_ends_with_ret(p[ptr], len[int])] return[int] {
    mut expr[e] = p + len;
    limit[][e != p][] {
        expr[c] = deref[e - 1];
        if[c != 32 && c != 9 && c != 13 && c != 10] {
            break;
        };
        op set[e] -= 1;
    };
    if[e == p] {
        return 0;
    };
    mut expr[s] = e;
    limit[][s != p && deref[s - 1] != 10][s -= 1] { };
    limit[][s < e && (deref[s] == 32 || deref[s] == 9)][s += 1] { };
    if[s >= e] {
        return 0;
    };
    if[deref[s] != 114 || deref[s + 1] != 101 || deref[s + 2] != 116] {
        return 0;
    };
    expr[after] = s + 3;
    if[after == e] {
        return 1;
    };
    expr[c] = deref[after];
    if[c == 13 || c == 10] {
        return 1;
    };
    return 0;
}

declare func[emit_fail_block(want[int], text[ptr])] return[void] {
    if[G_obj != 0 && want == 0] {
        return;
    };
    eval ws[text];
}

declare func[emit_obj_globals()] return[void] {
    expr[pool] = G_t + TB_OBJ;
    limit[i = 0][i < G_obj_cnt][i += 1] {
        expr[e] = pool + i * 24;
        expr[kind] = qword[e];
        eval ws["global "];
        if[kind == 1] {
            eval wsl[qword[e + 8]];
        } elif[kind == 2] {
            eval wsl[qword[e + 8]];
            eval ws["_"];
            eval wsl[qword[e + 16]];
        } else {
            eval ws[qword[e + 8]];
        };
        eval ws["\n"];
    };
    limit[i = 0][i < G_bss_cnt][i += 1] {
        eval ws["global var_"];
        eval wsl[qword[G_t + TB_BSS_NAMES + i * 8]];
        eval ws["\n"];
    };
    expr[sv] = G_t + TB_STORE_VARS;
    limit[i = 0][i < G_svr_cnt][i += 1] {
        eval ws["global var_"];
        eval wsl[qword[sv + i * 16]];
        eval ws["_"];
        eval wsl[qword[sv + i * 16 + 8]];
        eval ws["\n"];
    };
}

// ── local variables ─────────────────────────────────────────────────────

declare func[scan_local_vars_block(body[ptr], n[int])] return[void] {
    limit[i = 0][i < n][i += 1] {
        eval scan_local_vars_node[qword[body + i * 8]];
    };
}

declare func[scan_local_vars_node(nd[ptr])] return[void] {
    if[nd == 0] {
        return;
    };
    expr[ty] = qword[nd] & 4294967295;
    if[ty == 6] {
        eval local_sym_register[qword[nd + 16], 8, TYPE_INT, 8];
        expr[v] = qword[nd + 24];
        if[v != 0 && (qword[v] & 4294967295) == 42] {
            eval inst_add[G_t + TB_INST, 0, qword[nd + 16], qword[v + 8]];
        };
    } elif[ty == 35] {
        mut expr[sz] = qword[qword[nd + 32] + 16];
        mut expr[elem] = 8;
        expr[et] = qword[nd + 16];
        if[et != 0 && deref[et] == 98] {
            op set[elem] = 1;
        };
        if[elem != 1] {
            op set[sz] = sz << 3;
        };
        op set[sz] = (sz + 7) & (0 - 8);
        eval local_sym_register[qword[nd + 24], sz, TYPE_INT, elem];
        op set[G_stack] += 8;
    } elif[ty == 9] {
        expr[init] = qword[nd + 16];
        if[init != 0 && (qword[init] & 4294967295) == 37] {
            eval local_sym_register[qword[init + 16], 8, TYPE_INT, 8];
            eval mut_sym_define[qword[init + 16], 1];
        };
        eval scan_local_vars_block[qword[nd + 24], qword[nd + 32]];
    } elif[ty == 11] {
        eval scan_local_vars_block[qword[nd + 24], qword[nd + 32]];
    } elif[ty == 10] {
        eval scan_local_vars_block[qword[nd + 32], qword[nd + 40]];
    } elif[ty == 44] {
        mut expr[x] = nd;
        limit[][x != 0][] {
            eval scan_local_vars_block[qword[x + 24], qword[x + 32]];
            op set[x] = qword[x + 40];
        };
    } elif[ty == 45] {
        expr[cases] = qword[nd + 24];
        limit[i = 0][i < qword[nd + 32]][i += 1] {
            expr[c] = qword[cases + i * 8];
            eval scan_local_vars_block[qword[c + 32], qword[c + 40]];
        };
        if[qword[nd + 40] != 0] {
            eval scan_local_vars_block[qword[nd + 40], qword[nd + 48]];
        };
    };
}

declare func[init_local_vec_lengths_block(body[ptr], n[int])] return[void] {
    limit[i = 0][i < n][i += 1] {
        eval init_local_vec_lengths_node[qword[body + i * 8]];
    };
}

declare func[init_local_vec_lengths_node(nd[ptr])] return[void] {
    if[nd == 0] {
        return;
    };
    expr[ty] = qword[nd] & 4294967295;
    if[ty == 35] {
        expr[off] = local_sym_lookup[qword[nd + 24]];
        if[off == 0] {
            return;
        };
        eval ws["    mov qword [rbp "];
        eval wi[off - 8];
        eval ws["], "];
        eval wi[qword[qword[nd + 32] + 16]];
        eval ws["\n"];
    } elif[ty == 9 || ty == 11] {
        eval init_local_vec_lengths_block[qword[nd + 24], qword[nd + 32]];
    } elif[ty == 10] {
        eval init_local_vec_lengths_block[qword[nd + 32], qword[nd + 40]];
    } elif[ty == 44] {
        mut expr[x] = nd;
        limit[][x != 0][] {
            eval init_local_vec_lengths_block[qword[x + 24], qword[x + 32]];
            op set[x] = qword[x + 40];
        };
    } elif[ty == 45] {
        expr[cases] = qword[nd + 24];
        limit[i = 0][i < qword[nd + 32]][i += 1] {
            expr[c] = qword[cases + i * 8];
            eval init_local_vec_lengths_block[qword[c + 32], qword[c + 40]];
        };
        if[qword[nd + 40] != 0] {
            eval init_local_vec_lengths_block[qword[nd + 40], qword[nd + 48]];
        };
    };
}

// the frame of a func/op decl d: locals, `sub rsp`, local vec lengths, and
// the register params spilled to their slots
declare func[emit_stack_prologue(d[ptr])] return[void] {
    op set[G_loc_cnt] = 0;
    op set[G_stack] = 0;
    op set[G_inst_cnt] = 0;
    expr[params] = qword[d + 24];
    expr[pc] = qword[d + 32];
    limit[i = 0][i < pc][i += 1] {
        expr[p] = qword[params + i * 8];
        eval local_sym_register[qword[p + 16], 8, TYPE_INT, 8];
        expr[tn] = qword[p + 24];
        if[tn != 0 && (qword[tn] & 4294967295) == 31] {
            if[type_node_is_func[tn] == 0] {
                eval inst_add[G_t + TB_INST, 0, qword[p + 16], qword[tn + 8]];
            };
        };
    };
    mut expr[body] = qword[d + 40];
    mut expr[bc] = qword[d + 48];
    if[(qword[d] & 4294967295) == 4] {
        op set[body] = qword[d + 48];
        op set[bc] = qword[d + 56];
    };
    if[bc != 0] {
        eval scan_local_vars_block[body, bc];
    };
    eval ws["    push rbp\n    mov rbp, rsp\n"];
    if[G_stack != 0] {
        eval ws["    sub rsp, "];
        eval wi[(G_stack + 15) & (0 - 16)];
        eval ws["\n"];
        if[bc != 0] {
            eval init_local_vec_lengths_block[body, bc];
        };
    };
    limit[i = 0][i < pc && i < 6][i += 1] {
        expr[off] = local_sym_lookup[qword[qword[params + i * 8] + 16]];
        eval ws["    mov [rbp "];
        eval wi[off];
        eval ws["], "];
        if[i == 0] {
            eval ws["rdi"];
        } elif[i == 1] {
            eval ws["rsi"];
        } elif[i == 2] {
            eval ws["rdx"];
        } elif[i == 3] {
            eval ws["rcx"];
        } elif[i == 4] {
            eval ws["r8"];
        } else {
            eval ws["r9"];
        };
        eval ws["\n"];
    };
}

// a dot chain p.a.b on store instances: emits the slot reads and pushes
// the field value (C028 when a link does not resolve)
declare func[walk_member_chain(m[ptr])] return[void] {
    expr[bnode] = qword[m + 8];
    expr[field] = qword[m + 16];
    expr[bty] = qword[bnode] & 4294967295;
    if[bty == 26] {
        eval walk_member_chain[bnode];
        expr[off] = find_store_field_offset[qword[bnode + 16], field];
        if[off == 0 - 1] {
            eval fatal[28];
        };
        eval ws["    pop rax\n    mov rax, [rax + "];
        eval wi[off];
        eval ws["]\n    push rax\n"];
        return;
    };
    if[bty != 25] {
        eval fatal[28];
    };
    expr[sn] = store_inst_lookup[qword[bnode + 16]];
    if[sn == 0] {
        eval fatal[28];
    };
    expr[off] = find_store_field_offset[sn, field];
    if[off == 0 - 1] {
        eval fatal[28];
    };
    expr[slot] = local_sym_lookup[qword[bnode + 16]];
    eval ws["    mov rax, [rbp "];
    eval wi[slot];
    eval ws["]\n    mov rax, [rax + "];
    eval wi[off];
    eval ws["]\n    push rax\n"];
}

// ── setup and program validation ────────────────────────────────────────

declare func[cg_setup()] return[void] {
    op set[G_a] = cg_addrs_ptr[];
    op set[G_cc] = qword[G_a];
    op set[G_t] = qword[G_a + 120];
    op set[G_ob] = G_t + TB_OUT;
    if[G_op == 0] {
        op set[G_op] = G_ob;
    };
}

// C022 (no decls / no funcs), C021 (no main), C023 (duplicate func), C024
// (duplicate namespace); object mode also collects the exported labels
declare func[validate_program(prog[ptr])] return[int] {
    eval zset[ZA_LINE, 0];
    eval zset[ZA_COL, 0];
    expr[body] = qword[prog + 16];
    expr[n] = qword[prog + 24];
    if[n == 0] {
        eval cg_emit[22];
        op set[G_err] = 1;
        return 0;
    };
    mut expr[funcs] = 0;
    mut expr[has_main] = 0;
    op set[G_fn_cnt] = 0;
    limit[i = 0][i < n][i += 1] {
        expr[d] = qword[body + i * 8];
        expr[ty] = qword[d] & 4294967295;
        if[G_obj != 0] {
            if[ty == 4] {
                if[qword[d + 72] == 1] {
                    eval add_extern_func[qword[d + 16]];
                } else {
                    op set[G_mod] = module_of_decl[d];
                    eval obj_record[build_mangled_name[qword[d + 16]], 0, 0];
                    op set[G_mod] = 0;
                    if[module_of_decl[d] == 0] {
                        eval add_func_name[qword[d + 16]];
                    };
                };
            } elif[ty == 5] {
                eval obj_record[qword[d + 16], 0, 1];
            } elif[ty == 3] {
                expr[fields] = qword[d + 24];
                limit[j = 0][j < qword[d + 32]][j += 1] {
                    expr[f] = qword[fields + j * 8];
                    expr[fty] = qword[f] & 4294967295;
                    if[fty == 4] {
                        eval obj_record[qword[f + 16], 0, 1];
                        eval obj_record[qword[d + 16], qword[f + 16], 2];
                    } elif[fty == 5] {
                        eval obj_record[qword[d + 16], qword[f + 16], 2];
                    };
                };
            };
        } elif[ty == 4] {
            if[module_of_decl[d] == 0] {
                if[qword[d + 72] == 1] {
                    eval add_extern_func[qword[d + 16]];
                } else {
                    op set[funcs] += 1;
                    eval add_func_name[qword[d + 16]];
                    if[ident_eq[qword[d + 16], "main"] == 1] {
                        op set[has_main] = 1;
                    };
                };
            };
        };
    };
    if[G_obj == 0] {
        if[funcs == 0] {
            eval cg_emit[22];
            op set[G_err] = 1;
            return 0;
        };
        if[has_main != 1] {
            eval cg_emit[21];
            op set[G_err] = 1;
            return 0;
        };
    };
    // duplicate main-file functions
    limit[i = 0][i < n][i += 1] {
        expr[d] = qword[body + i * 8];
        if[(qword[d] & 4294967295) == 4 && module_of_decl[d] == 0] {
            expr[name] = qword[d + 16];
            limit[j = i + 1][j < n][j += 1] {
                expr[d2] = qword[body + j * 8];
                if[(qword[d2] & 4294967295) == 4] {
                    if[ident_eq[name, qword[d2 + 16]] == 1] {
                        eval zset[ZA_NAME1, name];
                        eval zset[ZA_NODE, d2];
                        eval cg_emit[23];
                        op set[G_err] = 1;
                        return 0;
                    };
                };
            };
        };
    };
    // duplicate namespaces within one file (distinct aliases coexist)
    limit[i = 0][i < n][i += 1] {
        expr[u] = qword[body + i * 8];
        if[(qword[u] & 4294967295) == 2 && qword[u + 24] != 0] {
            expr[ns] = qword[qword[u + 16] + (qword[u + 24] - 1) * 8];
            limit[j = i + 1][j < n][j += 1] {
                expr[u2] = qword[body + j * 8];
                if[(qword[u2] & 4294967295) == 2] {
                    if[qword[u + 32] != 0 && qword[u2 + 32] != 0] {
                        if[ident_eq[qword[u + 32], qword[u2 + 32]] == 1] {
                            eval zset[ZA_NAME1, qword[u + 32]];
                            eval cg_emit[24];
                            op set[G_err] = 1;
                            return 0;
                        };
                    } elif[qword[u2 + 24] != 0] {
                        expr[ns2] = qword[qword[u2 + 16] + (qword[u2 + 24] - 1) * 8];
                        if[ident_eq[ns, ns2] == 1] {
                            if[module_of_decl[u] == module_of_decl[u2]] {
                                eval zset[ZA_NAME1, ns];
                                eval cg_emit[24];
                                op set[G_err] = 1;
                                return 0;
                            };
                        };
                    };
                };
            };
        };
    };
    return 1;
}

declare func[add_func_name(name[ptr])] return[void] {
    if[G_fn_cnt < 1000] {
        op set[qword[G_t + TB_FUNC_NAMES + G_fn_cnt * 8]] = name;
        op set[G_fn_cnt] += 1;
    };
}

declare func[add_extern_func(name[ptr])] return[void] {
    if[G_ext_cnt < 100] {
        op set[qword[G_t + TB_EXTERNS + G_ext_cnt * 8]] = name;
        op set[G_ext_cnt] += 1;
    };
    eval add_func_name[name];
}

// ── BSS pass ────────────────────────────────────────────────────────────

// the full name a store var's slot gets ("<store>_<var>", from source
// bytes of class alpha/digit or '_'), into buf; 0 if it would not fit
declare func[store_var_slot_name(sn[ptr], vname[ptr], buf[ptr])] return[int] {
    mut expr[o] = 0;
    mut expr[k] = 0;
    limit[][][] {
        expr[c] = deref[sn + k];
        if[(deref[G_cc + c] | 1) != 3 && c != 95] {
            break;
        };
        if[o >= 127] {
            return 0;
        };
        op set[deref[buf + o]] = c;
        op set[o] += 1;
        op set[k] += 1;
    };
    if[o >= 127] {
        return 0;
    };
    op set[deref[buf + o]] = 95;
    op set[o] += 1;
    op set[k] = 0;
    limit[][][] {
        expr[c] = deref[vname + k];
        if[(deref[G_cc + c] | 1) != 3 && c != 95] {
            break;
        };
        if[o >= 127] {
            return 0;
        };
        op set[deref[buf + o]] = c;
        op set[o] += 1;
        op set[k] += 1;
    };
    op set[deref[buf + o]] = 0;
    return 1;
}

// register a global name; 1 if new (emit its slot), 0 if already defined
// or colliding with a store var's slot (<store>_<var>)
declare func[bss_register_name(name[ptr])] return[int] {
    expr[tb] = G_t + TB_BSS_NAMES;
    if[name_in[tb, G_bss_cnt, name] != 0] {
        return 0;
    };
    expr[sv] = G_t + TB_STORE_VARS;
    expr[buf] = G_t + TB_SCRATCH;
    limit[i = 0][i < G_svr_cnt][i += 1] {
        if[store_var_slot_name[qword[sv + i * 16], qword[sv + i * 16 + 8], buf] != 0] {
            if[ident_eq[buf, name] == 1] {
                return 0;
            };
        };
    };
    if[G_bss_cnt >= 500] {
        return 0;
    };
    op set[qword[tb + G_bss_cnt * 8]] = name;
    op set[G_bss_cnt] += 1;
    return 1;
}

// register a store var; 1 if new, 0 if a duplicate (or the table is full)
declare func[bss_register_store_var(sn[ptr], vname[ptr])] return[int] {
    if[store_var_lookup[sn, vname] != 0] {
        return 0;
    };
    if[G_svr_cnt >= 400] {
        return 0;
    };
    expr[tb] = G_t + TB_STORE_VARS;
    op set[qword[tb + G_svr_cnt * 16]] = sn;
    op set[qword[tb + G_svr_cnt * 16 + 8]] = vname;
    op set[G_svr_cnt] += 1;
    return 1;
}

// the slot of a block-level name (store-prefixed inside store bodies)
declare func[bss_block_slot(sn[ptr], name[ptr])] return[int] {
    if[sn != 0] {
        if[bss_register_store_var[sn, name] == 0] {
            return 0;
        };
        eval w_svar[sn, name];
        eval ws[" resq 1\n"];
        return 1;
    };
    if[bss_register_name[name] == 0] {
        return 0;
    };
    eval w_var[name];
    eval ws[" resq 1\n"];
    return 1;
}

// a vec slot: resq 1 (length) then var_<name>: resb N
declare func[bss_vec_slot(sn[ptr], v[ptr])] return[void] {
    eval ws[" resq 1\n"];
    if[sn != 0] {
        eval w_svar[sn, qword[v + 24]];
    } else {
        eval w_var[qword[v + 24]];
    };
    eval ws[":\n resb "];
    mut expr[sz] = qword[qword[v + 32] + 16];
    expr[et] = qword[v + 16];
    if[et != 0 && deref[et] != 98] {
        op set[sz] = sz << 3;
    };
    eval wi[sz];
    eval ws["\n"];
    eval record_vec_len_init[sn, qword[v + 24], qword[qword[v + 32] + 16]];
    eval ws["section .bss\n"];
}

// const = addr[func] with a known func: registers the func var and
// returns the target name, else 0
declare func[const_func_target(v[ptr])] return[ptr] {
    if[v == 0 || (qword[v] & 4294967295) != 33] {
        return 0;
    };
    expr[t] = qword[v + 16];
    if[t == 0 || (qword[t] & 4294967295) != 25] {
        return 0;
    };
    if[is_func_name[qword[t + 16]] == 0] {
        return 0;
    };
    return qword[t + 16];
}

declare func[bss_scan_block(body[ptr], n[int], sn[ptr])] return[void] {
    if[body == 0] {
        return;
    };
    limit[i = 0][i < n][i += 1] {
        expr[d] = qword[body + i * 8];
        if[d != 0] {
            eval bss_scan_node[d, sn];
        };
    };
}

declare func[bss_assign_slot(a[ptr], sn[ptr])] return[void] {
    if[(qword[a] & 4294967295) == 37] {
        eval bss_block_slot[sn, qword[a + 16]];
    };
}

declare func[bss_scan_node(d[ptr], sn[ptr])] return[void] {
    expr[ty] = qword[d] & 4294967295;
    if[ty == 6] {
        eval maybe_register_func_var[d];
        expr[v] = qword[d + 24];
        if[v != 0 && (qword[v] & 4294967295) == 42] {
            eval inst_add[G_t + TB_BSS_INST, 1, qword[d + 16], qword[v + 8]];
        };
        eval bss_block_slot[sn, qword[d + 16]];
    } elif[ty == 35] {
        if[sn != 0] {
            if[bss_register_store_var[sn, qword[d + 24]] != 0] {
                eval bss_vec_slot[sn, d];
            };
        } elif[bss_register_name[qword[d + 24]] != 0] {
            eval bss_vec_slot[0, d];
        };
    } elif[ty == 9] {
        if[qword[d + 16] != 0] {
            eval bss_assign_slot[qword[d + 16], sn];
        };
        if[qword[d + 48] != 0] {
            eval bss_assign_slot[qword[d + 48], sn];
        };
        eval bss_scan_block[qword[d + 24], qword[d + 32], sn];
    } elif[ty == 11] {
        eval bss_scan_block[qword[d + 24], qword[d + 32], sn];
    } elif[ty == 10] {
        eval bss_scan_block[qword[d + 32], qword[d + 40], sn];
    } elif[ty == 12] {
        mut expr[ok] = 0;
        if[sn != 0] {
            op set[ok] = bss_block_slot[sn, qword[d + 24]];
        } else {
            expr[fresh] = bss_register_name[qword[d + 24]];
            eval mut_sym_define[qword[d + 24], 0];
            if[fresh != 0] {
                eval w_var[qword[d + 24]];
                eval ws[" resq 1\n"];
                op set[ok] = 1;
            };
        };
        if[ok != 0] {
            if[const_func_target[qword[d + 32]] != 0] {
                eval func_var_register[qword[d + 24]];
            };
        };
    } elif[ty == 13] {
        eval bss_block_slot[sn, qword[d + 24]];
    } elif[ty == 44] {
        mut expr[x] = d;
        limit[][x != 0][] {
            eval bss_scan_block[qword[x + 24], qword[x + 32], sn];
            op set[x] = qword[x + 40];
        };
    } elif[ty == 45] {
        expr[cases] = qword[d + 24];
        limit[k = 0][k < qword[d + 32]][k += 1] {
            expr[c] = qword[cases + k * 8];
            eval bss_scan_block[qword[c + 32], qword[c + 40], sn];
        };
        if[qword[d + 40] != 0] {
            eval bss_scan_block[qword[d + 40], qword[d + 48], sn];
        };
    };
}

// params and body slots of a function (store-prefixed for store funcs)
declare func[bss_scan_func(f[ptr], sn[ptr])] return[void] {
    op set[G_scope] = qword[f + 16];
    op set[G_binst_cnt] = 0;
    expr[params] = qword[f + 24];
    limit[i = 0][i < qword[f + 32]][i += 1] {
        expr[p] = qword[params + i * 8];
        if[sn != 0] {
            if[bss_register_store_var[sn, qword[p + 16]] != 0] {
                eval w_svar[sn, qword[p + 16]];
                eval ws[" resq 1\n"];
            };
        } elif[bss_register_name[qword[p + 16]] != 0] {
            eval w_var[qword[p + 16]];
            eval ws[" resq 1\n"];
        };
        expr[tn] = qword[p + 24];
        if[tn != 0] {
            if[type_node_is_func[tn] != 0] {
                eval func_var_register[qword[p + 16]];
            };
        };
        if[sn == 0 && tn != 0] {
            if[(qword[tn] & 4294967295) == 31] {
                eval inst_add[G_t + TB_INST, 0, qword[p + 16], qword[tn + 8]];
            };
        };
    };
    eval bss_scan_block[qword[f + 48], qword[f + 56], sn];
    op set[G_scope] = 0;
}

// the label of a const slot: var_<store>_<name> for a store const (sn != 0),
// else var_<label> for a top-level one (label: the mangled C string)
declare func[w_const_label(sn[ptr], label[ptr])] return[void] {
    if[sn != 0] {
        eval w_svar[sn, label];
    } else {
        eval ws["var_"];
        eval ws[label];
    };
}

// a const's slot: .data for nonzero int/bool literals and addr[func]; a
// top-level string literal gets a pointer to its data; otherwise a BSS slot
declare func[bss_const_slot(sn[ptr], label[ptr], v[ptr])] return[void] {
    mut expr[kind] = 0;     // 0 bss, 1 int/bool, 2 string, 3 func
    if[v != 0] {
        expr[vty] = qword[v] & 4294967295;
        if[vty == 33] {
            op set[kind] = 3;
        } elif[vty == 22 || vty == 24] {
            op set[kind] = 1;
        } elif[vty == 23 && sn == 0] {
            op set[kind] = 2;
        };
    };
    if[kind == 3] {
        expr[target] = const_func_target[v];
        if[target == 0] {
            op set[kind] = 0;
        } else {
            eval ws["\nsection .data\n    align 8\n"];
            eval w_const_label[sn, label];
            eval ws[":\n    dq "];
            eval wsl[target];
            eval ws["\nsection .bss\n"];
            return;
        };
    };
    if[kind == 1] {
        if[qword[v + 16] == 0] {
            op set[kind] = 0;
        } else {
            eval ws["\nsection .data\n    align 8\n"];
            eval w_const_label[sn, label];
            eval ws[":\n    dq "];
            eval wi[qword[v + 16]];
            eval ws["\nsection .bss\n"];
            return;
        };
    };
    if[kind == 2] {
        expr[ctr] = next_label[];
        eval ws["\nsection .data\n    align 8\n"];
        eval w_const_label[sn, label];
        eval ws[":\n    dq str_lit_"];
        eval wi[ctr];
        eval ws["\n"];
        eval emit_string_data[v, ctr];
        eval ws["section .bss\n"];
        return;
    };
    eval w_const_label[sn, label];
    eval ws[" resq 1\n"];
}

declare func[bss_scan_store(s[ptr])] return[void] {
    expr[sn] = qword[s + 16];
    expr[fields] = qword[s + 24];
    limit[i = 0][i < qword[s + 32]][i += 1] {
        expr[f] = qword[fields + i * 8];
        expr[ty] = qword[f] & 4294967295;
        if[ty == 30] {
            if[type_node_is_func[qword[f + 8]] != 0] {
                eval func_field_register[sn, qword[f + 16]];
            };
            if[bss_register_store_var[sn, qword[f + 16]] != 0] {
                expr[init] = qword[f + 24];
                if[init != 0 && (qword[init] & 4294967295) == 22 && qword[init + 16] != 0] {
                    eval ws["\nsection .data\n    align 8\n"];
                    eval w_svar[sn, qword[f + 16]];
                    eval ws[":\n    dq "];
                    eval wi[qword[init + 16]];
                    eval ws["\nsection .bss\n"];
                } else {
                    eval w_svar[sn, qword[f + 16]];
                    eval ws[" resq 1\n"];
                };
            };
        } elif[ty == 35] {
            if[bss_register_store_var[sn, qword[f + 24]] != 0] {
                eval bss_vec_slot[sn, f];
            };
        } elif[ty == 5] {
            eval bss_scan_store_op[sn, f];
        } elif[ty == 12] {
            if[bss_register_store_var[sn, qword[f + 24]] != 0] {
                if[type_node_is_func[qword[f + 16]] != 0] {
                    eval func_field_register[sn, qword[f + 24]];
                };
                eval bss_const_slot[sn, qword[f + 24], qword[f + 32]];
            };
        };
    };
}

declare func[bss_scan_store_op(sn[ptr], op_decl[ptr])] return[void] {
    expr[params] = qword[op_decl + 24];
    expr[pc] = qword[op_decl + 32];
    expr[body] = qword[op_decl + 40];
    mut expr[asm_only] = 0;
    if[qword[op_decl + 48] == 0] {
        if[(qword[body] & 4294967295) == 27] {
            op set[asm_only] = 1;
        };
    };
    limit[i = 0][i < pc][i += 1] {
        expr[p] = qword[params + i * 8];
        if[bss_register_store_var[sn, qword[p + 16]] != 0] {
            eval w_svar[sn, qword[p + 16]];
            eval ws[" resq 1\n"];
        };
        if[asm_only == 0] {
            expr[tn] = qword[p + 24];
            if[tn != 0] {
                if[type_node_is_func[tn] != 0] {
                    expr[saved] = G_scope;
                    op set[G_scope] = qword[op_decl + 16];
                    eval func_var_register[qword[p + 16]];
                    op set[G_scope] = saved;
                };
            };
        };
    };
    if[asm_only == 0 && qword[op_decl + 48] != 0] {
        op set[G_scope] = qword[op_decl + 16];
        op set[G_binst_cnt] = 0;
        eval bss_scan_block[body, qword[op_decl + 48], sn];
        op set[G_scope] = 0;
    };
}

// a top-level const
declare func[bss_const_top(d[ptr])] return[void] {
    expr[label] = build_mangled_name[qword[d + 24]];
    expr[fresh] = bss_register_name[label];
    eval mut_sym_define[build_mangled_name[qword[d + 24]], 0];
    if[fresh == 0] {
        return;
    };
    if[type_node_is_func[qword[d + 16]] != 0] {
        eval func_var_register[qword[d + 24]];
    };
    expr[v] = qword[d + 32];
    if[const_func_target[v] != 0] {
        eval func_var_register[qword[d + 24]];
    };
    eval bss_const_slot[0, label, v];
    // an int/bool (zero or data) const with a nullable type is null-checked
    if[v != 0] {
        expr[vty] = qword[v] & 4294967295;
        if[vty == 22 || vty == 24] {
            if[is_nullable_type[qword[d + 16]] != 0] {
                eval register_nullable_var[qword[d + 24]];
            };
        };
    };
}

declare func[bss_pass(prog[ptr])] return[void] {
    expr[body] = qword[prog + 16];
    limit[i = 0][i < qword[prog + 24]][i += 1] {
        eval use_decl_src[i];
        eval zset[ZA_LINE, 0];
        eval zset[ZA_COL, 0];
        expr[d] = qword[body + i * 8];
        op set[G_mod] = module_of_decl[d];
        expr[ty] = qword[d] & 4294967295;
        if[ty == 4] {
            if[qword[d + 72] != 1] {
                eval bss_scan_func[d, 0];
            };
        } elif[ty == 3] {
            eval bss_scan_store[d];
        } elif[ty == 12] {
            eval bss_const_top[d];
        } elif[ty == 6] {
            expr[label] = build_mangled_name[qword[d + 16]];
            expr[fresh] = bss_register_name[label];
            eval mut_sym_define[build_mangled_name[qword[d + 16]], 1];
            if[fresh != 0] {
                eval ws["var_"];
                eval ws[build_mangled_name[qword[d + 16]]];
                eval ws[" resq 1\n"];
                eval maybe_register_func_var[d];
                expr[v] = qword[d + 24];
                if[v != 0 && (qword[v] & 4294967295) == 42] {
                    eval inst_add[G_t + TB_BSS_INST, 1, qword[d + 16], qword[v + 8]];
                };
            };
        } elif[ty == 13] {
            expr[label] = build_mangled_name[qword[d + 24]];
            if[bss_register_name[label] != 0] {
                eval ws["var_"];
                eval ws[build_mangled_name[qword[d + 24]]];
                eval ws[" resq 1\n"];
            };
        } elif[ty == 35] {
            expr[label] = build_mangled_name[qword[d + 24]];
            if[bss_register_name[label] != 0] {
                eval ws[" resq 1\nvar_"];
                eval ws[build_mangled_name[qword[d + 24]]];
                eval ws[":\n resb "];
                mut expr[sz] = qword[qword[d + 32] + 16];
                expr[et] = qword[d + 16];
                if[et != 0 && deref[et] != 98] {
                    op set[sz] = sz << 3;
                };
                eval wi[sz];
                eval ws["\n"];
                eval record_vec_len_init[0, build_mangled_name[qword[d + 24]], qword[qword[d + 32] + 16]];
                eval ws["section .bss\n"];
            };
        };
    };
}

// ── expressions ─────────────────────────────────────────────────────────
// gen_expr(n) emits code that leaves the value of n pushed on the stack.

// "[var_" [<store>_] name — the store prefix applies inside store bodies
declare func[w_prefixed_var(name[ptr])] return[void] {
    eval ws["[var_"];
    if[G_store != 0] {
        eval wsl[G_store];
        eval ws["_"];
    };
    eval wsl[name];
}

declare func[w_pop_arg(i[int])] return[void] {
    if[i == 0] {
        eval ws["    pop rdi\n"];
    } elif[i == 1] {
        eval ws["    pop rsi\n"];
    } elif[i == 2] {
        eval ws["    pop rdx\n"];
    } elif[i == 3] {
        eval ws["    pop rcx\n"];
    } elif[i == 4] {
        eval ws["    pop r8\n"];
    } elif[i == 5] {
        eval ws["    pop r9\n"];
    };
}

declare func[node_type(n[ptr])] return[int] {
    return qword[n] & 4294967295;
}

declare func[node_flags(n[ptr])] return[int] {
    return (qword[n] >> 32) & 4294967295;
}

declare func[ge_ident(n[ptr])] return[void] {
    expr[name] = qword[n + 16];
    expr[off] = local_sym_lookup[name];
    if[off != 0] {
        eval emit_local_var_load[name, off];
        if[is_nullable_var[name] != 0] {
            eval ws_null_value_cmp[];
        };
        eval ws["    push rax\n"];
        return;
    };
    if[G_mod != 0] {
        if[module_member_lookup[G_mod, name] != 0] {
            eval ws["    mov rax, [var_"];
            eval wsl[G_mod];
            eval ws["_"];
            eval wsl[name];
            eval ws["]\n    push rax\n"];
            return;
        };
    };
    if[is_global_var_declared[name] == 0] {
        eval zset[ZA_NAME1, name];
        eval fatal[20];
    };
    eval ws["    mov rax, [var_"];
    if[G_store != 0] {
        if[mut_sym_lookup[name] != 1] {
            eval wsl[G_store];
            eval ws["_"];
        };
    };
    eval wsl[name];
    eval ws["]\n    push rax\n"];
}

declare func[ge_addr(n[ptr])] return[void] {
    expr[t] = qword[n + 16];
    expr[tty] = node_type[t];
    if[tty == 25] {
        expr[name] = qword[t + 16];
        if[is_func_name[name] != 0] {
            eval ws["    lea rax, ["];
            eval wsl[name];
            eval ws["]\n    push rax\n"];
            return;
        };
        expr[off] = local_sym_lookup[name];
        if[off != 0] {
            eval ws["    lea rax, [rbp "];
            eval wi[off];
            eval ws["]\n    push rax\n"];
            return;
        };
        eval ws["    lea rax, "];
        eval w_prefixed_var[name];
        eval ws["]\n    push rax\n"];
        return;
    };
    if[tty == 26] {
        expr[b] = qword[t + 8];
        if[node_type[b] == 25] {
            expr[a] = qword[qword[t + 16]];
            if[node_type[a] == 25] {
                op set[G_resolved] = resolve_ns_alias[qword[b + 16]];
                if[store_var_lookup[G_resolved, qword[a + 16]] == 1] {
                    eval ws["    lea rax, [var_"];
                    eval wsl[G_resolved];
                    eval ws["_"];
                    eval wsl[qword[a + 16]];
                    eval ws["]\n    push rax\n"];
                    return;
                };
            };
        };
    };
    eval gen_expr[t];
}

declare func[ge_binop(n[ptr])] return[void] {
    eval gen_expr[qword[n + 8]];
    expr[opk] = node_flags[n];
    if[opk == 89 || opk == 88] {
        // && / || short-circuit on the left value
        eval ws["    pop rax\n    cmp rax, 0\n"];
        expr[l] = next_label[];
        if[opk == 89] {
            eval w_jump["    je L_and_done_", l];
        } else {
            eval w_jump["    jne L_or_done_", l];
        };
        eval gen_expr[qword[n + 16]];
        eval ws["    pop rax\n"];
        if[opk == 89] {
            eval w_label["L_and_done_", l];
        } else {
            eval w_label["L_or_done_", l];
        };
        eval ws["    push rax\n"];
        return;
    };
    eval gen_expr[qword[n + 16]];
    eval ws["    pop rbx\n    pop rax\n"];
    if[opk == 70] {
        eval ws["    add rax, rbx\n"];
    } elif[opk == 71] {
        eval ws["    sub rax, rbx\n"];
    } elif[opk == 72] {
        eval ws["    imul rax, rbx\n"];
    } elif[opk == 73 || opk == 74] {
        expr[r] = qword[n + 16];
        if[r != 0 && node_type[r] == 22 && qword[r + 16] == 0] {
            eval fatal[31];
        };
        if[opk == 73] {
            eval ws["    cqo\n    idiv rbx\n"];
        } else {
            eval ws["    cqo\n    idiv rbx\n    mov rax, rdx\n"];
        };
    } elif[opk >= 77 && opk <= 82] {
        eval ws["    cmp rax, rbx\n"];
        if[opk == 77] {
            eval ws["    sete al\n"];
        } elif[opk == 78] {
            eval ws["    setne al\n"];
        } elif[opk == 79] {
            eval ws["    setl al\n"];
        } elif[opk == 80] {
            eval ws["    setg al\n"];
        } elif[opk == 81] {
            eval ws["    setle al\n"];
        } else {
            eval ws["    setge al\n"];
        };
        eval ws["    movzx rax, al\n"];
    } elif[opk == 86] {
        eval ws["    and rax, rbx\n"];
    } elif[opk == 87] {
        eval ws["    or rax, rbx\n"];
    } elif[opk == 75] {
        eval ws["    xor rax, rbx\n"];
    } elif[opk == 103] {
        eval ws["    mov rcx, rbx\n    shl rax, cl\n"];
    } elif[opk == 104] {
        eval ws["    mov rcx, rbx\n    sar rax, cl\n"];
    };
    eval ws["    push rax\n"];
}

// a compound update of a stack slot (ins: "add", "sub", ...; shifts use cl)
declare func[w_rbp_update(ins[ptr], shift[int], off[int])] return[void] {
    if[shift != 0] {
        eval ws["    mov rcx, rax\n    "];
        eval ws[ins];
        eval ws[" qword [rbp "];
        eval wi[off];
        eval ws["], cl\n"];
    } else {
        eval ws["    "];
        eval ws[ins];
        eval ws[" [rbp "];
        eval wi[off];
        eval ws["], rax\n"];
    };
    eval ws["    mov rax, [rbp "];
    eval wi[off];
    eval ws["]\n"];
}

declare func[w_global_update(ins[ptr], shift[int], name[ptr])] return[void] {
    if[shift != 0] {
        eval ws["    mov rcx, rax\n    "];
        eval ws[ins];
        eval ws[" qword "];
        eval w_prefixed_var[name];
        eval ws["], cl\n"];
    } else {
        eval ws["    "];
        eval ws[ins];
        eval ws[" "];
        eval w_prefixed_var[name];
        eval ws["], rax\n"];
    };
    eval ws["    mov rax, "];
    eval w_prefixed_var[name];
    eval ws["]\n"];
}

declare func[ge_assign(n[ptr])] return[void] {
    eval gen_expr[qword[n + 24]];
    eval ws["    pop rax\n"];
    expr[name] = qword[n + 16];
    expr[opk] = node_flags[n];
    expr[off] = local_sym_lookup[name];
    if[off != 0] {
        if[opk == 83] {
            eval w_rbp_update["add", 0, off];
        } elif[opk == 84] {
            eval w_rbp_update["sub", 0, off];
        } elif[opk == 106] {
            eval w_rbp_update["and", 0, off];
        } elif[opk == 107] {
            eval w_rbp_update["or", 0, off];
        } elif[opk == 108] {
            eval w_rbp_update["xor", 0, off];
        } elif[opk == 109] {
            eval w_rbp_update["shl", 1, off];
        } elif[opk == 110] {
            eval w_rbp_update["sar", 1, off];
        } elif[local_sym_type[name] == TYPE_BYTE] {
            eval ws["    mov rbx, rax\n    mov byte [rbp "];
            eval wi[off];
            eval ws["], bl\n"];
        } else {
            eval ws["    mov [rbp "];
            eval wi[off];
            eval ws["], rax\n"];
        };
    } elif[opk == 83] {
        eval w_global_update["add", 0, name];
    } elif[opk == 84] {
        // the seed falls through from -= into &= here
        eval w_global_update["sub", 0, name];
        eval w_global_update["and", 0, name];
    } elif[opk == 106] {
        eval w_global_update["and", 0, name];
    } elif[opk == 107] {
        eval w_global_update["or", 0, name];
    } elif[opk == 108] {
        eval w_global_update["xor", 0, name];
    } elif[opk == 109] {
        eval w_global_update["shl", 1, name];
    } elif[opk == 110] {
        eval w_global_update["sar", 1, name];
    } else {
        eval ws["    mov "];
        eval w_prefixed_var[name];
        eval ws["], rax\n"];
    };
    eval ws["    push rax\n"];
}

declare func[ge_store_instance(n[ptr])] return[void] {
    expr[cnt] = qword[n + 24];
    expr[fields] = qword[n + 16];
    eval ws["    sub rsp, "];
    eval wi[cnt * 8];
    eval ws["\n"];
    mut expr[compound] = 0;
    limit[i = 0][i < cnt][i += 1] {
        if[node_flags[qword[fields + i * 8]] != 76] {
            op set[compound] = 1;
            break;
        };
    };
    if[compound != 0] {
        limit[i = 0][i < cnt][i += 1] {
            eval ws["    mov qword [rsp + "];
            eval wi[i * 8];
            eval ws["], 0\n"];
        };
    };
    limit[i = 0][i < cnt][i += 1] {
        expr[f] = qword[fields + i * 8];
        eval gen_expr[qword[f + 24]];
        eval ws["    pop rax\n"];
        expr[opk] = node_flags[f];
        mut expr[shift] = 0;
        if[opk == 76] {
            eval ws["    mov [rsp + "];
        } elif[opk == 83] {
            eval ws["    add qword [rsp + "];
        } elif[opk == 84] {
            eval ws["    sub qword [rsp + "];
        } elif[opk == 106] {
            eval ws["    and qword [rsp + "];
        } elif[opk == 107] {
            eval ws["    or qword [rsp + "];
        } elif[opk == 108] {
            eval ws["    xor qword [rsp + "];
        } elif[opk == 109] {
            eval ws["    mov rcx, rax\n    shl qword [rsp + "];
            op set[shift] = 1;
        } else {
            eval ws["    mov rcx, rax\n    sar qword [rsp + "];
            op set[shift] = 1;
        };
        eval wi[i * 8];
        if[shift != 0] {
            eval ws["], cl\n"];
        } else {
            eval ws["], rax\n"];
        };
    };
    eval ws["    lea rax, [rsp]\n    push rax\n"];
}

declare func[gem_err(m[ptr], kind[int], scope[ptr])] return[void] {
    eval zset[ZA_NODE, m];
    if[kind == 36 || kind == 40] {
        eval zset[ZA_SCOPE, scope];
    };
    eval fatal[kind];
}

// <base>.<field> where base is a plain identifier: a module member, a
// global store var, or a store instance's field
declare func[gem_dot_field(m[ptr], b[ptr])] return[void] {
    expr[bname] = qword[b + 16];
    expr[fname] = qword[m + 16];
    if[is_module_name[bname] != 0] {
        expr[own] = module_member_lookup[bname, fname];
        if[own != 0] {
            if[qword[qword[G_a + 8]] != 0] {
                eval gem_err[m, 40, own];
            };
            op set[G_owner] = own;
            eval ws["    mov rax, [var_"];
            eval wsl[own];
            eval ws["_"];
            eval wsl[fname];
            eval ws["]\n    push rax\n"];
            return;
        };
    };
    op set[G_resolved] = resolve_ns_alias[bname];
    if[store_var_lookup[G_resolved, fname] == 1] {
        if[store_field_is_public[G_resolved, fname] != 1] {
            eval gem_err[m, 36, G_resolved];
        };
        eval ws["    lea rax, [var_"];
        eval wsl[G_resolved];
        eval ws["_"];
        eval wsl[fname];
        eval ws["]\n    push rax\n"];
        return;
    };
    if[find_store_node[G_resolved] != 0] {
        eval gem_err[m, 29, 0];
    };
    expr[sn] = store_inst_lookup[bname];
    if[sn == 0] {
        eval gem_err[m, 28, 0];
    };
    expr[off] = find_store_field_offset[sn, fname];
    if[off == 0 - 1] {
        eval gem_err[m, 29, 0];
    };
    expr[slot] = local_sym_lookup[bname];
    eval ws["    mov rax, [rbp "];
    eval wi[slot];
    eval ws["]\n    mov rax, [rax + "];
    eval wi[off];
    eval ws["]\n    push rax\n"];
}

// store.op[args] and plain store-op calls: args in registers, call <store>_<op>
declare func[gem_store_op_call(m[ptr], sn[ptr], opn[ptr])] return[void] {
    expr[args] = qword[m + 16];
    expr[cnt] = qword[m + 24];
    limit[i = 0][i < cnt][i += 1] {
        eval gen_expr[qword[args + i * 8]];
    };
    limit[i = cnt - 1][i >= 0][i -= 1] {
        eval w_pop_arg[i];
    };
    eval ws["    call "];
    eval wsl[sn];
    eval ws["_"];
    eval wsl[opn];
    eval ws["\n    push rax\n"];
}

// a call: kind 1 direct (extern C calls use the SysV sequence), 2 indirect
// through the base value, 3 a module's function (G_owner), 4 a function of
// the current module
declare func[gem_func_call(m[ptr], b[ptr], kind[int])] return[void] {
    expr[args] = qword[m + 16];
    expr[cnt] = qword[m + 24];
    if[G_ffi_call == 0 && cnt >= 7] {
        eval fatal[26];
    };
    expr[ffi] = G_ffi_call;
    if[ffi == 0] {
        limit[i = 0][i < cnt][i += 1] {
            eval gen_expr[qword[args + i * 8]];
            op set[G_ffi_call] = ffi;
        };
        limit[i = cnt - 1][i >= 0][i -= 1] {
            eval w_pop_arg[i];
        };
    } else {
        // C calls evaluate right to left so args 6+ stay on the stack
        limit[i = cnt - 1][i >= 0][i -= 1] {
            eval gen_expr[qword[args + i * 8]];
            op set[G_ffi_call] = ffi;
        };
        limit[i = 0][i < cnt][i += 1] {
            eval w_pop_arg[i];
        };
    };
    if[kind == 2] {
        eval gen_expr[b];
        eval ws["    pop rax\n"];
        eval ws_null_deref_cmp[];
        eval ws["    call rax\n"];
    } elif[kind == 3] {
        eval ws["    call "];
        eval wsl[G_owner];
        eval ws["_"];
        eval wsl[qword[b + 16]];
        eval ws["\n"];
    } elif[kind == 4] {
        eval ws["    call "];
        eval wsl[G_mod];
        eval ws["_"];
        eval wsl[qword[b + 16]];
        eval ws["\n"];
    } else {
        if[G_ffi_call != 0] {
            eval ws_ffi_prologue[];
        };
        eval ws["    call "];
        eval wsl[qword[b + 16]];
        eval ws["\n"];
        if[G_ffi_call != 0] {
            eval ws_ffi_epilogue[];
            if[G_ffi_bytes != 0] {
                eval ws["    add rsp, "];
                eval wi[G_ffi_bytes];
                eval ws["\n"];
            };
            op set[G_ffi_call] = 0;
        };
    };
    eval ws["    push rax\n"];
}

// the array element load once the base address is in rax
declare func[gem_array_load(b[ptr])] return[void] {
    eval ws["    pop rbx\n    cmp rbx, [rax - 8]\n"];
    eval ws_bounds_jae[];
    if[local_sym_elem_size[qword[b + 16]] == 1] {
        eval ws["    movzx rax, byte [rax + rbx]\n"];
    } else {
        eval ws["    mov rax, [rax + rbx*8]\n"];
    };
    eval ws["    push rax\n"];
}

// base[i]: the index is already pushed
declare func[gem_array(m[ptr], b[ptr])] return[void] {
    expr[bty] = node_type[b];
    if[bty == 25] {
        expr[name] = qword[b + 16];
        expr[off] = local_sym_lookup[name];
        if[off != 0] {
            eval ws["    lea rax, [rbp "];
            eval wi[off];
            eval ws["]\n"];
        } else {
            mut expr[done] = 0;
            if[G_mod != 0] {
                if[module_member_lookup[G_mod, name] != 0] {
                    eval ws["    lea rax, [var_"];
                    eval wsl[G_mod];
                    eval ws["_"];
                    eval wsl[name];
                    eval ws["]\n"];
                    op set[done] = 1;
                };
            };
            if[done == 0] {
                if[is_global_var_declared[name] == 0] {
                    eval zset[ZA_NAME1, name];
                    eval fatal[20];
                };
                eval ws["    lea rax, "];
                eval w_prefixed_var[name];
                eval ws["]\n"];
            };
        };
        eval gem_array_load[b];
        return;
    };
    if[bty == 26] {
        if[node_flags[b] != 1] {
            return;
        };
        expr[c] = qword[b + 8];
        if[node_type[c] != 25] {
            return;
        };
        expr[own] = module_member_lookup[qword[c + 16], qword[b + 16]];
        if[own == 0] {
            return;
        };
        if[qword[qword[G_a + 8]] != 0] {
            eval gem_err[m, 40, own];
        };
        op set[G_owner] = own;
        eval ws["    lea rax, [var_"];
        eval wsl[own];
        eval ws["_"];
        eval wsl[qword[b + 16]];
        eval ws["]\n"];
        eval gem_array_load[b];
        return;
    };
    if[bty == 34] {
        eval gen_expr[qword[b + 16]];
        eval ws["    pop rax\n"];
        eval ws_null_deref_cmp[];
        eval ws["    pop rbx\n    movzx rax, byte [rax + rbx]\n    push rax\n"];
    };
}

// the qualified store.op[args] match (c = the inner base identifier); 1 if
// the call was emitted, 0 to fall through
declare func[gem_qualified_op(m[ptr], b[ptr], c[ptr])] return[int] {
    expr[real] = resolve_ns_alias[qword[c + 16]];
    expr[tb] = G_t + TB_STORE_OPS;
    limit[i = 0][i < G_sop_cnt][i += 1] {
        expr[e] = tb + i * 24;
        if[ident_eq[qword[e], real] == 1] {
            if[ident_eq[qword[e + 8], qword[b + 16]] == 1] {
                eval gem_store_op_call[m, qword[e], qword[e + 8]];
                return 1;
            };
        };
    };
    if[is_store_name[real] == 1] {
        eval zset[ZA_NAME1, qword[qword[b + 8] + 16]];
        eval zset[ZA_NAME2, qword[b + 16]];
        eval fatal[18];
    };
    return 0;
}

// a member base b (b's own base c): the chained call forms. Returns 1 when
// the call was emitted, 0 to fall through to the store-field / array path.
declare func[gem_chained(m[ptr], b[ptr])] return[int] {
    expr[c] = qword[b + 8];
    expr[cty] = node_type[c];
    mut expr[dot] = 0;
    if[cty == 25] {
        if[node_flags[b] != 0] {
            op set[dot] = node_flags[b];
        } else {
            // store[field][args]: a func-typed store field is an indirect call
            if[qword[b + 24] != 1] {
                return gem_qualified_op[m, b, c];
            };
            expr[a] = qword[qword[b + 16]];
            if[node_type[a] != 25] {
                return gem_qualified_op[m, b, c];
            };
            if[func_field_lookup[qword[c + 16], qword[a + 16]] != 0] {
                eval gem_func_call[m, b, 2];
                return 1;
            };
            return gem_qualified_op[m, b, c];
        };
    } elif[cty == 26] {
        if[node_flags[b] != 1] {
            return 0;
        };
        op set[dot] = 1;
    } else {
        return 0;
    };
    if[dot != 1] {
        return gem_qualified_op[m, b, c];
    };
    // module.func[args] / module.store.op[args]
    mut expr[d] = c;
    mut expr[below] = 0;
    limit[][node_type[d] != 25][] {
        op set[below] = qword[d + 16];
        op set[d] = qword[d + 8];
    };
    if[is_module_name[qword[d + 16]] != 0] {
        if[below == 0] {
            expr[own] = module_func_lookup[qword[d + 16], qword[b + 16]];
            if[own != 0] {
                if[qword[qword[G_a + 8]] != 0] {
                    eval gem_err[m, 40, own];
                };
                op set[G_owner] = own;
                eval gem_func_call[m, b, 3];
                return 1;
            };
        } elif[module_store_lookup[qword[d + 16], below] != 0] {
            eval gem_store_op_call[m, below, qword[b + 16]];
            return 1;
        };
    };
    // a store instance's func-typed field: p.cb[args] / p.x.cb[args]
    if[cty == 25] {
        expr[sn] = store_inst_lookup[qword[c + 16]];
        if[sn != 0] {
            if[func_field_lookup[sn, qword[b + 16]] != 0] {
                eval gem_func_call[m, b, 2];
                return 1;
            };
        };
        return gem_qualified_op[m, b, c];
    };
    mut expr[r] = c;
    limit[][node_type[r] == 26][] {
        if[node_flags[r] != 1] {
            return 0;
        };
        op set[r] = qword[r + 8];
    };
    if[node_type[r] != 25] {
        return 0;
    };
    if[store_inst_lookup[qword[r + 16]] == 0] {
        return 0;
    };
    if[func_field_lookup[qword[c + 16], qword[b + 16]] != 0] {
        eval gem_func_call[m, b, 2];
        return 1;
    };
    return 0;
}

// base[args] (bracket form): calls, store-op calls, store fields, arrays
declare func[gem_legacy(m[ptr], b[ptr])] return[void] {
    expr[bty] = node_type[b];
    expr[bname] = qword[b + 16];
    expr[cnt] = qword[m + 24];
    if[is_func_name[bname] == 1] {
        op set[G_ffi_call] = 0;
        op set[G_ffi_bytes] = 0;
        if[is_extern_func[bname] != 0] {
            op set[G_ffi_call] = 1;
            if[cnt - 6 > 0] {
                op set[G_ffi_bytes] = (cnt - 6) << 3;
            };
        };
        eval gem_func_call[m, b, 1];
        return;
    };
    if[bty == 25] {
        if[func_var_lookup[bname] != 0] {
            eval gem_func_call[m, b, 2];
            return;
        };
    };
    if[G_mod != 0] {
        if[module_func_lookup[G_mod, bname] != 0] {
            eval gem_func_call[m, b, 4];
            return;
        };
    };
    if[bty == 26] {
        if[gem_chained[m, b] != 0] {
            return;
        };
    } elif[is_store_op_name[bname] == 1] {
        eval gem_store_op_call[m, G_ison_store, G_ison_op];
        return;
    };
    // store[field] read
    if[cnt == 1] {
        expr[a] = qword[qword[m + 16]];
        if[node_type[a] == 25] {
            op set[G_resolved] = resolve_ns_alias[bname];
            if[store_var_lookup[G_resolved, qword[a + 16]] == 1] {
                eval ws["    mov rax, [var_"];
                eval wsl[G_resolved];
                eval ws["_"];
                eval wsl[qword[a + 16]];
                eval ws["]\n    push rax\n"];
                return;
            };
            if[is_store_name[resolve_ns_alias[bname]] == 1] {
                eval zset[ZA_NAME1, bname];
                eval fatal[29];
            };
        };
    };
    if[cnt != 1] {
        eval fatal[27];
    };
    eval gen_expr[qword[qword[m + 16]]];
    eval gem_array[m, b];
}

declare func[ge_member(m[ptr])] return[void] {
    expr[b] = qword[m + 8];
    expr[bty] = node_type[b];
    if[bty == 26] {
        if[node_flags[m] == 1] {
            eval walk_member_chain[m];
            return;
        };
    } elif[bty == 25] {
        if[node_flags[m] == 1] {
            eval gem_dot_field[m, b];
            return;
        };
    } else {
        eval fatal[25];
    };
    eval gem_legacy[m, b];
}

declare func[gen_expr(n[ptr])] return[void] {
    expr[ty] = node_type[n];
    if[ty == 22 || ty == 24] {
        eval ws["    mov rax, "];
        eval wi[qword[n + 16]];
        eval ws["\n    push rax\n"];
    } elif[ty == 20] {
        eval ge_binop[n];
    } elif[ty == 25] {
        eval ge_ident[n];
    } elif[ty == 33] {
        eval ge_addr[n];
    } elif[ty == 34] {
        eval gen_expr[qword[n + 16]];
        eval ws["    pop rax\n"];
        eval ws_null_deref_cmp[];
        if[node_flags[n] == 1] {
            eval ws["    mov rax, [rax]\n"];
        } else {
            eval ws["    movzx rax, byte [rax]\n"];
        };
        eval ws["    push rax\n"];
    } elif[ty == 23] {
        expr[ctr] = next_label[];
        eval emit_string_data[n, ctr];
        eval ws["    lea rax, [str_lit_"];
        eval wi[ctr];
        eval ws["]\n    push rax\n"];
    } elif[ty == 37] {
        eval ge_assign[n];
    } elif[ty == 26] {
        eval ge_member[n];
    } elif[ty == 21] {
        eval gen_expr[qword[n + 16]];
        eval ws["    pop rax\n"];
        if[node_flags[n] == 105] {
            eval ws["    not rax\n"];
        } else {
            eval ws["    neg rax\n"];
        };
        eval ws["    push rax\n"];
    } elif[ty == 41] {
        eval ws["    xor rax, rax\n"];
        if[is_nullable_var[qword[n + 16]] != 0] {
            eval ws_null_value_cmp[];
        };
        eval ws["    push rax\n"];
    } elif[ty == 42] {
        eval ge_store_instance[n];
    };
}

// ── statements ──────────────────────────────────────────────────────────

declare func[zemit(phase[int], kind[int])] return[void] {
    eval zork_emit[phase, kind, 0];
}

// a seed path that reports and exits without cleaning up: what was
// written so far stays in the output file
declare func[fatal_keep(kind[int])] return[void] {
    eval cg_emit[kind];
    eval out_flush[];
    eval cg_sys3[60, 1, 0, 0];
}

declare func[w_epilogue_jump()] return[void] {
    eval ws["    jmp L_func_epilogue_"];
    eval wi[G_epi];
    eval ws["\n"];
}

declare func[w_io_print()] return[void] {
    if[G_stderr != 0] {
        eval ws["    call io_err_print\n"];
    } else {
        eval ws["    call io_print\n"];
    };
}

declare func[w_io_out()] return[void] {
    if[G_stderr != 0] {
        eval ws["    call io_err_out\n"];
    } else {
        eval ws["    call io_out\n"];
    };
}

declare func[w_byte_syscall()] return[void] {
    if[G_stderr != 0] {
        eval ws["    pop rax\n    push rax\n    mov rsi, rsp\n    mov rdi, 2\n    mov rdx, 1\n    mov rax, 1\n    syscall\n    add rsp, 8\n"];
    } else {
        eval ws["    pop rax\n    push rax\n    mov rsi, rsp\n    mov rdi, 1\n    mov rdx, 1\n    mov rax, 1\n    syscall\n    add rsp, 8\n"];
    };
}

// a one-character string in .data, printed with io_out
declare func[w_char_out(c[int])] return[void] {
    expr[l] = next_label[];
    eval ws["\nsection .data\n    align 8\nL_char_"];
    eval wi[c];
    eval ws["_"];
    eval wi[l];
    eval ws[": db \""];
    eval wc[c];
    eval ws["\", 0\nsection .text\n    lea rdi, [L_char_"];
    eval wi[c];
    eval ws["_"];
    eval wi[l];
    eval ws["]\n"];
    eval w_io_out[];
}

declare func[w_println_nl()] return[void] {
    if[G_println == 0] {
        return;
    };
    expr[l] = next_label[];
    eval ws["\nsection .data\nL_nl_"];
    eval wi[l];
    eval ws[": db 10, 0\nsection .text\n    lea rdi, [L_nl_"];
    eval wi[l];
    eval ws["]\n"];
    eval w_io_out[];
    op set[G_println] = 0;
}

declare func[is_digit_lit(e[ptr])] return[int] {
    if[node_type[e] != 22] {
        return 0;
    };
    expr[v] = qword[e + 16];
    if[v >= 48 && v <= 57] {
        return 1;
    };
    return 0;
}

declare func[w_read_buf()] return[void] {
    eval ws["    sub rsp, 32\n    mov rax, 0\n    mov rdi, 0\n    mov rsi, rsp\n    mov rdx, 32\n    syscall\n"];
}

declare func[w_read_byte()] return[void] {
    eval ws["    sub rsp, 32\n    mov rax, 0\n    mov rdi, 0\n    mov rsi, rsp\n    mov rdx, 32\n    syscall\n    mov rdi, [rsp + 32]\n    movzx rax, byte [rsp]\n    mov [rdi], al\n    add rsp, 40\n"];
}

// the inline atoi; the eval form repeats its done label and keys the
// sign label on it, the op form keys it on the start label
declare func[w_read_int(eval_form[int])] return[void] {
    expr[a] = next_label[];
    expr[b] = next_label[];
    eval w_read_buf[];
    eval ws["    xor rbx, rbx\n    xor rcx, rcx\n    mov rsi, rsp\n    cmp byte [rsi], '-'\n"];
    eval w_jump["    jne L_ri_start_", a];
    eval w_label["L_ri_start_", a];
    eval ws["    movzx rdi, byte [rsi]\n    cmp rdi, '0'\n"];
    eval w_jump["    jb L_ri_done_", b];
    eval ws["    cmp rdi, '9'\n"];
    eval w_jump["    ja L_ri_done_", b];
    eval ws["    imul rbx, rbx, 10\n    sub rdi, '0'\n    add rbx, rdi\n    inc rsi\n"];
    eval w_jump["    jmp L_ri_start_", a];
    eval w_label["L_ri_done_", b];
    eval ws["    test rcx, rcx\n"];
    mut expr[p] = a;
    if[eval_form != 0] {
        op set[p] = b;
    };
    eval w_jump["    jz L_ri_pos_", p];
    eval ws["    neg rbx\n"];
    eval w_label["L_ri_pos_", p];
    if[eval_form != 0] {
        eval w_label["L_ri_done_", b];
    };
    eval ws["    mov rdi, [rsp + 32]\n    mov [rdi], rbx\n    add rsp, 40\n"];
}

declare func[w_read_bool()] return[void] {
    expr[a] = next_label[];
    expr[b] = next_label[];
    eval w_read_buf[];
    eval ws["    cmp byte [rsp], 't'\n"];
    eval w_jump["    je L_rb_true_", a];
    eval ws["    cmp byte [rsp], 'T'\n"];
    eval w_jump["    je L_rb_true_", a];
    eval w_jump["    jmp L_rb_done_", b];
    eval w_label["L_rb_true_", a];
    eval ws["    mov rbx, 1\n"];
    eval w_label["L_rb_done_", b];
    eval ws["    mov rdi, [rsp + 32]\n    mov [rdi], rbx\n    add rsp, 40\n"];
}

declare func[type_is(t[ptr], name[ptr])] return[int] {
    return ident_equal[t, name];
}

// io.out/println/err with (type, expr) pairs
declare func[gen_io_out_variadic(pairs[ptr], cnt[int])] return[void] {
    limit[i = 0][i < cnt][i += 1] {
        expr[t] = qword[qword[pairs + i * 16] + 16];
        expr[e] = qword[pairs + i * 16 + 8];
        eval gen_expr[e];
        if[type_is[t, "int"] == 1 || type_is[t, "bool"] == 1] {
            eval ws["    pop rdi\n"];
            eval w_io_print[];
        } elif[type_is[t, "byte"] == 1] {
            if[is_digit_lit[e] != 0] {
                eval ws["    pop rax\n"];
                eval w_char_out[qword[e + 16]];
            } else {
                eval w_byte_syscall[];
            };
        } elif[type_is[t, "str"] == 1] {
            eval ws["    pop rdi\n"];
            eval w_io_out[];
        } else {
            eval zset[ZA_NAME1, t];
            eval fatal[32];
        };
    };
    eval w_println_nl[];
}

// io.in with (type, target) pairs; a str entry needs a following len
declare func[gen_io_in_variadic(pairs[ptr], cnt[int], eval_form[int])] return[void] {
    limit[i = 0][i < cnt][i += 1] {
        expr[t] = qword[qword[pairs + i * 16] + 16];
        eval gen_expr[qword[pairs + i * 16 + 8]];
        if[type_is[t, "int"] == 1] {
            eval w_read_int[eval_form];
        } elif[type_is[t, "byte"] == 1] {
            eval w_read_byte[];
        } elif[type_is[t, "bool"] == 1] {
            eval w_read_bool[];
        } elif[type_is[t, "str"] == 1] {
            op set[G_vstr_pending] = 1;
        } elif[type_is[t, "len"] == 1] {
            if[G_vstr_pending == 0] {
                eval zset[ZA_NAME1, t];
                eval fatal[33];
            };
            eval ws["    pop rdx\n    test rdx, rdx\n"];
            eval ws_neg_len_js[];
            eval ws["    pop rsi\n    mov rax, 0\n    mov rdi, 0\n    syscall\n    mov byte [rsi + rax], 0\n"];
            op set[G_vstr_pending] = 0;
        } else {
            eval w_read_byte[];
        };
    };
    if[G_vstr_pending != 0] {
        if[eval_form == 0] {
            eval fatal[35];
        };
        eval ws["    pop rax\n"];
        op set[G_vstr_pending] = 0;
    };
}

// a single typed io.out value (int/bool print, byte); 0 if the type is
// neither so the caller handles it
declare func[gen_io_out_typed(t[ptr], args[ptr], cnt[int])] return[int] {
    if[type_is[t, "int"] == 1 || type_is[t, "bool"] == 1] {
        if[cnt != 0] {
            eval gen_expr[qword[args]];
            eval ws["    pop rdi\n"];
            eval w_io_print[];
            eval w_println_nl[];
        };
        return 1;
    };
    if[type_is[t, "byte"] == 1] {
        if[cnt != 0] {
            expr[e] = qword[args];
            if[is_digit_lit[e] != 0] {
                eval w_char_out[qword[e + 16]];
            } else {
                eval gen_expr[e];
                eval w_byte_syscall[];
            };
            eval w_println_nl[];
        };
        return 1;
    };
    return 0;
}

// a single typed io.in target; 0 if the type isn't int/byte/bool
declare func[gen_io_in_typed(t[ptr], args[ptr], cnt[int], eval_form[int])] return[int] {
    mut expr[k] = 0;
    if[type_is[t, "int"] == 1] {
        op set[k] = 1;
    } elif[type_is[t, "byte"] == 1] {
        op set[k] = 2;
    } elif[type_is[t, "bool"] == 1] {
        op set[k] = 3;
    } else {
        return 0;
    };
    if[cnt == 0] {
        if[eval_form == 0] {
            eval fatal[34];
        };
        return 1;
    };
    eval gen_expr[qword[args]];
    if[k == 1] {
        eval w_read_int[eval_form];
    } elif[k == 2] {
        eval w_read_byte[];
    } else {
        eval w_read_bool[];
    };
    return 1;
}

// io.{println,out,errln,err} names: 1 println, 2 out, 3 errln, 4 err
declare func[io_out_kind(name[ptr])] return[int] {
    if[ident_equal[name, "println"] == 1] {
        return 1;
    };
    if[ident_equal[name, "out"] == 1] {
        return 2;
    };
    if[ident_equal[name, "errln"] == 1] {
        return 3;
    };
    if[ident_equal[name, "err"] == 1] {
        return 4;
    };
    return 0;
}

declare func[set_io_flags(k[int])] return[void] {
    if[k == 1 || k == 3] {
        op set[G_println] = 1;
    } else {
        op set[G_println] = 0;
    };
    if[k >= 3] {
        op set[G_stderr] = 1;
    } else {
        op set[G_stderr] = 0;
    };
}

declare func[gen_return(s[ptr])] return[void] {
    if[qword[s + 8] != 0] {
        eval gen_expr[qword[s + 8]];
        eval ws["    pop rax\n"];
    };
    eval w_epilogue_jump[];
}

declare func[gen_break()] return[void] {
    if[G_brk_cnt == 0] {
        eval zemit[1, 10];
        op set[G_err] = 1;
        eval codegen_error_exit[];
    };
    eval w_jump["    jmp L_limit_done_", qword[G_t + TB_BREAKS + (G_brk_cnt - 1) * 8]];
}

declare func[gen_if(s[ptr])] return[void] {
    expr[done] = next_label[];
    mut expr[c] = s;
    limit[][c != 0][] {
        if[qword[c + 16] == 0] {
            eval gen_block[qword[c + 24], qword[c + 32]];
            break;
        };
        if[qword[c + 40] == 0] {
            eval gen_expr[qword[c + 16]];
            eval ws["    pop rax\n    cmp rax, 0\n"];
            eval w_jump["    je L_if_done_", done];
            eval gen_block[qword[c + 24], qword[c + 32]];
            break;
        };
        expr[nx] = next_label[];
        eval gen_expr[qword[c + 16]];
        eval ws["    pop rax\n    cmp rax, 0\n"];
        eval w_jump["    je L_if_next_", nx];
        eval gen_block[qword[c + 24], qword[c + 32]];
        eval w_jump["    jmp L_if_done_", done];
        eval w_label["L_if_next_", nx];
        op set[c] = qword[c + 40];
    };
    eval w_label["L_if_done_", done];
}

// jump-table eligibility: 3+ unguarded cases of int literals whose span
// is at most 256 and at most 4x the value count; min/max in jt_lo/jt_hi
declare func[match_jt_eligible(s[ptr])] return[int] {
    expr[nc] = qword[s + 32];
    if[nc < 3] {
        return 0;
    };
    expr[cases] = qword[s + 24];
    mut expr[nv] = 0;
    mut expr[lo] = 0;
    mut expr[hi] = 0;
    limit[i = 0][i < nc][i += 1] {
        expr[cs] = qword[cases + i * 8];
        if[qword[cs + 48] != 0] {
            return 0;
        };
        expr[cnt] = qword[cs + 24];
        if[cnt == 0] {
            return 0;
        };
        limit[j = 0][j < cnt][j += 1] {
            expr[v] = qword[qword[cs + 16] + j * 8];
            if[node_type[v] != 22] {
                return 0;
            };
            expr[x] = qword[v + 16];
            if[nv == 0] {
                op set[lo] = x;
                op set[hi] = x;
            } else {
                if[x < lo] {
                    op set[lo] = x;
                };
                if[x > hi] {
                    op set[hi] = x;
                };
            };
            op set[nv] += 1;
        };
    };
    expr[span] = hi - lo;
    if[span < 0 || span > 256 || span > nv * 4] {
        return 0;
    };
    op set[G_jt_lo] = lo;
    op set[G_jt_hi] = hi;
    return 1;
}

declare func[gen_match_jt(s[ptr])] return[void] {
    expr[lo] = G_jt_lo;
    expr[hi] = G_jt_hi;
    expr[n] = hi - lo + 1;
    expr[def] = next_label[];
    expr[jt] = next_label[];
    expr[done] = next_label[];
    expr[nc] = qword[s + 32];
    expr[cases] = qword[s + 24];
    expr[bodies] = ast_alloc[nc * 8];
    limit[i = 0][i < nc][i += 1] {
        op set[qword[bodies + i * 8]] = next_label[];
    };
    expr[map] = ast_alloc[n * 8];
    limit[i = 0][i < n][i += 1] {
        op set[qword[map + i * 8]] = def;
    };
    limit[i = 0][i < nc][i += 1] {
        expr[cs] = qword[cases + i * 8];
        limit[j = 0][j < qword[cs + 24]][j += 1] {
            expr[idx] = qword[qword[qword[cs + 16] + j * 8] + 16] - lo;
            if[qword[map + idx * 8] == def] {
                op set[qword[map + idx * 8]] = qword[bodies + i * 8];
            };
        };
    };
    eval gen_expr[qword[s + 16]];
    eval ws["    pop rax\n    cmp rax, "];
    eval wi[lo];
    eval ws["\n"];
    eval w_jump["    jl L_match_jt_def_", def];
    eval ws["    cmp rax, "];
    eval wi[hi];
    eval ws["\n"];
    eval w_jump["    jg L_match_jt_def_", def];
    if[lo != 0] {
        eval ws["    sub rax, "];
        eval wi[lo];
        eval ws["\n"];
    };
    eval ws["    lea rbx, [L_match_jt_"];
    eval wi[jt];
    eval ws["]\n    jmp qword [rbx + rax * 8]\n"];
    limit[i = 0][i < nc][i += 1] {
        expr[cs] = qword[cases + i * 8];
        eval w_label["L_match_body_", qword[bodies + i * 8]];
        eval gen_block[qword[cs + 32], qword[cs + 40]];
        eval w_jump["    jmp L_match_done_", done];
    };
    eval w_label["L_match_jt_def_", def];
    if[qword[s + 40] != 0] {
        eval gen_block[qword[s + 40], qword[s + 48]];
    };
    eval w_label["L_match_done_", done];
    eval ws["\nsection .data\n    align 8\n"];
    eval w_label["L_match_jt_", jt];
    limit[i = 0][i < n][i += 1] {
        expr[e] = qword[map + i * 8];
        if[e == def] {
            eval w_jump["    dq L_match_jt_def_", def];
        } else {
            eval w_jump["    dq L_match_body_", e];
        };
    };
    eval ws["section .text\n"];
}

declare func[gen_match(s[ptr])] return[void] {
    if[match_jt_eligible[s] == 1] {
        eval gen_match_jt[s];
        return;
    };
    expr[done] = next_label[];
    eval gen_expr[qword[s + 16]];
    expr[cases] = qword[s + 24];
    limit[i = 0][i < qword[s + 32]][i += 1] {
        expr[cs] = qword[cases + i * 8];
        expr[nx] = next_label[];
        expr[body] = next_label[];
        limit[j = 0][j < qword[cs + 24]][j += 1] {
            expr[v] = qword[qword[cs + 16] + j * 8];
            if[node_type[v] == 47] {
                eval gen_expr[qword[v + 8]];
                eval gen_expr[qword[v + 16]];
                expr[f] = next_label[];
                eval ws["    pop rcx\n    pop rbx\n    mov rax, [rsp]\n    cmp rax, rbx\n"];
                eval w_jump["    jl L_range_fail_", f];
                eval ws["    cmp rax, rcx\n"];
                eval w_jump["    jg L_range_fail_", f];
                eval w_jump["    jmp L_match_body_", body];
                eval w_label["L_range_fail_", f];
            } else {
                eval gen_expr[v];
                eval ws["    pop rax\n    mov rbx, [rsp]\n    cmp rbx, rax\n"];
                eval w_jump["    je L_match_body_", body];
            };
        };
        eval w_jump["    jmp L_match_next_", nx];
        eval w_label["L_match_body_", body];
        if[qword[cs + 48] != 0] {
            eval gen_expr[qword[cs + 48]];
            eval ws["    pop rax\n    cmp rax, 0\n"];
            eval w_jump["    je L_match_next_", nx];
        };
        eval ws["    add rsp, 8\n"];
        eval gen_block[qword[cs + 32], qword[cs + 40]];
        eval w_jump["    jmp L_match_done_", done];
        eval w_label["L_match_next_", nx];
    };
    eval ws["    add rsp, 8\n"];
    if[qword[s + 40] != 0] {
        eval gen_block[qword[s + 40], qword[s + 48]];
    };
    eval w_label["L_match_done_", done];
}

// "[var_" [<store>_] name, skipping the prefix for mutable-symbol names
declare func[w_bind_var(name[ptr])] return[void] {
    eval ws["[var_"];
    if[G_store != 0] {
        if[mut_sym_lookup[name] != 1] {
            eval wsl[G_store];
            eval ws["_"];
        };
    };
    eval wsl[name];
}

declare func[gen_base(s[ptr])] return[void] {
    expr[name] = qword[s + 16];
    expr[off] = local_sym_lookup[name];
    if[off != 0] {
        eval emit_local_var_load[name, off];
    } else {
        eval ws["    mov rax, "];
        eval w_bind_var[name];
        eval ws["]\n"];
    };
    eval ws["    push rax\n"];
    eval gen_expr[qword[s + 24]];
    eval ws["    pop rbx\n    pop rax\n    cmp rax, rbx\n"];
    expr[l] = next_label[];
    eval w_jump["    jne L_base_done_", l];
    eval gen_block[qword[s + 32], qword[s + 40]];
    eval w_epilogue_jump[];
    eval w_label["L_base_done_", l];
}

declare func[gen_block_const(s[ptr])] return[void] {
    eval ws["    ; expr["];
    eval wsl[qword[s + 24]];
    eval ws["]\n"];
    if[qword[s + 32] == 0] {
        return;
    };
    eval gen_expr[qword[s + 32]];
    eval ws["    pop rax\n    mov "];
    eval w_prefixed_var[qword[s + 24]];
    eval ws["], rax\n"];
}

declare func[gen_expr_bind(s[ptr])] return[void] {
    expr[name] = qword[s + 16];
    eval ws["    ; expr["];
    eval wsl[name];
    eval ws["]\n"];
    eval gen_expr[qword[s + 24]];
    expr[off] = local_sym_lookup[name];
    if[off != 0] {
        eval emit_local_var_store[name, off];
        return;
    };
    eval ws["    pop rax\n    mov "];
    eval w_bind_var[name];
    eval ws["], rax\n"];
}

// a pred variable's value into rax (no store prefix)
declare func[w_pred_var_load(name[ptr])] return[void] {
    expr[off] = local_sym_lookup[name];
    if[off != 0] {
        eval emit_local_var_load[name, off];
    } else {
        eval ws["    mov rax, [var_"];
        eval wsl[name];
        eval ws["]\n"];
    };
}

declare func[guard_is_true(g[ptr])] return[int] {
    if[g == 0] {
        return 0;
    };
    if[node_type[g] == 22 && qword[g + 16] == 1] {
        return 1;
    };
    return 0;
}

declare func[gen_isolated_pred(s[ptr])] return[void] {
    expr[l] = next_label[];
    if[qword[s + 8] != 0] {
        eval w_pred_var_load[qword[s + 8]];
    } else {
        eval gen_expr[qword[s + 16]];
        eval ws["    pop rax\n"];
    };
    eval ws["    cmp rax, 0\n"];
    if[node_flags[s] == 1] {
        eval w_jump["    jne L_pred_", l];
    } else {
        eval w_jump["    je L_pred_", l];
    };
    eval gen_block[qword[s + 24], qword[s + 32]];
    eval w_label["L_pred_", l];
}

// a pred arm at blk[i]; returns how many following arms it consumed
declare func[gen_pred_arm(blk[ptr], cnt[int], i[int])] return[int] {
    expr[s] = qword[blk + i * 8];
    expr[name] = qword[s + 8];
    if[name == 0] {
        eval gen_isolated_pred[s];
        return 0;
    };
    if[node_flags[s] == 1] {
        // the seed compares the name against the previous arm node itself,
        // so a negated arm never joins a chain from here
        mut expr[k] = i;
        limit[][k > 0][] {
            op set[k] -= 1;
            expr[p] = qword[blk + k * 8];
            if[node_type[p] != 11] {
                break;
            };
            if[ident_equal[name, p] != 1] {
                break;
            };
            if[node_flags[p] == 0] {
                return 0;
            };
        };
        eval gen_isolated_pred[s];
        return 0;
    };
    mut expr[n] = 0;
    mut expr[k] = i;
    limit[][k < cnt - 1][] {
        op set[k] += 1;
        expr[p] = qword[blk + k * 8];
        if[node_type[p] != 11] {
            break;
        };
        if[ident_equal[name, qword[p + 8]] != 1] {
            break;
        };
        if[node_flags[p] != 1] {
            break;
        };
        op set[n] += 1;
    };
    if[n == 0] {
        eval gen_isolated_pred[s];
        return 0;
    };
    expr[b] = G_label;
    op set[G_label] += n + 2;
    limit[j = 0][j <= n][j += 1] {
        expr[a] = qword[blk + (i + j) * 8];
        if[j == 0] {
            eval w_pred_var_load[qword[a + 8]];
            eval ws["    cmp rax, 0\n"];
            eval w_jump["    je L_pred_", b + 1];
        } else {
            eval w_label["L_pred_", b + j];
            if[guard_is_true[qword[a + 16]] == 0] {
                eval gen_expr[qword[a + 16]];
                eval ws["    pop rax\n    cmp rax, 0\n"];
                eval w_jump["    je L_pred_", b + j + 1];
            };
        };
        eval gen_block[qword[a + 24], qword[a + 32]];
        eval w_jump["    jmp L_pred_", b];
    };
    expr[last] = qword[blk + (i + n) * 8];
    if[guard_is_true[qword[last + 16]] == 0] {
        eval w_label["L_pred_", b + n + 1];
        eval ws["    ; op halt triggered\n    mov rax, 60\n    mov rdi, 1\n    syscall\n"];
    };
    eval w_label["L_pred_", b];
    return n;
}

declare func[gen_limit(s[ptr])] return[void] {
    expr[l] = next_label[];
    if[qword[s + 40] == 0 && qword[s + 16] != 0] {
        eval zemit[5, 1];
    };
    if[qword[s + 16] != 0] {
        eval gen_expr[qword[s + 16]];
        eval ws["    pop rax\n"];
    };
    eval w_label["L_limit_start_", l];
    if[qword[s + 40] != 0] {
        eval gen_expr[qword[s + 40]];
        eval ws["    pop rax\n    cmp rax, 0\n    je L_limit_done_"];
        eval wi[l];
        eval ws["\n"];
    };
    if[G_brk_cnt < 20] {
        op set[qword[G_t + TB_BREAKS + G_brk_cnt * 8]] = l;
        op set[G_brk_cnt] += 1;
    };
    eval gen_block[qword[s + 24], qword[s + 32]];
    op set[G_brk_cnt] -= 1;
    if[qword[s + 48] != 0] {
        eval gen_expr[qword[s + 48]];
        eval ws["    pop rax\n"];
    };
    eval w_jump["    jmp L_limit_start_", l];
    eval w_label["L_limit_done_", l];
}

// the instruction head of a compound update whose source is rax; the
// shift forms move the count to cl first. Returns 1 for the cl forms.
declare func[w_op_ins(opk[int])] return[int] {
    if[opk == 76] {
        eval ws["    mov "];
    } elif[opk == 83] {
        eval ws["    add "];
    } elif[opk == 84] {
        eval ws["    sub "];
    } elif[opk == 106] {
        eval ws["    and "];
    } elif[opk == 107] {
        eval ws["    or "];
    } elif[opk == 108] {
        eval ws["    xor "];
    } elif[opk == 109] {
        eval ws["    mov rcx, rax\n    shl qword "];
        return 1;
    } else {
        eval ws["    mov rcx, rax\n    sar qword "];
        return 1;
    };
    return 0;
}

declare func[w_src_tail(shift[int])] return[void] {
    if[shift != 0] {
        eval ws["], cl\n"];
    } else {
        eval ws["], rax\n"];
    };
}

// a store-instance field update: the value in rbx, the struct in rax
declare func[w_field_store(opk[int], off[int])] return[void] {
    mut expr[shift] = 0;
    if[opk == 76] {
        eval ws["    mov [rax + "];
    } elif[opk == 83] {
        eval ws["    add qword [rax + "];
    } elif[opk == 84] {
        eval ws["    sub qword [rax + "];
    } elif[opk == 106] {
        eval ws["    and qword [rax + "];
    } elif[opk == 107] {
        eval ws["    or qword [rax + "];
    } elif[opk == 108] {
        eval ws["    xor qword [rax + "];
    } elif[opk == 109] {
        eval ws["    mov rcx, rbx\n    shl qword [rax + "];
        op set[shift] = 1;
    } else {
        eval ws["    mov rcx, rbx\n    sar qword [rax + "];
        op set[shift] = 1;
    };
    eval wi[off];
    if[shift != 0] {
        eval ws["], cl\n"];
    } else {
        eval ws["], rbx\n"];
    };
}

// the combining instruction of an array element update (rdx op= rcx)
declare func[w_elem_op(opk[int])] return[void] {
    if[opk == 83] {
        eval ws["    add rdx, rcx\n"];
    } elif[opk == 84] {
        eval ws["    sub rdx, rcx\n"];
    } elif[opk == 106] {
        eval ws["    and rdx, rcx\n"];
    } elif[opk == 107] {
        eval ws["    or rdx, rcx\n"];
    } elif[opk == 108] {
        eval ws["    xor rdx, rcx\n"];
    } elif[opk == 109] {
        eval ws["    shl rdx, cl\n"];
    } else {
        eval ws["    sar rdx, cl\n"];
    };
}

// name[i] op= value: value and index are on the stack
declare func[gen_elem_store(opk[int], name[ptr])] return[void] {
    expr[byte_elem] = local_sym_elem_size[name];
    eval ws["    pop rbx\n    pop rcx\n"];
    expr[off] = local_sym_lookup[name];
    if[off != 0] {
        eval ws["    lea rax, [rbp "];
        eval wi[off];
        eval ws["]\n"];
    } else {
        eval ws["    lea rax, "];
        eval w_prefixed_var[name];
        eval ws["]\n"];
    };
    eval ws["    cmp rbx, [rax - 8]\n"];
    eval ws_bounds_jae[];
    if[byte_elem == 1] {
        if[opk == 76] {
            eval ws["    mov byte [rax + rbx], cl\n"];
            return;
        };
        eval ws["    movzx rdx, byte [rax + rbx]\n"];
        eval w_elem_op[opk];
        eval ws["    mov byte [rax + rbx], dl\n"];
        return;
    };
    if[opk == 76] {
        eval ws["    mov [rax + rbx*8], rcx\n"];
        return;
    };
    eval ws["    mov rdx, [rax + rbx*8]\n"];
    eval w_elem_op[opk];
    eval ws["    mov [rax + rbx*8], rdx\n"];
}

// op set[base[i]] / op set[deref[p][i]] once no store field matched
declare func[gen_op_set_elem(opk[int], b[ptr], args[ptr], cnt[int])] return[void] {
    if[cnt != 1] {
        eval ws["    pop rax\n"];
        return;
    };
    expr[bty] = node_type[b];
    if[bty == 25] {
        eval gen_expr[qword[args]];
        eval gen_elem_store[opk, qword[b + 16]];
        return;
    };
    if[bty != 34] {
        eval ws["    pop rax\n"];
        return;
    };
    eval gen_expr[qword[args]];
    eval gen_expr[qword[b + 16]];
    eval ws["    pop rax\n"];
    eval ws_null_deref_cmp[];
    eval ws["    pop rbx\n    pop rcx\n"];
    if[node_flags[b] == 1] {
        eval ws["    mov [rax + rbx], rcx\n"];
    } else {
        eval ws["    mov byte [rax + rbx], cl\n"];
    };
}

declare func[gen_op_set_member(opk[int], t[ptr])] return[void] {
    if[node_flags[t] == 1] {
        expr[field] = qword[t + 16];
        expr[b] = qword[t + 8];
        expr[bty] = node_type[b];
        if[bty == 25] {
            expr[name] = qword[b + 16];
            expr[sn] = store_inst_lookup[name];
            if[sn == 0] {
                eval fatal_keep[28];
            };
            expr[off] = find_store_field_offset[sn, field];
            if[off == 0 - 1] {
                eval fatal[29];
            };
            expr[slot] = local_sym_lookup[name];
            eval ws["    pop rax\n    mov rbx, rax\n    mov rax, [rbp "];
            eval wi[slot];
            eval ws["]\n"];
            eval w_field_store[opk, off];
            return;
        };
        if[bty == 26] {
            eval walk_member_chain[b];
            eval ws["    pop rax\n    pop rbx\n"];
            expr[off] = find_store_field_offset[qword[b + 16], field];
            if[off == 0 - 1] {
                eval fatal[29];
            };
            eval w_field_store[opk, off];
            return;
        };
        eval ws["    pop rax\n"];
        return;
    };
    expr[b] = qword[t + 8];
    expr[args] = qword[t + 16];
    expr[cnt] = qword[t + 24];
    if[cnt == 1 && node_type[b] == 25] {
        expr[a] = qword[args];
        if[node_type[a] == 25] {
            op set[G_resolved] = resolve_ns_alias[qword[b + 16]];
            if[store_var_lookup[G_resolved, qword[a + 16]] == 1] {
                eval ws["    pop rax\n"];
                expr[shift] = w_op_ins[opk];
                eval ws["[var_"];
                eval wsl[G_resolved];
                eval ws["_"];
                eval wsl[qword[a + 16]];
                eval w_src_tail[shift];
                if[opk != 76] {
                    eval ws["    mov rax, [var_"];
                    eval wsl[G_resolved];
                    eval ws["_"];
                    eval wsl[qword[a + 16]];
                    eval ws["]\n"];
                };
                return;
            };
            if[is_store_name[qword[b + 16]] == 1] {
                eval zset[ZA_NAME1, qword[b + 16]];
                eval fatal[29];
            };
        };
    };
    eval gen_op_set_elem[opk, b, args, cnt];
}

declare func[gen_op_set_ident(opk[int], name[ptr])] return[void] {
    if[mut_sym_lookup[name] == 1] {
        eval zset[ZA_NAME1, name];
        eval zemit[1, 9];
        op set[G_err] = 1;
        eval codegen_error_exit[];
    };
    expr[off] = local_sym_lookup[name];
    if[off != 0] {
        if[opk == 76] {
            eval emit_local_var_store[name, off];
            return;
        };
        eval ws["    pop rax\n"];
        expr[shift] = w_op_ins[opk];
        eval ws["[rbp "];
        eval wi[off];
        eval w_src_tail[shift];
        eval ws["    mov rax, [rbp "];
        eval wi[off];
        eval ws["]\n"];
        return;
    };
    if[is_global_var_declared[name] == 0] {
        eval zset[ZA_NAME1, name];
        eval fatal[20];
    };
    eval ws["    pop rax\n"];
    expr[shift] = w_op_ins[opk];
    eval w_prefixed_var[name];
    eval w_src_tail[shift];
    if[opk != 76] {
        eval ws["    mov rax, "];
        eval w_prefixed_var[name];
        eval ws["]\n"];
    };
}

declare func[gen_op_set(s[ptr])] return[void] {
    eval gen_expr[qword[s + 24]];
    expr[t] = qword[s + 16];
    expr[tty] = node_type[t];
    expr[opk] = node_flags[s];
    if[tty == 34] {
        eval gen_expr[qword[t + 16]];
        eval ws["    pop rax\n"];
        eval ws_null_deref_cmp[];
        if[node_flags[t] == 1] {
            eval ws["    pop rbx\n    mov [rax], rbx\n"];
        } else {
            eval ws["    pop rbx\n    mov byte [rax], bl\n"];
        };
    } elif[tty == 25] {
        eval gen_op_set_ident[opk, qword[t + 16]];
    } elif[tty == 26] {
        eval gen_op_set_member[opk, t];
    } else {
        eval ws["    pop rax\n"];
    };
}

// evaluate call args left to right and pop them into the SysV registers
declare func[w_call_args(args[ptr], cnt[int])] return[void] {
    limit[i = 0][i < cnt][i += 1] {
        eval gen_expr[qword[args + i * 8]];
    };
    limit[i = cnt - 1][i >= 0][i -= 1] {
        eval w_pop_arg[i];
    };
}

declare func[w_call2(a[ptr], b[ptr])] return[void] {
    eval ws["    call "];
    eval wsl[a];
    eval ws["_"];
    eval wsl[b];
    eval ws["\n"];
}

// a plain call statement: eval f[args] / eval ns.f[args]
declare func[gen_eval_normal(s[ptr])] return[void] {
    expr[name] = qword[s + 24];
    expr[args] = qword[s + 32];
    expr[cnt] = qword[s + 40];
    op set[G_ffi_call] = 0;
    op set[G_ffi_bytes] = 0;
    if[is_func_name[name] != 0] {
        if[is_extern_func[name] != 0] {
            op set[G_ffi_call] = 1;
            if[cnt - 6 > 0] {
                op set[G_ffi_bytes] = (cnt - 6) << 3;
            };
        };
    };
    expr[ffi] = G_ffi_call;
    if[ffi == 0] {
        limit[i = 0][i < cnt][i += 1] {
            eval gen_expr[qword[args + i * 8]];
            op set[G_ffi_call] = ffi;
        };
        limit[i = cnt - 1][i >= 0][i -= 1] {
            eval w_pop_arg[i];
        };
    } else {
        limit[i = cnt - 1][i >= 0][i -= 1] {
            eval gen_expr[qword[args + i * 8]];
            op set[G_ffi_call] = ffi;
        };
        limit[i = 0][i < cnt][i += 1] {
            eval w_pop_arg[i];
        };
    };
    expr[ns] = qword[s + 16];
    if[ns != 0] {
        if[is_module_name[ns] != 0] {
            expr[own] = module_func_lookup[ns, name];
            if[own != 0] {
                if[qword[qword[G_a + 8]] != 0] {
                    eval zset[ZA_NODE, s];
                    eval zset[ZA_SCOPE, own];
                    eval fatal[40];
                };
                op set[G_owner] = own;
                eval w_call2[own, name];
                return;
            };
        };
        op set[G_ffi_call] = 0;
        eval w_call2[resolve_ns_alias[ns], name];
        return;
    };
    expr[tb] = G_t + TB_STORE_OPS;
    if[G_store != 0] {
        limit[i = 0][i < G_sop_cnt][i += 1] {
            expr[e] = tb + i * 24;
            if[ident_eq[qword[e], G_store] == 1] {
                if[ident_eq[qword[e + 8], name] == 1] {
                    eval w_call2[G_store, name];
                    return;
                };
            };
        };
    };
    if[G_mod != 0] {
        if[module_func_lookup[G_mod, name] != 0] {
            eval w_call2[G_mod, name];
            return;
        };
    };
    limit[i = 0][i < G_sop_cnt][i += 1] {
        expr[e] = tb + i * 24;
        if[ident_eq[qword[e + 8], name] == 1] {
            eval w_call2[qword[e], name];
            return;
        };
    };
    if[is_func_name[name] == 0] {
        if[func_var_lookup[name] != 0] {
            expr[off] = local_sym_lookup[name];
            if[off != 0] {
                eval ws["    mov rax, [rbp "];
                eval wi[off];
                eval ws["]\n"];
            } else {
                eval ws["    mov rax, "];
                eval w_prefixed_var[name];
                eval ws["]\n"];
            };
            eval ws_null_deref_cmp[];
            eval ws["    call rax\n"];
            return;
        };
    };
    if[G_ffi_call != 0] {
        eval ws_ffi_prologue[];
    };
    eval ws["    call "];
    eval wsl[name];
    eval ws["\n"];
    if[G_ffi_call != 0] {
        eval ws_ffi_epilogue[];
        if[G_ffi_bytes != 0] {
            eval ws["    add rsp, "];
            eval wi[G_ffi_bytes];
            eval ws["\n"];
        };
        op set[G_ffi_call] = 0;
    };
}

declare func[gen_eval(s[ptr])] return[void] {
    expr[ns] = qword[s + 16];
    if[ns != 0] {
        if[ident_equal[ns, "io"] == 1] {
            expr[name] = qword[s + 24];
            expr[t] = qword[s + 8];
            expr[args] = qword[s + 32];
            expr[cnt] = qword[s + 40];
            expr[k] = io_out_kind[name];
            if[k != 0] {
                eval set_io_flags[k];
                if[t != 0] {
                    if[t == 0 - 1] {
                        eval gen_io_out_variadic[args, cnt];
                        return;
                    };
                    if[gen_io_out_typed[t, args, cnt] != 0] {
                        return;
                    };
                    if[G_println != 0] {
                        if[cnt != 0] {
                            eval gen_expr[qword[args]];
                            eval ws["    pop rdi\n"];
                            eval w_io_out[];
                            eval w_println_nl[];
                        };
                        return;
                    };
                };
            } elif[ident_equal[name, "in"] == 1] {
                if[t != 0] {
                    if[t == 0 - 1] {
                        eval gen_io_in_variadic[args, cnt, 1];
                        return;
                    };
                    if[gen_io_in_typed[t, args, cnt, 1] != 0] {
                        return;
                    };
                };
            };
        };
    };
    eval gen_eval_normal[s];
}

// op ns.name[args] through the store-op table
declare func[gen_op_dispatch(s[ptr])] return[void] {
    expr[name] = qword[s + 16];
    if[G_sop_cnt != 0] {
        expr[rns] = resolve_ns_alias[qword[s + 8]];
        expr[tb] = G_t + TB_STORE_OPS;
        limit[i = 0][i < G_sop_cnt][i += 1] {
            expr[e] = tb + i * 24;
            if[ident_eq[qword[e], rns] == 1] {
                if[ident_eq[qword[e + 8], name] == 1] {
                    eval w_call_args[qword[s + 32], qword[s + 40]];
                    eval w_call2[qword[e], qword[e + 8]];
                    return;
                };
            };
        };
    };
    eval zset[ZA_NAME1, qword[s + 8]];
    eval zset[ZA_NAME2, name];
    eval fatal[18];
}

declare func[gen_op_io_str(s[ptr])] return[void] {
    expr[cnt] = qword[s + 40];
    if[cnt == 0] {
        return;
    };
    expr[e] = qword[qword[s + 32]];
    if[node_type[e] != 23] {
        eval gen_op_dispatch[s];
        return;
    };
    if[qword[e + 24] == 1] {
        expr[c] = deref[qword[e + 16]];
        if[c >= 48 && c <= 57] {
            eval w_char_out[c];
            eval w_println_nl[];
            return;
        };
    };
    expr[l] = next_label[];
    eval emit_string_data[e, l];
    eval ws["    mov rax, 1\n"];
    if[G_stderr != 0] {
        eval ws["    mov rdi, 2\n"];
    } else {
        eval ws["    mov rdi, 1\n"];
    };
    eval ws["    lea rsi, [str_lit_"];
    eval wi[l];
    eval ws["]\n    mov rdx, str_lit_"];
    eval wi[l];
    eval ws["_len\n\n    syscall\n"];
    eval w_println_nl[];
}

declare func[gen_op(s[ptr])] return[void] {
    expr[ns] = qword[s + 8];
    expr[name] = qword[s + 16];
    if[ns != 0] {
        if[is_ns_declared[ns] == 0] {
            eval zset[ZA_NAME1, ns];
            eval fatal[17];
        };
    } else {
        if[ident_equal[name, "halt"] == 0] {
            eval zset[ZA_NAME1, 0];
            eval zset[ZA_NAME2, name];
            eval fatal[18];
        };
        if[qword[s + 40] != 0] {
            eval zemit[5, 2];
        };
        eval ws["    ; op halt triggered\n    mov rax, 60\n    mov rdi, 1\n    syscall\n"];
        return;
    };
    if[ident_equal[resolve_ns_alias[ns], "io"] == 0] {
        eval gen_op_dispatch[s];
        return;
    };
    expr[t] = qword[s + 24];
    expr[args] = qword[s + 32];
    expr[cnt] = qword[s + 40];
    expr[k] = io_out_kind[name];
    if[k != 0] {
        eval set_io_flags[k];
        if[t == 0] {
            eval gen_op_io_str[s];
            return;
        };
        if[t == 0 - 1] {
            eval gen_io_out_variadic[args, cnt];
            return;
        };
        if[gen_io_out_typed[t, args, cnt] != 0] {
            return;
        };
        eval gen_op_io_str[s];
        return;
    };
    if[ident_equal[name, "in"] == 1] {
        if[t == 0 - 1] {
            eval gen_io_in_variadic[args, cnt, 0];
            return;
        };
        if[t != 0] {
            if[gen_io_in_typed[t, args, cnt, 0] != 0] {
                return;
            };
        };
    };
    eval gen_op_dispatch[s];
}

declare func[gen_block(blk[ptr], cnt[int])] return[void] {
    mut expr[i] = 0;
    limit[][i < cnt][] {
        expr[s] = qword[blk + i * 8];
        if[s == 0] {
            eval zemit[2, 16];
            op set[G_err] = 1;
        } else {
            expr[ty] = node_type[s];
            if[ty == 36] {
                eval zset[ZA_LINE, qword[s + 32] & 4294967295];
                eval zset[ZA_COL, qword[s + 36] & 4294967295];
            } elif[ty == 45] {
                eval zset[ZA_LINE, qword[s + 56] & 4294967295];
                eval zset[ZA_COL, qword[s + 60] & 4294967295];
            } else {
                eval zset[ZA_LINE, 0];
                eval zset[ZA_COL, 0];
            };
            if[ty == 6] {
                eval gen_expr_bind[s];
            } elif[ty == 12] {
                eval gen_block_const[s];
            } elif[ty == 8] {
                eval gen_eval[s];
            } elif[ty == 11] {
                op set[i] += gen_pred_arm[blk, cnt, i];
            } elif[ty == 9] {
                eval gen_limit[s];
            } elif[ty == 36] {
                eval gen_op_set[s];
            } elif[ty == 7] {
                eval gen_op[s];
            } elif[ty == 10] {
                eval gen_base[s];
            } elif[ty == 38] {
                eval gen_return[s];
            } elif[ty == 39] {
                eval gen_expr[qword[s + 8]];
                eval ws["    pop rax\n"];
                eval w_epilogue_jump[];
            } elif[ty == 43] {
                eval gen_break[];
            } elif[ty == 44] {
                eval gen_if[s];
            } elif[ty == 45] {
                eval gen_match[s];
            };
        };
        op set[G_stderr] = 0;
        op set[G_println] = 0;
        op set[i] += 1;
    };
}

// ── top-level declarations ──────────────────────────────────────────────

declare func[w_epilogue()] return[void] {
    eval w_label["L_func_epilogue_", G_epi];
    eval ws["    mov rsp, rbp\n    pop rbp\n    ret\n"];
}

// the prologue shared by every Sigma-bodied function: a fresh epilogue
// label, the scope, the stack frame
declare func[begin_body(d[ptr], scope[ptr])] return[void] {
    op set[G_epi] = next_label[];
    op set[G_scope] = scope;
    eval emit_stack_prologue[d];
}

declare func[gen_func_decl(d[ptr], prog[ptr])] return[void] {
    if[qword[d + 72] == 1] {
        return;
    };
    eval ws[build_mangled_name[qword[d + 16]]];
    eval ws[":\n"];
    eval begin_body[d, qword[d + 16]];
    if[ident_equal[qword[d + 16], "main"] == 1] {
        // top-level expr binds initialise at the start of main; the seed
        // leaves the module pointer at the last bind's module
        expr[body] = qword[prog + 16];
        limit[i = 0][i < qword[prog + 24]][i += 1] {
            expr[b] = qword[body + i * 8];
            if[node_type[b] == 6] {
                eval gen_expr[qword[b + 24]];
                eval ws["    pop rax\n    mov [var_"];
                op set[G_mod] = module_of_decl[b];
                eval ws[build_mangled_name[qword[b + 16]]];
                eval ws["], rax\n"];
            };
        };
    };
    eval gen_block[qword[d + 48], qword[d + 56]];
    op set[G_scope] = 0;
    eval w_epilogue[];
}

declare func[gen_op_decl(d[ptr])] return[void] {
    eval wsl[qword[d + 16]];
    eval ws[":\n"];
    if[qword[d + 48] != 0] {
        eval begin_body[d, qword[d + 16]];
        eval gen_block[qword[d + 40], qword[d + 48]];
        op set[G_scope] = 0;
        eval w_epilogue[];
        return;
    };
    expr[e] = qword[d + 40];
    if[node_type[e] == 27] {
        eval write_asm_block[qword[e + 16], qword[e + 24]];
        if[G_obj != 0] {
            if[asm_body_ends_with_ret[qword[e + 16], qword[e + 24]] != 0] {
                return;
            };
        };
        eval ws["\n    ret\n"];
        return;
    };
    eval begin_body[d, qword[d + 16]];
    eval gen_expr[e];
    op set[G_scope] = 0;
    eval ws["    pop rax\n"];
    eval w_epilogue[];
}

declare func[w_param_reg_store(i[int])] return[void] {
    if[i == 0] {
        eval ws["], rdi\n"];
    } elif[i == 1] {
        eval ws["], rsi\n"];
    } elif[i == 2] {
        eval ws["], rdx\n"];
    } elif[i == 3] {
        eval ws["], rcx\n"];
    } elif[i == 4] {
        eval ws["], r8\n"];
    } else {
        eval ws["], r9\n"];
    };
}

declare func[gen_store_op(sn[ptr], d[ptr])] return[void] {
    eval w_call2_label[sn, qword[d + 16]];
    if[qword[d + 48] != 0] {
        eval begin_body[d, qword[d + 16]];
        eval gen_block[qword[d + 40], qword[d + 48]];
        op set[G_scope] = 0;
        eval w_epilogue[];
        return;
    };
    expr[e] = qword[d + 40];
    if[node_type[e] != 27] {
        eval begin_body[d, qword[d + 16]];
        eval gen_expr[e];
        op set[G_scope] = 0;
        eval ws["    pop rax\n"];
        eval w_epilogue[];
        return;
    };
    // an @asm op: spill the register params into the store's slots
    expr[ps] = qword[d + 24];
    limit[i = 0][i < qword[d + 32] && i < 6][i += 1] {
        eval ws["    mov [var_"];
        eval wsl[sn];
        eval ws["_"];
        eval wsl[qword[qword[ps + i * 8] + 16]];
        eval w_param_reg_store[i];
    };
    eval write_asm_block[qword[e + 16], qword[e + 24]];
    eval ws["\n    ret\n"];
}

// <a>_<b>:
declare func[w_call2_label(a[ptr], b[ptr])] return[void] {
    eval wsl[a];
    eval ws["_"];
    eval wsl[b];
    eval ws[":\n"];
}

declare func[gen_store_decl(d[ptr])] return[void] {
    expr[sn] = qword[d + 16];
    expr[ms] = qword[d + 24];
    limit[i = 0][i < qword[d + 32]][i += 1] {
        op set[G_store] = sn;
        expr[m] = qword[ms + i * 8];
        expr[ty] = node_type[m];
        if[ty == 5] {
            eval gen_store_op[sn, m];
            op set[G_store] = 0;
        } elif[ty == 4] {
            eval wsl[qword[m + 16]];
            eval ws[":\n"];
            eval w_call2_label[sn, qword[m + 16]];
            eval begin_body[m, sn];
            eval gen_block[qword[m + 48], qword[m + 56]];
            op set[G_scope] = 0;
            eval w_epilogue[];
            op set[G_store] = 0;
        };
    };
    op set[G_store] = 0;
}

declare func[gen_const_decl(d[ptr])] return[void] {
    expr[e] = qword[d + 32];
    if[e != 0 && node_type[e] == 23] {
        return;
    };
    eval ws["    ; expr["];
    eval ws[build_mangled_name[qword[d + 24]]];
    eval ws["]\n"];
    if[e == 0] {
        return;
    };
    eval gen_expr[e];
    eval ws["    pop rax\n    mov [var_"];
    eval ws[build_mangled_name[qword[d + 24]]];
    eval ws["], rax\n"];
}

declare func[text_pass(prog[ptr])] return[void] {
    expr[body] = qword[prog + 16];
    limit[i = 0][i < qword[prog + 24]][i += 1] {
        eval use_decl_src[i];
        eval zset[ZA_LINE, 0];
        eval zset[ZA_COL, 0];
        expr[d] = qword[body + i * 8];
        op set[G_mod] = module_of_decl[d];
        expr[ty] = node_type[d];
        if[ty == 4] {
            eval gen_func_decl[d, prog];
        } elif[ty == 5] {
            eval gen_op_decl[d];
        } elif[ty == 3] {
            eval gen_store_decl[d];
        } elif[ty == 12] {
            eval gen_const_decl[d];
        } elif[ty == 13] {
            eval ws["    ; expr["];
            eval wsl[qword[d + 24]];
            eval ws["]\n"];
        };
    };
}

declare func[ns_register(name[ptr])] return[void] {
    if[G_ns_cnt < 96] {
        op set[qword[G_t + TB_NS + G_ns_cnt * 8]] = name;
        op set[G_ns_cnt] += 1;
    };
}

// use declarations (namespaces, aliases) and the store-op table
declare func[use_scan(prog[ptr])] return[void] {
    op set[G_ns_cnt] = 0;
    op set[G_alias_cnt] = 0;
    op set[G_sop_cnt] = 0;
    expr[body] = qword[prog + 16];
    limit[i = 0][i < qword[prog + 24]][i += 1] {
        expr[d] = qword[body + i * 8];
        expr[ty] = node_type[d];
        if[ty == 2] {
            expr[alias] = qword[d + 32];
            expr[n] = qword[d + 24];
            if[alias != 0] {
                eval ns_register[alias];
            };
            if[n != 0] {
                expr[real] = qword[qword[d + 16] + (n - 1) * 8];
                if[alias != 0 && G_alias_cnt < 40] {
                    expr[tb] = G_t + TB_ALIAS;
                    mut expr[slot] = tb + alias_hash[alias] * 16;
                    limit[][qword[slot] != 0][] {
                        op set[slot] += 16;
                        if[slot >= tb + 2048] {
                            op set[slot] = tb;
                        };
                    };
                    op set[qword[slot]] = alias;
                    op set[qword[slot + 8]] = real;
                    op set[G_alias_cnt] += 1;
                };
                eval ns_register[real];
            };
        } elif[ty == 3] {
            expr[ms] = qword[d + 24];
            limit[j = 0][j < qword[d + 32]][j += 1] {
                expr[m] = qword[ms + j * 8];
                if[node_type[m] == 5 && G_sop_cnt < 200] {
                    expr[e] = G_t + TB_STORE_OPS + G_sop_cnt * 24;
                    op set[qword[e]] = qword[d + 16];
                    op set[qword[e + 8]] = qword[m + 16];
                    op set[qword[e + 16]] = m;
                    op set[G_sop_cnt] += 1;
                };
            };
        };
    };
}

declare func[codegen_run(prog[ptr])] return[int] {
    if[G_cc == 0] {
        eval cg_setup[];
    };
    op set[G_prog] = prog;
    op set[G_obj] = qword[qword[G_a + 112]];
    eval cg_print["Generating Code...\n"];
    if[qword[qword[G_a + 16]] != 0] {
        eval zemit[5, 4];
    };
    eval use_scan[prog];
    expr[path] = qword[qword[G_a + 104]];
    if[validate_program[prog] == 0] {
        eval cg_sys3[87, path, 0, 0];
        return 0;
    };
    expr[fd] = cg_sys3[2, path, 577, 420];
    if[fd < 0] {
        eval zemit[2, 41];
        return 0;
    };
    op set[G_fd] = fd;
    op set[G_op] = G_ob;
    op set[G_bss_cnt] = 0;
    op set[G_vec_cnt] = 0;
    op set[G_mut_cnt] = 0;
    op set[G_binst_cnt] = 0;
    op set[G_null_cnt] = 0;
    op set[G_scope] = 0;
    limit[i = 0][i < G_ext_cnt][i += 1] {
        eval ws["extern "];
        eval wsl[qword[G_t + TB_EXTERNS + i * 8]];
        eval ws["\n"];
    };
    if[G_obj != 0] {
        eval ws["section .bss\n"];
    } else {
        eval ws["section .bss\n    out_fd resq 1\n    ffi_align_slot resq 1\n"];
    };
    eval bss_pass[prog];
    if[G_obj == 0 && G_vec_cnt != 0] {
        eval ws["\nsection .data\n    align 8\nvec_len_init_table:\n"];
        limit[i = 0][i < G_vec_cnt][i += 1] {
            expr[r] = G_t + TB_VEC_ROWS + i * 24;
            eval ws["    dq var_"];
            if[qword[r] != 0] {
                eval wsl[qword[r]];
                eval ws["_"];
            };
            eval wsl[qword[r + 8]];
            eval ws[" - 8, "];
            eval wi[qword[r + 16]];
            eval ws["\n"];
        };
        eval ws["    align 8\nvec_len_init_count: dq "];
        eval wi[G_vec_cnt];
        eval ws["\n"];
    };
    if[G_obj != 0] {
        eval emit_obj_globals[];
        eval ws["section .text\n"];
    } else {
        eval ws["global _start\nsection .text\n_start:\n"];
        if[G_vec_cnt != 0] {
            eval ws["    mov rcx, [vec_len_init_count]\n    lea rsi, [vec_len_init_table]\nL_vec_len_init_loop:\n    test rcx, rcx\n    jz L_vec_len_init_done\n    mov rdi, [rsi]\n    mov rax, [rsi + 8]\n    mov [rdi], rax\n    add rsi, 16\n    dec rcx\n    jmp L_vec_len_init_loop\nL_vec_len_init_done:\n"];
        };
        eval ws["    mov rdi, [rsp]\n    lea rsi, [rsp+8]\n    call main\n    mov rax, 60\n    xor rdi, rdi\n    syscall\n"];
    };
    eval text_pass[prog];
    eval emit_fail_block[G_want_bounds, "L_bounds_check_fail:\n    mov rax, 1\n    mov rdi, 2\n    lea rsi, [L_bounds_msg]\n    mov rdx, 20\n    syscall\n    mov rax, 60\n    mov rdi, 1\n    syscall\n    jmp L_bounds_after_msg\nL_bounds_msg: db 'Bounds check failed', 10\nL_bounds_after_msg:\n"];
    eval emit_fail_block[G_want_null, "L_null_deref_fail:\n    ; Null pointer dereference\n    mov rax, 1\n    mov rdi, 2\n    lea rsi, [L_null_msg]\n    mov rdx, 25\n    syscall\n    mov rax, 60\n    mov rdi, 1\n    syscall\n    jmp L_null_after_msg\nL_null_msg: db 'Null pointer dereference', 10\nL_null_after_msg:\n"];
    eval emit_fail_block[G_want_nullval, "L_null_value_fail:\n    ; Null value used in expression\n    mov rax, 1\n    mov rdi, 2\n    lea rsi, [L_null_value_msg]\n    mov rdx, 33\n    syscall\n    mov rax, 60\n    mov rdi, 1\n    syscall\n    jmp L_null_value_after_msg\nL_null_value_msg: db 'Runtime error: null value in expression', 10\nL_null_value_after_msg:\n"];
    eval emit_fail_block[G_want_neglen, "L_neg_len_fail:\n    ; Negative length in io.in\n    mov rax, 1\n    mov rdi, 2\n    lea rsi, [L_neg_len_msg]\n    mov rdx, 23\n    syscall\n    mov rax, 60\n    mov rdi, 1\n    syscall\n    jmp L_neg_len_after_msg\nL_neg_len_msg: db 'Negative length in read', 10\nL_neg_len_after_msg:\n"];
    eval out_flush[];
    eval cg_sys3[3, fd, 0, 0];
    if[G_err != 0] {
        eval cg_sys3[87, path, 0, 0];
        return 0;
    };
    return 1;
}
