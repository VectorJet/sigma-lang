// sigc/semantic.sig — the sigc semantic pass, written in Sigma.
//
// Replaces seed/semantic.sig and must behave identically: it walks the AST
// after parsing and before codegen, enforcing types, mutability, break
// scope, store-field types, pointer-escape rules and call signatures. Each
// violation is reported through zork_emit (zork_error_handlers.c), which
// reads the g_zork_* globals and sets sem_error_flag. The walk continues
// after an error, so one compilation can report several.
//
// ── Interface ───────────────────────────────────────────────────────────
//   semantic_run(AST_PROGRAM ptr) -> 1 ok / 0 errors.
//   sem_error_flag, g_zork_line/col/name1/name2/type1/type2/count1/count2/
//   node/scope: the Zork reporting globals (qwords) the C reporter, the
//   parser and codegen read or write.
//
// Type nodes (read directly by the C reporter's type printer):
//   +0 qword kind (0 PRIMITIVE, 1 UNION, 2 VEC, 3 STORE, 4 NULL, 5 FUNC)
//   +8 qword base (name C string for primitives, 0 = any; left branch;
//                  element type; return type)
//   +16 qword sub (right branch; params array for FUNC)
//   +24 qword params count (FUNC only; FUNC nodes are 32 bytes)
//
// ── Layout ──────────────────────────────────────────────────────────────
// The @asm block is the ABI shim: the exported globals, the type pool and
// tables (one BSS block reached through the sem_addrs table). build.sh keeps only sigc/semantic.exports global.

declare op[semantic_abi] = @asm {
extern char_class

global sem_error_flag
global g_zork_line
global g_zork_col
global g_zork_name1
global g_zork_name2
global g_zork_type1
global g_zork_type2
global g_zork_count1
global g_zork_count2
global g_zork_node
global g_zork_scope

section .data
align 8
sem_addrs:
    dq sem_zork                 // +0  the Zork block below
    dq type_pool                // +8
    dq sem_sym_table            // +16
    dq sem_inst_table           // +24
    dq func_sig_table           // +32
    dq store_field_type_table   // +40
    dq store_const_table        // +48
    dq char_class               // +56

section .bss
alignb 8
ffi_align_slot         resq 1   // scratch for Sigma's extern-call alignment
sem_zork:
sem_error_flag         resq 1   // +0
g_zork_line            resq 1   // +8
g_zork_col             resq 1   // +16
g_zork_name1           resq 1   // +24
g_zork_name2           resq 1   // +32
g_zork_type1           resq 1   // +40
g_zork_type2           resq 1   // +48
g_zork_count1          resq 1   // +56
g_zork_count2          resq 1   // +64
g_zork_node            resq 1   // +72
g_zork_scope           resq 1   // +80
type_pool              resb 1048576
sem_sym_table          resq 3 * 800     // [name, type, is_mutable]
sem_inst_table         resq 2 * 400     // [name, store name]
func_sig_table         resq 2 * 400     // [name, AST_FUNC_DECL]
store_field_type_table resq 3 * 200     // [store, field, type]
store_const_table      resq 2 * 200     // [store, const]

section .text
// sem_addrs_ptr() -> sem_addrs
sem_addrs_ptr:
    lea rax, [sem_addrs]
    ret
};

extern func[sem_addrs_ptr()] return[ptr];
extern func[use_decl_src(i[int])] return[void];
extern func[module_of_decl(decl[ptr])] return[ptr];
extern func[zork_emit(phase[int], kind[int], ctx[int])] return[void];

// Zork block offsets
const[int][Z_ERR] = 0;
const[int][Z_LINE] = 8;
const[int][Z_COL] = 16;
const[int][Z_N1] = 24;
const[int][Z_N2] = 32;
const[int][Z_T1] = 40;
const[int][Z_T2] = 48;
const[int][Z_C1] = 56;
const[int][Z_C2] = 64;

// AST node types
const[int][A_FUNC_DECL] = 4;
const[int][A_OP_DECL] = 5;
const[int][A_EXPR_BIND] = 6;
const[int][A_CONST_BIND] = 12;
const[int][A_IDENT] = 25;
const[int][A_MEMBER] = 26;
const[int][A_FIELD_DECL] = 30;
const[int][A_TYPE_EXPR] = 31;
const[int][A_ADDR] = 33;
const[int][A_DEREF] = 34;
const[int][A_VEC_DECL] = 35;
const[int][A_OP_SET] = 36;
const[int][A_ASSIGN] = 37;
const[int][A_UNION_TYPE] = 40;
const[int][A_STORE_INST] = 42;
const[int][A_FUNC_TYPE] = 48;

// type kinds
const[int][K_PRIM] = 0;
const[int][K_UNION] = 1;
const[int][K_VEC] = 2;
const[int][K_NULL] = 4;
const[int][K_FUNC] = 5;

// state (zero at load; semantic_run runs once per process)
expr[G_z] = 0;              // the Zork block
expr[G_pool] = 0;           // type pool bump pointer
expr[G_sym] = 0;            // tables
expr[G_inst] = 0;
expr[G_fsig] = 0;
expr[G_sft] = 0;
expr[G_sconst] = 0;
expr[G_cc] = 0;             // lexer char_class
expr[G_sym_cnt] = 0;
expr[G_glob_cnt] = 0;       // symbols that are globals (locals reset to it)
expr[G_inst_cnt] = 0;
expr[G_fsig_cnt] = 0;
expr[G_sft_cnt] = 0;
expr[G_sconst_cnt] = 0;
expr[G_ret] = 0;            // declared return type of the function in check
expr[G_store] = 0;          // store name while checking its op bodies
expr[G_loop] = 0;           // limit nesting (break validation)
expr[G_dw_store] = 0;       // dot-form write resolution (E011 names)
expr[G_dw_field] = 0;
expr[T_ANY] = 0;            // the pre-allocated primitive types
expr[T_INT] = 0;
expr[T_STR] = 0;
expr[T_BOOL] = 0;
expr[T_BYTE] = 0;
expr[T_FLOAT] = 0;
expr[T_VOID] = 0;
expr[T_NULL] = 0;

// ── reporting ───────────────────────────────────────────────────────────

declare func[emit(kind[int])] return[void] {
    eval zork_emit[1, kind, 0];
}

declare func[zset(off[int], v[int])] return[void] {
    op set[qword[G_z + off]] = v;
}

// position from the dword pair at node + off
declare func[zpos(n[ptr], off[int])] return[void] {
    expr[q] = qword[n + off];
    op set[qword[G_z + Z_LINE]] = q & 4294967295;
    op set[qword[G_z + Z_COL]] = (q >> 32) & 4294967295;
}

declare func[znopos()] return[void] {
    op set[qword[G_z + Z_LINE]] = 0;
    op set[qword[G_z + Z_COL]] = 0;
}

// ── identifiers (raw source text, delimited by a non-identifier byte) ──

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

// the identifier at raw is exactly the C string cs
declare func[ident_eq_cstr(raw[ptr], cs[ptr])] return[int] {
    mut expr[k] = 0;
    limit[][deref[cs + k] != 0][k += 1] {
        if[deref[raw + k] != deref[cs + k]] {
            return 0;
        };
    };
    if[is_ident_char[deref[raw + k]] == 0] {
        return 1;
    };
    return 0;
}

// ── the type graph ──────────────────────────────────────────────────────

declare func[type_alloc(n[int])] return[ptr] {
    expr[p] = G_pool;
    op set[G_pool] += n;
    return p;
}

declare func[new_type(kind[int], b[ptr], s[ptr])] return[ptr] {
    expr[t] = type_alloc[24];
    op set[qword[t]] = kind;
    op set[qword[t + 8]] = b;
    op set[qword[t + 16]] = s;
    return t;
}

declare func[type_init()] return[void] {
    op set[T_ANY] = new_type[K_PRIM, 0, 0];
    op set[T_INT] = new_type[K_PRIM, "int", 0];
    op set[T_STR] = new_type[K_PRIM, "str", 0];
    op set[T_BOOL] = new_type[K_PRIM, "bool", 0];
    op set[T_BYTE] = new_type[K_PRIM, "byte", 0];
    op set[T_FLOAT] = new_type[K_PRIM, "float", 0];
    op set[T_VOID] = new_type[K_PRIM, "void", 0];
    op set[T_NULL] = new_type[K_NULL, "null", 0];
}

declare func[is_any(t[ptr])] return[int] {
    if[t == 0] {
        return 0;
    };
    if[qword[t] == K_PRIM && qword[t + 8] == 0] {
        return 1;
    };
    return 0;
}

// a func type, or a union with a func branch (one level)
declare func[is_funcish(t[ptr])] return[int] {
    expr[k] = qword[t] & 4294967295;
    if[k == K_FUNC] {
        return 1;
    };
    if[k != K_UNION] {
        return 0;
    };
    if[(qword[qword[t + 8]] & 4294967295) == K_FUNC] {
        return 1;
    };
    if[(qword[qword[t + 16]] & 4294967295) == K_FUNC] {
        return 1;
    };
    return 0;
}

// types_conflict: 1 if a value of one type cannot stand for the other.
declare func[types_conflict(a[ptr], b[ptr])] return[int] {
    if[a == 0 || b == 0] {
        return 0;
    };
    if[is_any[a] || is_any[b]] {
        return 0;
    };
    expr[ka] = qword[a];
    expr[kb] = qword[b];
    if[ka == kb] {
        if[ka == K_PRIM] {
            if[ident_equal[qword[a + 8], qword[b + 8]] == 0] {
                return 1;
            };
            return 0;
        };
        if[ka == K_UNION] {
            if[types_conflict[qword[a + 8], b] == 0] {
                return 0;
            };
            if[types_conflict[qword[a + 16], b] != 0] {
                return 1;
            };
            return 0;
        };
        if[ka == K_VEC] {
            if[types_conflict[qword[a + 8], qword[b + 8]] != 0] {
                return 1;
            };
            return 0;
        };
        if[ka == K_NULL] {
            return 0;
        };
        if[ka == K_FUNC] {
            expr[n] = qword[a + 24];
            if[n != qword[b + 24]] {
                return 1;
            };
            if[types_conflict[qword[a + 8], qword[b + 8]] != 0] {
                return 1;
            };
            limit[i = 0][i < n][i += 1] {
                if[types_conflict[qword[qword[a + 16] + i * 8], qword[qword[b + 16] + i * 8]] != 0] {
                    return 1;
                };
            };
            return 0;
        };
    };
    // different kinds (or same unhandled kind)
    if[ka == K_NULL || kb == K_NULL] {
        mut expr[o] = a;
        if[ka == K_NULL] {
            op set[o] = b;
        };
        if[qword[o] != K_UNION] {
            return 1;
        };
        expr[l] = qword[o + 8];
        if[l == 0] {
            return 1;
        };
        if[qword[l] == K_NULL] {
            return 0;
        };
        expr[r] = qword[o + 16];
        if[r == 0] {
            return 1;
        };
        if[qword[r] != K_NULL] {
            return 1;
        };
        return 0;
    };
    if[ka == K_UNION] {
        if[types_conflict[qword[a + 8], b] == 0] {
            return 0;
        };
        if[types_conflict[qword[a + 16], b] != 0] {
            return 1;
        };
        return 0;
    };
    if[kb == K_UNION] {
        if[types_conflict[qword[b + 8], a] == 0] {
            return 0;
        };
        if[types_conflict[qword[b + 16], a] != 0] {
            return 1;
        };
        return 0;
    };
    return 1;
}

// a byte value may be stored into this type (int/byte, any, or a union
// with such a branch)
declare func[accepts_byte(t[ptr])] return[int] {
    if[t == 0] {
        return 0;
    };
    if[is_any[t]] {
        return 1;
    };
    expr[k] = qword[t];
    if[k == K_UNION] {
        if[accepts_byte[qword[t + 8]]] {
            return 1;
        };
        if[accepts_byte[qword[t + 16]] != 0] {
            return 1;
        };
        return 0;
    };
    if[k != K_PRIM] {
        return 0;
    };
    if[t == T_INT || t == T_BYTE] {
        return 1;
    };
    return 0;
}

// an int value may be stored into this type by truncating to byte
declare func[accepts_int_trunc(t[ptr])] return[int] {
    if[t == 0] {
        return 0;
    };
    if[is_any[t]] {
        return 1;
    };
    expr[k] = qword[t];
    if[k == K_UNION] {
        if[accepts_int_trunc[qword[t + 8]]] {
            return 1;
        };
        if[accepts_int_trunc[qword[t + 16]] != 0] {
            return 1;
        };
        return 0;
    };
    if[k != K_PRIM] {
        return 0;
    };
    if[t == T_BYTE] {
        return 1;
    };
    return 0;
}

declare func[type_from_str(s[ptr])] return[ptr] {
    if[ident_eq_cstr[s, "int"]] {
        return T_INT;
    };
    if[ident_eq_cstr[s, "str"]] {
        return T_STR;
    };
    if[ident_eq_cstr[s, "bool"]] {
        return T_BOOL;
    };
    if[ident_eq_cstr[s, "byte"]] {
        return T_BYTE;
    };
    if[ident_eq_cstr[s, "float"]] {
        return T_FLOAT;
    };
    if[ident_eq_cstr[s, "void"]] {
        return T_VOID;
    };
    if[ident_eq_cstr[s, "null"]] {
        return T_NULL;
    };
    // vec (bare), ptr (opaque) and unknown names are permissive
    return T_ANY;
}

// a FUNC type node from a return type and count param types read from the
// AST array params (elements at stride 8; via_param: each element is an
// AST_PARAM whose type node is at +24)
declare func[func_type(ret[ptr], params[ptr], count[int], via_param[int])] return[ptr] {
    expr[arr] = type_alloc[count * 8];
    limit[i = 0][i < count][i += 1] {
        mut expr[tn] = qword[params + i * 8];
        if[via_param != 0] {
            op set[tn] = qword[tn + 24];
        };
        op set[qword[arr + i * 8]] = type_from_type_expr[tn];
    };
    expr[f] = type_alloc[32];
    op set[qword[f]] = K_FUNC;
    op set[qword[f + 8]] = ret;
    op set[qword[f + 16]] = arr;
    op set[qword[f + 24]] = count;
    return f;
}

declare func[type_from_type_expr(tn[ptr])] return[ptr] {
    if[tn == 0] {
        return T_ANY;
    };
    expr[ty] = qword[tn] & 4294967295;
    if[ty == A_TYPE_EXPR] {
        expr[b] = qword[tn + 8];
        if[b == 0] {
            return T_ANY;
        };
        if[ident_eq_cstr[b, "vec"]] {
            mut expr[inner] = T_ANY;
            if[qword[tn + 16] != 0] {
                op set[inner] = type_from_type_expr[qword[tn + 16]];
            };
            return new_type[K_VEC, inner, 0];
        };
        return type_from_str[b];
    };
    if[ty == A_UNION_TYPE] {
        expr[l] = type_from_type_expr[qword[tn + 8]];
        expr[r] = type_from_type_expr[qword[tn + 16]];
        return new_type[K_UNION, l, r];
    };
    if[ty == A_FUNC_TYPE] {
        expr[ret] = type_from_type_expr[qword[tn + 8]];
        return func_type[ret, qword[tn + 16], qword[tn + 24], 0];
    };
    return T_ANY;
}

declare func[func_type_from_decl(fd[ptr])] return[ptr] {
    expr[ret] = type_from_type_expr[qword[fd + 40]];
    return func_type[ret, qword[fd + 24], qword[fd + 32], 1];
}

// an AST type node that is func[...] or a union with a func branch
declare func[type_node_is_func(tn[ptr])] return[int] {
    if[tn == 0] {
        return 0;
    };
    expr[ty] = qword[tn] & 4294967295;
    if[ty == A_FUNC_TYPE] {
        return 1;
    };
    if[ty != A_UNION_TYPE] {
        return 0;
    };
    if[type_node_is_func[qword[tn + 8]]] {
        return 1;
    };
    return type_node_is_func[qword[tn + 16]];
}

// ── symbols ─────────────────────────────────────────────────────────────

declare func[sym_add(name[ptr], t[ptr], mutable[int])] return[void] {
    if[G_sym_cnt >= 800] {
        return;
    };
    expr[e] = G_sym + G_sym_cnt * 24;
    op set[qword[e]] = name;
    op set[qword[e + 8]] = t;
    op set[qword[e + 16]] = mutable;
    op set[G_sym_cnt] += 1;
}

// most recent first, so inner declarations shadow outer ones
declare func[sym_find(name[ptr])] return[int] {
    limit[i = G_sym_cnt - 1][i >= 0][i -= 1] {
        if[ident_equal[name, qword[G_sym + i * 24]]] {
            return i;
        };
    };
    return 0 - 1;
}

declare func[sym_type(name[ptr])] return[ptr] {
    expr[i] = sym_find[name];
    if[i < 0] {
        return T_ANY;
    };
    return qword[G_sym + i * 24 + 8];
}

declare func[sym_mut(name[ptr])] return[int] {
    expr[i] = sym_find[name];
    if[i < 0] {
        return 0 - 1;
    };
    return qword[G_sym + i * 24 + 16];
}

declare func[is_local(name[ptr])] return[int] {
    expr[i] = sym_find[name];
    if[i >= 0 && i >= G_glob_cnt] {
        return 1;
    };
    return 0;
}

declare func[inst_add(name[ptr], sn[ptr])] return[void] {
    if[G_inst_cnt >= 400] {
        return;
    };
    op set[qword[G_inst + G_inst_cnt * 16]] = name;
    op set[qword[G_inst + G_inst_cnt * 16 + 8]] = sn;
    op set[G_inst_cnt] += 1;
}

// the store a local was instantiated from (expr[p] = reg[...]), or 0
declare func[inst_lookup(name[ptr])] return[ptr] {
    limit[i = 0][i < G_inst_cnt][i += 1] {
        if[ident_equal[qword[G_inst + i * 16], name]] {
            return qword[G_inst + i * 16 + 8];
        };
    };
    return 0;
}

declare func[func_find(name[ptr])] return[ptr] {
    limit[i = 0][i < G_fsig_cnt][i += 1] {
        if[ident_equal[name, qword[G_fsig + i * 16]]] {
            return qword[G_fsig + i * 16 + 8];
        };
    };
    return 0;
}

declare func[store_field_type(sn[ptr], field[ptr])] return[ptr] {
    limit[i = 0][i < G_sft_cnt][i += 1] {
        expr[e] = G_sft + i * 24;
        if[ident_equal[qword[e], sn]] {
            if[ident_equal[qword[e + 8], field]] {
                return qword[e + 16];
            };
        };
    };
    return 0;
}

declare func[store_field_is_const(sn[ptr], name[ptr])] return[int] {
    limit[i = 0][i < G_sconst_cnt][i += 1] {
        expr[e] = G_sconst + i * 16;
        if[ident_equal[qword[e], sn]] {
            if[ident_equal[qword[e + 8], name]] {
                return 1;
            };
        };
    };
    return 0;
}

// register the params of a func/op decl (params at +24, count at +32) as
// immutable symbols, and store-typed params as store instances
declare func[register_params(d[ptr])] return[void] {
    expr[params] = qword[d + 24];
    if[params == 0] {
        return;
    };
    limit[i = 0][i < qword[d + 32]][i += 1] {
        expr[p] = qword[params + i * 8];
        if[p != 0] {
            eval sym_add[qword[p + 16], type_from_type_expr[qword[p + 24]], 0];
            expr[tn] = qword[p + 24];
            if[tn != 0] {
                if[(qword[tn] & 4294967295) == A_TYPE_EXPR] {
                    if[type_node_is_func[tn] == 0] {
                        eval inst_add[qword[p + 16], qword[tn + 8]];
                    };
                };
            };
        };
    };
}

// ── pointer escape ──────────────────────────────────────────────────────

// the name of the local x when n is addr[x], else 0
declare func[addr_local_name(n[ptr])] return[ptr] {
    if[n == 0] {
        return 0;
    };
    if[(qword[n] & 4294967295) != A_ADDR] {
        return 0;
    };
    expr[t] = qword[n + 16];
    if[t == 0] {
        return 0;
    };
    if[(qword[t] & 4294967295) != A_IDENT] {
        return 0;
    };
    if[is_local[qword[t + 16]] == 0] {
        return 0;
    };
    return qword[t + 16];
}

declare func[check_addr_escape(n[ptr])] return[void] {
    expr[name] = addr_local_name[n];
    if[name != 0] {
        eval znopos[];
        eval zset[Z_N1, name];
        eval emit[12];
    };
}

// op set[target] = addr[local]: a global target is S013, a deref target S014
declare func[check_addr_store_global(v[ptr], tg[ptr])] return[void] {
    expr[local] = addr_local_name[v];
    if[local == 0 || tg == 0] {
        return;
    };
    expr[ty] = qword[tg] & 4294967295;
    mut expr[g] = 0;
    if[ty == A_IDENT] {
        if[is_local[qword[tg + 16]]] {
            return;
        };
        op set[g] = qword[tg + 16];
    } elif[ty == A_MEMBER] {
        expr[b] = qword[tg + 8];
        if[b == 0] {
            return;
        };
        expr[bt] = qword[b] & 4294967295;
        if[bt != A_DEREF] {
            if[bt != A_IDENT] {
                return;
            };
            if[sym_find[qword[b + 16]] >= 0] {
                return;
            };
            op set[g] = qword[b + 16];
        };
    } elif[ty != A_DEREF] {
        return;
    };
    eval znopos[];
    eval zset[Z_N1, local];
    if[g == 0] {
        eval emit[14];
    } else {
        eval zset[Z_N2, g];
        eval emit[13];
    };
}

declare func[check_eval_args_escape(args[ptr], n[int], fname[ptr])] return[void] {
    limit[i = 0][i < n][i += 1] {
        expr[name] = addr_local_name[qword[args + i * 8]];
        if[name != 0] {
            eval znopos[];
            eval zset[Z_N1, name];
            eval zset[Z_N2, fname];
            eval emit[15];
        };
    };
}

// ── calls ───────────────────────────────────────────────────────────────

// a call through func type ft: E008 on a count mismatch, E007 on the first
// mismatched argument
declare func[check_func_call(name[ptr], ft[ptr], args[ptr], n[int])] return[void] {
    expr[pc] = qword[ft + 24];
    if[pc != n] {
        eval znopos[];
        eval zset[Z_N1, name];
        eval zset[Z_C1, pc];
        eval zset[Z_C2, n];
        eval emit[8];
        return;
    };
    limit[i = 0][i < n][i += 1] {
        expr[pt] = qword[qword[ft + 16] + i * 8];
        if[is_any[pt] == 0] {
            expr[at] = check_expr[qword[args + i * 8]];
            if[is_any[at] == 0] {
                if[types_conflict[pt, at]] {
                    eval znopos[];
                    eval zset[Z_N1, name];
                    eval zset[Z_C1, i + 1];
                    eval zset[Z_T1, pt];
                    eval zset[Z_T2, at];
                    eval emit[7];
                    return;
                };
            };
        };
    };
}

declare func[check_expr_list(arr[ptr], n[int])] return[void] {
    if[arr == 0] {
        return;
    };
    limit[i = 0][i < n][i += 1] {
        eval check_expr[qword[arr + i * 8]];
    };
}

// ── store fields and op-set targets ─────────────────────────────────────

// bracket-form member read lst[i] (store-field-first base resolution): a
// vec base yields its element type, any other base its own type
declare func[member_read_type(m[ptr])] return[ptr] {
    if[((qword[m] >> 32) & 4294967295) != 0] {
        return T_ANY;
    };
    expr[b] = qword[m + 8];
    if[b == 0] {
        return T_ANY;
    };
    if[(qword[b] & 4294967295) != A_IDENT] {
        return T_ANY;
    };
    expr[name] = qword[b + 16];
    mut expr[t] = 0;
    if[G_store != 0] {
        op set[t] = store_field_type[G_store, name];
    };
    if[t == 0] {
        op set[t] = sym_type[name];
    };
    if[t == 0] {
        return 0;
    };
    if[qword[t] != K_VEC] {
        return t;
    };
    return qword[t + 8];
}

// the declared field type of a dot-form target p.f / p.a.b.f whose base is
// a store instance, or 0; records the store and field for E011 reports
declare func[dot_write_field_type(top[ptr])] return[ptr] {
    mut expr[r] = top;
    mut expr[d] = qword[top + 8];
    limit[][(qword[d] & 4294967295) == A_MEMBER][] {
        if[((qword[d] >> 32) & 4294967295) != 1] {
            return 0;
        };
        op set[r] = d;
        op set[d] = qword[d + 8];
    };
    if[(qword[d] & 4294967295) != A_IDENT] {
        return 0;
    };
    mut expr[s] = inst_lookup[qword[d + 16]];
    if[s == 0] {
        return 0;
    };
    if[r != top] {
        // nested: the func field's store is named by the level below
        op set[s] = qword[qword[top + 8] + 16];
    };
    op set[G_dw_store] = s;
    op set[G_dw_field] = qword[top + 16];
    return store_field_type[s, qword[top + 16]];
}

declare func[op_set_target_type(n[ptr])] return[ptr] {
    expr[tg] = qword[n + 16];
    if[tg == 0] {
        return T_ANY;
    };
    expr[ty] = qword[tg] & 4294967295;
    if[ty == A_IDENT] {
        expr[name] = qword[tg + 16];
        if[G_store != 0] {
            expr[ft] = store_field_type[G_store, name];
            if[ft != 0] {
                return ft;
            };
        };
        return sym_type[name];
    };
    if[ty == A_MEMBER] {
        if[((qword[tg] >> 32) & 4294967295) == 1] {
            expr[ft] = dot_write_field_type[tg];
            if[ft != 0] {
                if[is_funcish[ft]] {
                    return ft;
                };
            };
        };
        return member_read_type[tg];
    };
    return T_ANY;
}

// compound op set (+= -= &= |= ^= <<= >>=): target and value numeric (int
// or byte). Returns 1 if E004 was reported.
declare func[compound_check(n[ptr], vt[ptr])] return[int] {
    expr[opt] = (qword[n] >> 32) & 4294967295;
    if[opt < 106 || opt > 110] {
        if[opt != 83 && opt != 84] {
            return 0;
        };
    };
    expr[tt] = op_set_target_type[n];
    mut expr[bad] = 0;
    if[tt != T_BYTE] {
        if[types_conflict[tt, T_INT]] {
            op set[bad] = tt;
        };
    };
    if[bad == 0] {
        if[vt == T_BYTE] {
            return 0;
        };
        if[types_conflict[vt, T_INT] == 0] {
            return 0;
        };
        op set[bad] = vt;
    };
    eval zset[Z_T1, bad];
    eval zset[Z_T2, T_INT];
    eval zpos[n, 32];
    eval emit[4];
    return 1;
}

// value of type vt into a field of type ft: 1 if that is E011 (byte fields
// take int values by truncation, int fields take byte values)
declare func[field_value_conflict(ft[ptr], vt[ptr])] return[int] {
    mut expr[byteish] = 0;
    if[ft == T_BYTE] {
        op set[byteish] = 1;
    } elif[accepts_int_trunc[ft]] {
        if[vt == T_INT] {
            op set[byteish] = 1;
        };
    };
    if[byteish != 0] {
        if[vt == T_BYTE] {
            return 0;
        };
        if[types_conflict[vt, T_INT] != 0] {
            return 1;
        };
        return 0;
    };
    if[accepts_byte[ft]] {
        if[vt == T_BYTE] {
            return 0;
        };
    };
    if[types_conflict[ft, vt] != 0] {
        return 1;
    };
    return 0;
}

// plain op set[x] = v in a store op body (E011)
declare func[check_store_field_assign(n[ptr], vt[ptr])] return[void] {
    op set[G_dw_store] = 0;
    op set[G_dw_field] = 0;
    expr[tt] = op_set_target_type[n];
    if[tt == T_ANY] {
        return;
    };
    if[field_value_conflict[tt, vt] == 0] {
        return;
    };
    mut expr[s] = G_dw_store;
    if[s == 0] {
        op set[s] = G_store;
    };
    eval zset[Z_N1, s];
    if[G_dw_field != 0] {
        eval zset[Z_N2, G_dw_field];
    } else {
        expr[tg] = qword[n + 16];
        mut expr[name] = 0;
        if[tg != 0] {
            expr[ty] = qword[tg] & 4294967295;
            if[ty == A_IDENT] {
                op set[name] = qword[tg + 16];
            } elif[ty == A_MEMBER] {
                expr[b] = qword[tg + 8];
                if[b != 0] {
                    if[(qword[b] & 4294967295) == A_IDENT] {
                        op set[name] = qword[b + 16];
                    };
                };
            };
        };
        eval zset[Z_N2, name];
    };
    eval zpos[n, 32];
    eval zset[Z_T1, tt];
    eval zset[Z_T2, vt];
    eval emit[11];
}

// store-instance field initializers point[x = 1, y += 2]
declare func[check_store_instance(n[ptr])] return[ptr] {
    expr[sname] = qword[n + 8];
    limit[i = 0][i < qword[n + 24]][i += 1] {
        expr[f] = qword[qword[n + 16] + i * 8];
        if[f != 0 && (qword[f] & 4294967295) == A_ASSIGN] {
            expr[vt] = check_expr[qword[f + 24]];
            expr[ft] = store_field_type[sname, qword[f + 16]];
            if[ft != 0] {
                if[((qword[f] >> 32) & 4294967295) == 76] {
                    if[field_value_conflict[ft, vt]] {
                        eval zset[Z_N1, sname];
                        eval zset[Z_N2, qword[f + 16]];
                        eval zset[Z_T1, ft];
                        eval zset[Z_T2, vt];
                        eval zpos[n, 32];
                        eval emit[11];
                    };
                } else {
                    mut expr[bad] = 0;
                    if[ft != T_BYTE] {
                        if[types_conflict[ft, T_INT]] {
                            op set[bad] = ft;
                        };
                    };
                    if[bad == 0 && vt != T_BYTE] {
                        if[types_conflict[vt, T_INT]] {
                            op set[bad] = vt;
                        };
                    };
                    if[bad != 0] {
                        eval zset[Z_T1, bad];
                        eval zset[Z_T2, T_INT];
                        eval zpos[n, 32];
                        eval emit[4];
                    };
                };
            };
        };
    };
    return T_ANY;
}

// ── expressions ─────────────────────────────────────────────────────────

// the call wrapper n has an inner dot-form base a (p.cb / p.x.cb): when the
// base instance's field is func-typed, check the call; returns the result
// type, or 0 to fall back to the function-pointer path
declare func[check_inst_dot_call(n[ptr], a[ptr])] return[ptr] {
    if[((qword[a] >> 32) & 4294967295) != 1] {
        return 0;
    };
    expr[c] = qword[a + 8];
    expr[cty] = qword[c] & 4294967295;
    mut expr[fstore] = 0;
    mut expr[s] = 0;
    if[cty == A_IDENT] {
        op set[s] = inst_lookup[qword[c + 16]];
        op set[fstore] = s;
    } elif[cty == A_MEMBER] {
        mut expr[d] = qword[c + 8];
        limit[][(qword[d] & 4294967295) == A_MEMBER][] {
            if[((qword[d] >> 32) & 4294967295) != 1] {
                return 0;
            };
            op set[d] = qword[d + 8];
        };
        if[(qword[d] & 4294967295) != A_IDENT] {
            return 0;
        };
        op set[fstore] = qword[c + 16];
        op set[s] = inst_lookup[qword[d + 16]];
    } else {
        return 0;
    };
    if[s == 0] {
        return 0;
    };
    expr[ft] = store_field_type[fstore, qword[a + 16]];
    if[ft == 0] {
        return 0;
    };
    mut expr[f] = 0;
    expr[k] = qword[ft] & 4294967295;
    if[k == K_FUNC] {
        op set[f] = ft;
    } else {
        // a plain read (dot node, flag 1) or a vec field stays permissive;
        // calling another kind is E038 unless a union branch is callable
        if[((qword[n] >> 32) & 4294967295) != 0] {
            return 0;
        };
        if[k == K_VEC] {
            return 0;
        };
        mut expr[e038] = 1;
        if[k == K_UNION] {
            expr[l] = qword[ft + 8];
            expr[r] = qword[ft + 16];
            if[(qword[l] & 4294967295) == K_FUNC] {
                op set[f] = l;
            } elif[(qword[r] & 4294967295) == K_FUNC] {
                op set[f] = r;
            } elif[(qword[l] & 4294967295) == K_VEC || (qword[r] & 4294967295) == K_VEC] {
                op set[e038] = 0;
            };
        };
        if[f == 0] {
            if[e038 != 0] {
                eval zset[Z_T1, ft];
                eval emit[38];
            };
            return 0;
        };
    };
    eval check_func_call[qword[c + 16], f, qword[n + 16], qword[n + 24]];
    return qword[f + 8];
}

// a call through a function pointer variable (base identifier of func
// type); returns the result type, or ANY when the base is not one
declare func[check_func_var_call(n[ptr])] return[ptr] {
    expr[b] = qword[n + 8];
    if[b == 0] {
        return T_ANY;
    };
    if[(qword[b] & 4294967295) != A_IDENT] {
        return T_ANY;
    };
    expr[st] = sym_type[qword[b + 16]];
    if[st == 0] {
        return T_ANY;
    };
    if[qword[st] != K_FUNC] {
        return T_ANY;
    };
    eval check_func_call[qword[b + 16], st, qword[n + 16], qword[n + 24]];
    return qword[st + 8];
}

declare func[check_member(n[ptr])] return[ptr] {
    eval check_expr_list[qword[n + 16], qword[n + 24]];
    expr[b] = qword[n + 8];
    if[G_store != 0] {
        // store op bodies: vec reads resolve element types; dot-form and
        // func-param calls go through the call checks
        if[b != 0] {
            expr[bty] = qword[b] & 4294967295;
            if[bty == A_MEMBER] {
                if[((qword[b] >> 32) & 4294967295) == 1] {
                    expr[r] = check_inst_dot_call[n, b];
                    if[r != 0] {
                        return r;
                    };
                    return check_func_var_call[n];
                };
            } elif[bty == A_IDENT] {
                if[qword[sym_type[qword[b + 16]]] == K_FUNC] {
                    return check_func_var_call[n];
                };
            };
        };
        return member_read_type[n];
    };
    if[b != 0 && (qword[b] & 4294967295) == A_MEMBER] {
        if[((qword[b] >> 32) & 4294967295) != 0] {
            expr[r] = check_inst_dot_call[n, b];
            if[r != 0] {
                return r;
            };
        } else {
            // store[field][args] through a func-typed store field
            expr[ib] = qword[b + 8];
            if[(qword[ib] & 4294967295) == A_IDENT && qword[b + 24] == 1] {
                expr[fnode] = qword[qword[b + 16]];
                if[(qword[fnode] & 4294967295) == A_IDENT] {
                    expr[ft] = store_field_type[qword[ib + 16], qword[fnode + 16]];
                    if[ft != 0] {
                        if[(qword[ft] & 4294967295) == K_FUNC] {
                            eval check_func_call[qword[ib + 16], ft, qword[n + 16], qword[n + 24]];
                            return qword[ft + 8];
                        };
                    };
                };
            };
        };
    };
    return check_func_var_call[n];
}

declare func[is_int_op(opt[int])] return[int] {
    if[opt == 86 || opt == 87 || opt == 75 || opt == 103 || opt == 104] {
        return 1;
    };
    return 0;
}

declare func[check_binary(n[ptr])] return[ptr] {
    expr[lt] = check_expr[qword[n + 8]];
    expr[rt] = check_expr[qword[n + 16]];
    expr[opt] = (qword[n] >> 32) & 4294967295;
    if[is_int_op[opt]] {
        // bitwise and shift operands must both be int
        mut expr[bad] = 0;
        if[types_conflict[lt, T_INT]] {
            op set[bad] = lt;
        } elif[types_conflict[rt, T_INT]] {
            op set[bad] = rt;
        };
        if[bad != 0] {
            eval zset[Z_T1, bad];
            eval zset[Z_T2, T_INT];
            eval zpos[n, 24];
            eval emit[4];
        };
    } elif[types_conflict[lt, rt]] {
        eval zset[Z_T1, lt];
        eval zset[Z_T2, rt];
        eval zpos[n, 24];
        eval emit[4];
    };
    // comparisons and logic give bool, bitwise int, arithmetic the left
    // type (any if either side is any)
    if[opt >= 77 && opt <= 82] {
        return T_BOOL;
    };
    if[opt == 88 || opt == 89] {
        return T_BOOL;
    };
    if[is_int_op[opt]] {
        return T_INT;
    };
    if[is_any[lt] || is_any[rt]] {
        return T_ANY;
    };
    return lt;
}

// limit init/step and other assignment expressions; the bitwise compound
// forms need an int target and value (E004)
declare func[check_assign(n[ptr])] return[ptr] {
    expr[vt] = check_expr[qword[n + 24]];
    expr[opt] = (qword[n] >> 32) & 4294967295;
    if[opt < 106 || opt > 110] {
        return opt;
    };
    expr[tt] = sym_type[qword[n + 16]];
    mut expr[bad] = 0;
    if[types_conflict[tt, T_INT]] {
        op set[bad] = tt;
    } elif[types_conflict[vt, T_INT]] {
        op set[bad] = vt;
    } else {
        return 0;
    };
    eval zset[Z_T1, bad];
    eval zset[Z_T2, T_INT];
    eval zpos[n, 32];
    eval emit[4];
    return 0;
}

declare func[check_expr(n[ptr])] return[ptr] {
    if[n == 0] {
        return T_ANY;
    };
    expr[ty] = qword[n] & 4294967295;
    if[ty == 22] {
        return T_INT;
    };
    if[ty == 24] {
        return T_BOOL;
    };
    if[ty == 23] {
        return T_STR;
    };
    if[ty == 41] {
        return T_NULL;
    };
    if[ty == A_IDENT] {
        // in store op bodies a bare name may be a store field
        if[G_store != 0] {
            expr[ft] = store_field_type[G_store, qword[n + 16]];
            if[ft != 0] {
                return ft;
            };
        };
        return sym_type[qword[n + 16]];
    };
    if[ty == 20] {
        return check_binary[n];
    };
    if[ty == 21] {
        expr[t] = check_expr[qword[n + 16]];
        if[((qword[n] >> 32) & 4294967295) == 105] {
            // ~ needs an int operand
            if[types_conflict[t, T_INT]] {
                eval zset[Z_T1, t];
                eval zset[Z_T2, T_INT];
                eval zpos[n, 24];
                eval emit[4];
                return T_INT;
            };
        };
        return t;
    };
    if[ty == A_MEMBER] {
        return check_member[n];
    };
    if[ty == A_ASSIGN] {
        return check_assign[n];
    };
    if[ty == A_DEREF] {
        eval check_expr[qword[n + 16]];
        if[((qword[n] >> 32) & 4294967295) == 1] {
            return T_INT;
        };
        return T_ANY;
    };
    if[ty == A_ADDR] {
        // addr[func] is a function pointer of that signature
        expr[t] = qword[n + 16];
        if[t != 0 && (qword[t] & 4294967295) == A_IDENT] {
            expr[fd] = func_find[qword[t + 16]];
            if[fd != 0] {
                return func_type_from_decl[fd];
            };
        };
        eval check_expr[t];
        return T_ANY;
    };
    if[ty == A_STORE_INST] {
        return check_store_instance[n];
    };
    return T_ANY;
}

// ── statements ──────────────────────────────────────────────────────────

// expr[type][name] = v: the declared type (S037 when it rejects the
// initializer's type), or 0 for an untyped bind
declare func[check_typed_bind(n[ptr], inferred[ptr])] return[ptr] {
    if[qword[n + 32] == 0] {
        return 0;
    };
    expr[d] = type_from_type_expr[qword[n + 32]];
    if[types_conflict[d, inferred]] {
        eval znopos[];
        eval zset[Z_T1, d];
        eval zset[Z_T2, inferred];
        eval emit[37];
    };
    return d;
}

declare func[register_const(n[ptr])] return[void] {
    mut expr[d] = type_from_type_expr[qword[n + 16]];
    expr[vt] = check_expr[qword[n + 32]];
    if[types_conflict[d, vt]] {
        eval znopos[];
        eval zset[Z_T1, d];
        eval zset[Z_T2, vt];
        eval emit[5];
    };
    if[d == 0] {
        op set[d] = check_expr[qword[n + 32]];
    };
    eval sym_add[qword[n + 24], d, 0];
}

declare func[register_vec(n[ptr])] return[void] {
    expr[et] = type_from_str[qword[n + 16]];
    eval sym_add[qword[n + 24], new_type[K_VEC, et, 0], 1];
}

declare func[register_global(n[ptr])] return[void] {
    expr[inferred] = check_expr[qword[n + 24]];
    mut expr[t] = check_typed_bind[n, inferred];
    if[t == 0] {
        op set[t] = inferred;
    };
    eval sym_add[qword[n + 16], t, 1];
}

declare func[check_block(body[ptr], n[int])] return[void] {
    if[body == 0] {
        return;
    };
    limit[i = 0][i < n][i += 1] {
        eval check_stmt[qword[body + i * 8]];
    };
}

// a nested block keeps the function's return type
declare func[check_nested(body[ptr], n[int])] return[void] {
    expr[saved] = G_ret;
    eval check_block[body, n];
    op set[G_ret] = saved;
}

declare func[check_op_set(n[ptr])] return[void] {
    expr[vt] = check_expr[qword[n + 24]];
    if[compound_check[n, vt]] {
        return;
    };
    eval check_addr_store_global[qword[n + 24], qword[n + 16]];
    expr[tg] = qword[n + 16];
    if[tg == 0] {
        return;
    };
    expr[ty] = qword[tg] & 4294967295;
    if[ty == A_MEMBER] {
        // store[field] = v
        expr[b] = qword[tg + 8];
        if[b != 0 && (qword[b] & 4294967295) == A_IDENT && qword[tg + 24] == 1] {
            expr[a] = qword[qword[tg + 16]];
            if[a != 0 && (qword[a] & 4294967295) == A_IDENT] {
                expr[ft] = store_field_type[qword[b + 16], qword[a + 16]];
                if[ft != 0] {
                    if[store_field_is_const[qword[b + 16], qword[a + 16]]] {
                        eval zset[Z_N1, qword[b + 16]];
                        eval zpos[n, 32];
                        eval emit[9];
                        return;
                    };
                    if[types_conflict[ft, vt]] {
                        eval zpos[n, 32];
                        eval zset[Z_N1, qword[b + 16]];
                        eval zset[Z_N2, qword[a + 16]];
                        eval zset[Z_T1, ft];
                        eval zset[Z_T2, vt];
                        eval emit[11];
                    };
                    return;
                };
            };
        };
    };
    if[ty == A_IDENT] {
        // immutable bindings
        if[sym_mut[qword[tg + 16]] == 0] {
            eval zset[Z_N1, qword[tg + 16]];
            eval zpos[n, 32];
            eval emit[9];
        };
        return;
    };
    if[ty == A_MEMBER && ((qword[tg] >> 32) & 4294967295) == 1] {
        // dot-form write to a func-typed store field (E011)
        expr[ft] = dot_write_field_type[tg];
        if[ft != 0] {
            if[is_funcish[ft]] {
                if[types_conflict[ft, vt]] {
                    eval zpos[n, 32];
                    eval zset[Z_N1, G_dw_store];
                    eval zset[Z_N2, G_dw_field];
                    eval zset[Z_T1, ft];
                    eval zset[Z_T2, vt];
                    eval emit[11];
                    return;
                };
            };
        };
    };
    eval check_expr[tg];
}

declare func[check_eval(n[ptr])] return[void] {
    expr[args] = qword[n + 32];
    expr[ac] = qword[n + 40];
    expr[name] = qword[n + 24];
    eval check_expr_list[args, ac];
    eval check_eval_args_escape[args, ac, name];
    if[qword[n + 16] != 0] {
        return;
    };
    expr[fd] = func_find[name];
    if[fd == 0] {
        // maybe a call through a function pointer variable
        expr[st] = sym_type[name];
        if[st != 0] {
            if[qword[st] == K_FUNC] {
                eval check_func_call[name, st, args, ac];
            };
        };
        return;
    };
    expr[pc] = qword[fd + 32];
    mut expr[count_ok] = 0;
    if[qword[fd + 72] == 1] {
        // extern C functions may be variadic: at least the declared params
        if[ac >= pc] {
            op set[count_ok] = 1;
        };
    } elif[pc == ac] {
        op set[count_ok] = 1;
    };
    if[count_ok == 0] {
        eval znopos[];
        eval zset[Z_N1, name];
        eval zset[Z_C1, pc];
        eval zset[Z_C2, ac];
        eval emit[8];
        return;
    };
    expr[params] = qword[fd + 24];
    limit[i = 0][i < pc][i += 1] {
        expr[p] = qword[params + i * 8];
        if[p != 0] {
            expr[pt] = type_from_type_expr[qword[p + 24]];
            if[is_any[pt] == 0] {
                expr[at] = check_expr[qword[qword[n + 32] + i * 8]];
                if[is_any[at] == 0] {
                    if[types_conflict[pt, at]] {
                        eval znopos[];
                        eval zset[Z_N1, name];
                        eval zset[Z_C1, i + 1];
                        eval zset[Z_T1, pt];
                        eval zset[Z_T2, at];
                        eval emit[7];
                    };
                };
            };
        };
    };
}

// return v (implicit = 1 for the trailing-expression form)
declare func[check_return(n[ptr], implicit[int])] return[void] {
    expr[v] = qword[n + 8];
    if[v == 0 && implicit == 0] {
        return;
    };
    expr[t] = check_expr[v];
    eval check_addr_escape[v];
    if[types_conflict[G_ret, t]] {
        eval znopos[];
        eval zset[Z_T1, G_ret];
        eval zset[Z_T2, t];
        eval zset[Z_C1, implicit];
        eval emit[6];
    };
}

declare func[check_match(n[ptr])] return[void] {
    expr[dt] = check_expr[qword[n + 16]];
    // literal values seen so far, for the duplicate-value warning
    expr[seen] = type_alloc[1600];
    mut expr[nseen] = 0;
    expr[cases] = qword[n + 24];
    limit[ci = 0][ci < qword[n + 32]][ci += 1] {
        expr[cs] = qword[cases + ci * 8];
        expr[vals] = qword[cs + 16];
        limit[vi = 0][vi < qword[cs + 24]][vi += 1] {
            expr[v] = qword[vals + vi * 8];
            mut expr[bad] = 0;
            if[(qword[v] & 4294967295) == 47] {
                // range [a..b]: both ends
                if[types_conflict[dt, check_expr[qword[v + 8]]]] {
                    op set[bad] = 1;
                } elif[types_conflict[dt, check_expr[qword[v + 16]]]] {
                    op set[bad] = 1;
                };
            } elif[types_conflict[dt, check_expr[v]]] {
                op set[bad] = 1;
            };
            if[bad != 0] {
                eval zpos[n, 56];
                eval emit[4];
            } else {
                expr[vty] = qword[v] & 4294967295;
                if[vty == 22 || vty == 23] {
                    expr[raw] = qword[v + 16];
                    mut expr[dup] = 0;
                    limit[k = 0][k < nseen][k += 1] {
                        if[qword[seen + k * 8] == raw] {
                            op set[dup] = 1;
                            break;
                        };
                    };
                    if[dup != 0] {
                        eval zork_emit[5, 3, 0];
                    } elif[nseen < 190] {
                        op set[qword[seen + nseen * 8]] = raw;
                        op set[nseen] += 1;
                    };
                };
            };
        };
        if[qword[cs + 48] != 0] {
            expr[saved] = G_ret;
            eval check_expr[qword[cs + 48]];
            op set[G_ret] = saved;
        };
        eval check_nested[qword[cs + 32], qword[cs + 40]];
    };
    if[qword[n + 32] == 0 && qword[n + 40] == 0] {
        eval znopos[];
        eval emit[16];
    };
    if[qword[n + 40] != 0] {
        eval check_nested[qword[n + 40], qword[n + 48]];
    };
}

declare func[check_stmt(n[ptr])] return[void] {
    if[n == 0] {
        return;
    };
    expr[ty] = qword[n] & 4294967295;
    if[ty == A_EXPR_BIND] {
        expr[inferred] = check_expr[qword[n + 24]];
        // expr[p] = reg[...] records p as an instance of store reg
        expr[e] = qword[n + 24];
        if[e != 0 && (qword[e] & 4294967295) == A_STORE_INST] {
            eval inst_add[qword[n + 16], qword[e + 8]];
        };
        mut expr[t] = check_typed_bind[n, inferred];
        if[t == 0] {
            op set[t] = inferred;
        };
        eval sym_add[qword[n + 16], t, (qword[n] >> 32) & 4294967295];
    } elif[ty == A_CONST_BIND] {
        eval register_const[n];
    } elif[ty == A_VEC_DECL] {
        eval register_vec[n];
    } elif[ty == A_OP_SET] {
        eval check_op_set[n];
    } elif[ty == 9] {
        // limit[init][cond][step]: an assign init declares a mutable var
        expr[init] = qword[n + 16];
        if[init != 0] {
            if[(qword[init] & 4294967295) == A_ASSIGN] {
                eval sym_add[qword[init + 16], check_expr[qword[init + 24]], 1];
            } else {
                eval check_expr[init];
            };
        };
        eval check_expr[qword[n + 40]];
        eval check_expr[qword[n + 48]];
        op set[G_loop] += 1;
        eval check_nested[qword[n + 24], qword[n + 32]];
        op set[G_loop] -= 1;
    } elif[ty == 11] {
        eval check_expr[qword[n + 16]];
        eval check_nested[qword[n + 24], qword[n + 32]];
    } elif[ty == 10] {
        eval check_nested[qword[n + 32], qword[n + 40]];
    } elif[ty == 8] {
        eval check_eval[n];
    } elif[ty == 7] {
        eval check_expr_list[qword[n + 32], qword[n + 40]];
    } elif[ty == 39] {
        eval check_return[n, 1];
    } elif[ty == 38] {
        eval check_return[n, 0];
    } elif[ty == 44] {
        // if / elif / else chain
        mut expr[x] = n;
        limit[][x != 0][] {
            if[qword[x + 16] != 0] {
                eval check_expr[qword[x + 16]];
            };
            eval check_nested[qword[x + 24], qword[x + 32]];
            op set[x] = qword[x + 40];
        };
    } elif[ty == 45] {
        eval check_match[n];
    } elif[ty == 43] {
        if[G_loop <= 0] {
            eval znopos[];
            eval emit[10];
        };
    } elif[ty != 27] {
        // a bare expression statement
        eval check_expr[n];
    };
}

declare func[check_func(f[ptr])] return[void] {
    if[qword[f + 72] == 1] {
        // extern: no body
        return;
    };
    op set[G_ret] = type_from_type_expr[qword[f + 40]];
    op set[G_sym_cnt] = G_glob_cnt;
    op set[G_inst_cnt] = 0;
    eval register_params[f];
    eval check_block[qword[f + 48], qword[f + 56]];
    op set[G_ret] = T_ANY;
}

// first definition wins; imported-module funcs are not registered (their
// calls are checked permissively)
declare func[register_func_sig(f[ptr])] return[void] {
    if[module_of_decl[f] != 0] {
        return;
    };
    if[func_find[qword[f + 16]] != 0] {
        return;
    };
    if[G_fsig_cnt >= 200] {
        return;
    };
    op set[qword[G_fsig + G_fsig_cnt * 16]] = qword[f + 16];
    op set[qword[G_fsig + G_fsig_cnt * 16 + 8]] = f;
    op set[G_fsig_cnt] += 1;
}

// ── stores ──────────────────────────────────────────────────────────────

declare func[register_store_fields(body[ptr], n[int])] return[void] {
    limit[i = 0][i < n][i += 1] {
        eval use_decl_src[i];
        expr[d] = qword[body + i * 8];
        if[d != 0 && (qword[d] & 4294967295) == 3] {
            expr[sname] = qword[d + 16];
            expr[fields] = qword[d + 24];
            limit[j = 0][j < qword[d + 32]][j += 1] {
                expr[f] = qword[fields + j * 8];
                if[f != 0] {
                    expr[fty] = qword[f] & 4294967295;
                    mut expr[t] = 0;
                    mut expr[fname] = 0;
                    mut expr[known] = 1;
                    if[fty == A_FIELD_DECL] {
                        // untyped var[x] fields are int (qword slots)
                        op set[t] = T_INT;
                        if[qword[f + 8] != 0] {
                            op set[t] = type_from_type_expr[qword[f + 8]];
                        };
                        op set[fname] = qword[f + 16];
                    } elif[fty == A_CONST_BIND] {
                        op set[t] = T_INT;
                        if[qword[f + 16] != 0] {
                            op set[t] = type_from_type_expr[qword[f + 16]];
                        };
                        op set[fname] = qword[f + 24];
                        // immutable unless declared mut const[...] (bit 0)
                        if[((qword[f] >> 32) & 1) == 0] {
                            if[G_sconst_cnt < 200] {
                                op set[qword[G_sconst + G_sconst_cnt * 16]] = sname;
                                op set[qword[G_sconst + G_sconst_cnt * 16 + 8]] = fname;
                                op set[G_sconst_cnt] += 1;
                            };
                        };
                    } elif[fty == A_VEC_DECL] {
                        op set[t] = new_type[K_VEC, type_from_str[qword[f + 16]], 0];
                        op set[fname] = qword[f + 24];
                    } else {
                        op set[known] = 0;
                    };
                    if[known != 0] {
                        if[G_sft_cnt < 200] {
                            expr[e] = G_sft + G_sft_cnt * 24;
                            op set[qword[e]] = sname;
                            op set[qword[e + 8]] = fname;
                            op set[qword[e + 16]] = t;
                            op set[G_sft_cnt] += 1;
                        };
                    };
                };
            };
        };
    };
}

// the targeted checks on store op bodies: op set[...] (E011/E004) and
// expr[x] = ... locals, recursing into if/match/limit bodies
declare func[check_store_body(body[ptr], n[int])] return[void] {
    limit[i = 0][i < n][i += 1] {
        expr[s] = qword[body + i * 8];
        if[s != 0] {
            expr[ty] = qword[s] & 4294967295;
            if[ty == A_OP_SET] {
                expr[opt] = (qword[s] >> 32) & 4294967295;
                if[opt == 76] {
                    eval check_store_field_assign[s, check_expr[qword[s + 24]]];
                } elif[opt == 83 || opt == 84 || (opt >= 106 && opt <= 110)] {
                    eval compound_check[s, check_expr[qword[s + 24]]];
                };
            } elif[ty == A_EXPR_BIND] {
                expr[t] = check_expr[qword[s + 24]];
                eval sym_add[qword[s + 16], t, (qword[s] >> 32) & 4294967295];
            } elif[ty == 44] {
                mut expr[x] = s;
                limit[][x != 0][] {
                    eval check_store_body[qword[x + 24], qword[x + 32]];
                    op set[x] = qword[x + 40];
                };
            } elif[ty == 45] {
                expr[cases] = qword[s + 24];
                limit[k = 0][k < qword[s + 32]][k += 1] {
                    expr[c] = qword[cases + k * 8];
                    if[c != 0] {
                        eval check_store_body[qword[c + 32], qword[c + 40]];
                    };
                };
                eval check_store_body[qword[s + 40], qword[s + 48]];
            } elif[ty == 9] {
                eval check_store_body[qword[s + 24], qword[s + 32]];
            };
        };
    };
}

declare func[check_store_ops(body[ptr], n[int])] return[void] {
    limit[i = 0][i < n][i += 1] {
        eval use_decl_src[i];
        expr[d] = qword[body + i * 8];
        if[d != 0 && (qword[d] & 4294967295) == 3] {
            op set[G_store] = qword[d + 16];
            expr[fields] = qword[d + 24];
            limit[j = 0][j < qword[d + 32]][j += 1] {
                expr[opt] = qword[fields + j * 8];
                if[opt != 0 && (qword[opt] & 4294967295) == A_OP_DECL] {
                    // params and locals are scoped to the op body
                    expr[saved] = G_sym_cnt;
                    op set[G_inst_cnt] = 0;
                    eval register_params[opt];
                    eval check_store_body[qword[opt + 40], qword[opt + 48]];
                    op set[G_sym_cnt] = saved;
                };
            };
        };
    };
    op set[G_store] = 0;
}

// ── the pass ────────────────────────────────────────────────────────────

declare func[semantic_run(prog[ptr])] return[int] {
    expr[addrs] = sem_addrs_ptr[];
    op set[G_z] = qword[addrs];
    op set[G_pool] = qword[addrs + 8];
    op set[G_sym] = qword[addrs + 16];
    op set[G_inst] = qword[addrs + 24];
    op set[G_fsig] = qword[addrs + 32];
    op set[G_sft] = qword[addrs + 40];
    op set[G_sconst] = qword[addrs + 48];
    op set[G_cc] = qword[addrs + 56];
    op set[G_sym_cnt] = 0;
    op set[qword[G_z + Z_ERR]] = 0;
    op set[G_loop] = 0;
    eval type_init[];
    op set[G_sft_cnt] = 0;
    op set[G_sconst_cnt] = 0;
    op set[G_inst_cnt] = 0;

    if[prog != 0 && (qword[prog] & 4294967295) == 1] {
        expr[body] = qword[prog + 16];
        expr[n] = qword[prog + 24];
        // A: top-level consts, vecs and globals
        limit[i = 0][i < n][i += 1] {
            eval use_decl_src[i];
            expr[d] = qword[body + i * 8];
            if[d != 0] {
                expr[ty] = qword[d] & 4294967295;
                if[ty == A_CONST_BIND] {
                    eval register_const[d];
                } elif[ty == A_VEC_DECL] {
                    eval register_vec[d];
                } elif[ty == A_EXPR_BIND] {
                    eval register_global[d];
                };
            };
        };
        op set[G_glob_cnt] = G_sym_cnt;
        // B: function signatures, then store fields and store op bodies
        limit[i = 0][i < n][i += 1] {
            eval use_decl_src[i];
            expr[d] = qword[body + i * 8];
            if[d != 0 && (qword[d] & 4294967295) == A_FUNC_DECL] {
                eval register_func_sig[d];
            };
        };
        eval register_store_fields[body, n];
        eval check_store_ops[body, n];
        // C: function bodies
        limit[i = 0][i < n][i += 1] {
            eval use_decl_src[i];
            expr[d] = qword[body + i * 8];
            if[d != 0 && (qword[d] & 4294967295) == A_FUNC_DECL] {
                eval check_func[d];
            };
        };
    };
    if[qword[G_z + Z_ERR] == 0] {
        return 1;
    };
    return 0;
}
