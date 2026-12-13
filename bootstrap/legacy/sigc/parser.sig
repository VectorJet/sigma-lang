// sigc/parser.sig — the sigc parser, written in Sigma.
//
// Replaces seed/parser.sig and must behave identically: the same AST
// (layouts, allocation sizes and order), the same module/decl tables, and
// the same parse diagnostics — including the seed's recovery behaviour. A
// top-level error is reported and stops the parse; an error inside a block
// is reported, the block skips one token and returns what it has, and the
// enclosing parse continues.
//
// ── Interface ───────────────────────────────────────────────────────────
//   parser_init, parse_tokens(tokens, count) -> PROGRAM
//   ast_pool_base() -> pool, ast_pool_used() -> bytes used
//   ast_alloc(size) -> node
//   module_of_decl(decl) -> module name or 0
//   is_module_name(name) -> 1/0
//   module_member_lookup / module_func_lookup / module_store_lookup
//       (module, name) -> owning module or 0, and member_private_flag = 1
//       when the match is private
//   use_decl_src(top-level decl index): switch the error reporter to that
//       decl's source file
//   Data: parse_error_occurred (byte), dcolon_deprecated_flag,
//       member_private_flag, ast_alloc_ptr, ast_memory_pool,
//       module_name_table/count, module_decl_table/count, decl_src_table.
//
// ── Layout ──────────────────────────────────────────────────────────────
// The @asm block is the ABI shim: the parser's data, an address table for
// it (plus the C reporter's g_curr_token_ptr / g_parse_expected and the
// lexer's char_class). The entry points are plain Sigma functions. build.sh keeps only
// sigc/parser.exports global.

declare op[parser_abi] = @asm {
extern char_class
extern g_curr_token_ptr
extern g_parse_expected

global parse_error_occurred
global dcolon_deprecated_flag
global module_name_table
global module_name_count
global module_decl_table
global module_decl_count
global member_private_flag
global ast_alloc_ptr
global ast_memory_pool
global decl_src_table

section .data
align 8
parser_addrs:
    dq ast_memory_pool          // +0
    dq ast_alloc_ptr            // +8
    dq parse_error_occurred     // +16 byte
    dq dcolon_deprecated_flag   // +24
    dq module_name_table        // +32
    dq module_name_count        // +40
    dq module_decl_table        // +48
    dq module_decl_count        // +56
    dq member_private_flag      // +64
    dq decl_src_table           // +72 dwords
    dq reexport_table           // +80
    dq g_curr_token_ptr         // +88
    dq g_parse_expected         // +96 dword (C int)
    dq char_class               // +104

section .bss
alignb 8
ffi_align_slot       resq 1     // scratch for Sigma's extern-call alignment
ast_memory_pool      resb 20971520
ast_alloc_ptr        resq 1
decl_src_table       resd 400
                     resd 2     // slack: dword updates are qword read-modify-writes
parse_error_occurred resb 1
alignb 8
dcolon_deprecated_flag resq 1
module_name_table    resq 64
module_name_count    resq 1
module_decl_table    resq 3 * 400   // [decl, module, flags (bit 0 private)]
module_decl_count    resq 1
reexport_table       resq 2 * 64    // [reexporter, target]
member_private_flag  resq 1

section .text
parser_addrs_ptr:
    lea rax, [parser_addrs]
    ret
};

extern func[parser_addrs_ptr()] return[ptr];
extern func[is_word_token(t[ptr])] return[int];
extern func[resolve_ns_alias(name[ptr])] return[ptr];
extern func[zork_emit(phase[int], kind[int], ctx[int])] return[void];
extern func[zork_note_epoch(id[int])] return[void];
extern func[zork_use_source(id[int])] return[void];
extern func[zork_eval_const_expr(e[ptr], prog[ptr])] return[int];

// expected-token codes (ZK_EXP_*, sigc/zork_error_handlers.h)
const[int][X_SEMI] = 1;
const[int][X_LBRACK] = 2;
const[int][X_RBRACK] = 3;
const[int][X_LBRACE] = 4;
const[int][X_RBRACE] = 5;
const[int][X_RPAREN] = 7;
const[int][X_EQ] = 8;
const[int][X_ARROW] = 9;
const[int][X_IDENT] = 10;
const[int][X_EXPR] = 11;
const[int][X_COMMA] = 12;
const[int][X_SIZE] = 14;
const[int][X_RETURN] = 15;
const[int][X_TYPE] = 17;
const[int][X_EOF] = 18;
const[int][X_NS_DEPTH] = 19;
const[int][X_PTR_NO_TYPE] = 20;
const[int][X_MATCH_LAST] = 21;
const[int][X_PROGRAM_FULL] = 22;
const[int][X_VARIADIC_EVEN] = 23;
const[int][X_TOO_MANY_ARGS] = 24;

// token types
const[int][T_IDENT] = 4;
const[int][T_LBRACK] = 50;
const[int][T_RBRACK] = 51;
const[int][T_LBRACE] = 52;
const[int][T_RBRACE] = 53;
const[int][T_LPAREN] = 54;
const[int][T_RPAREN] = 55;
const[int][T_SEMI] = 56;
const[int][T_DOT] = 57;
const[int][T_COMMA] = 58;
const[int][T_ARROW] = 59;
const[int][T_EQ] = 76;

// AST node types compared here
const[int][A_IDENT] = 25;

// state (zero at load; one parse per process)
expr[G_pool] = 0;           // ast_memory_pool
expr[G_app] = 0;            // &ast_alloc_ptr
expr[G_perr] = 0;           // &parse_error_occurred
expr[G_dcolon] = 0;
expr[G_names] = 0;          // module_name_table and its count slot
expr[G_ncnt] = 0;
expr[G_decls] = 0;          // module_decl_table and its count slot
expr[G_dcnt] = 0;
expr[G_privf] = 0;          // &member_private_flag
expr[G_dsrc] = 0;           // decl_src_table
expr[G_rx] = 0;             // reexport_table
expr[G_rx_cnt] = 0;
expr[G_ctp] = 0;            // &g_curr_token_ptr
expr[G_pexp] = 0;           // &g_parse_expected
expr[G_cc] = 0;             // lexer char_class
expr[G_toks] = 0;           // the token stream
expr[G_cnt] = 0;
expr[G_idx] = 0;
expr[G_tok] = 0;            // the token last fetched (the asm's rbx)
expr[G_pbc] = 0;            // count returned by parse_block
expr[G_src_id] = 0;         // source id of the file being parsed
expr[G_cur_mod] = 0;        // module being parsed (0 = main file)
expr[G_pend_priv] = 0;      // pending private / public prefix
expr[G_pend_pub] = 0;
expr[G_ext_pend] = 0;       // set by extern before func

// ── basics ──────────────────────────────────────────────────────────────

declare func[p_setup()] return[void] {
    expr[a] = parser_addrs_ptr[];
    op set[G_pool] = qword[a];
    op set[G_app] = qword[a + 8];
    op set[G_perr] = qword[a + 16];
    op set[G_dcolon] = qword[a + 24];
    op set[G_names] = qword[a + 32];
    op set[G_ncnt] = qword[a + 40];
    op set[G_decls] = qword[a + 48];
    op set[G_dcnt] = qword[a + 56];
    op set[G_privf] = qword[a + 64];
    op set[G_dsrc] = qword[a + 72];
    op set[G_rx] = qword[a + 80];
    op set[G_ctp] = qword[a + 88];
    op set[G_pexp] = qword[a + 96];
    op set[G_cc] = qword[a + 104];
}

declare func[ast_alloc(n[int])] return[ptr] {
    if[G_app == 0] {
        eval p_setup[];
    };
    expr[p] = qword[G_app];
    op set[qword[G_app]] = p + n;
    return p;
}

// a node of n bytes with its type (and flags dword) set
declare func[mk(n[int], head[int])] return[ptr] {
    expr[p] = ast_alloc[n];
    op set[qword[p]] = head;
    return p;
}

// set the dword at n + off (the neighbouring dword is kept)
declare func[dw_set(n[ptr], off[int], v[int])] return[void] {
    if[(off & 7) == 0] {
        op set[qword[n + off]] = (qword[n + off] & 0 - 4294967296) | (v & 4294967295);
    } else {
        op set[qword[n + off - 4]] = (qword[n + off - 4] & 4294967295) | (v << 32);
    };
}

declare func[parser_init()] return[void] {
    if[G_app == 0] {
        eval p_setup[];
    };
    op set[qword[G_app]] = G_pool;
    op set[deref[G_perr]] = 0;
    op set[G_cur_mod] = 0;
    op set[qword[G_ncnt]] = 0;
    op set[qword[G_dcnt]] = 0;
}

// the current token (the last one when past the end), remembered in G_tok
declare func[tok()] return[ptr] {
    mut expr[i] = G_idx;
    if[i >= G_cnt] {
        op set[i] = G_cnt - 1;
    };
    op set[G_tok] = G_toks + i * 24;
    return G_tok;
}

declare func[ttype(t[ptr])] return[int] {
    return qword[t] & 4294967295;
}

// token type at index i (no bounds handling, as in the seed's peeks)
declare func[type_at(i[int])] return[int] {
    return qword[G_toks + i * 24] & 4294967295;
}

declare func[set_exp(code[int])] return[void] {
    eval dw_set[G_pexp, 0, code];
}

// the current token is tt: consume it (1); else record what was expected (0)
declare func[expect(tt[int], code[int])] return[int] {
    if[ttype[tok[]] == tt] {
        op set[G_idx] += 1;
        return 1;
    };
    eval set_exp[code];
    return 0;
}

// an identifier token: its name, consumed; else 0 (expected IDENT)
declare func[expect_ident()] return[ptr] {
    expr[t] = tok[];
    if[ttype[t] != T_IDENT] {
        eval set_exp[X_IDENT];
        return 0;
    };
    op set[G_idx] += 1;
    return qword[t + 16];
}

declare func[report_parse_error()] return[void] {
    op set[qword[G_ctp]] = G_tok;
    eval zork_emit[0, 1, 0];
}

// lexer-style identifier equality (the codegen ident_equal rule)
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

// ── module tables ───────────────────────────────────────────────────────

declare func[module_of_decl(d[ptr])] return[ptr] {
    limit[i = 0][i < qword[G_dcnt]][i += 1] {
        if[qword[G_decls + i * 24] == d] {
            return qword[G_decls + i * 24 + 8];
        };
    };
    return 0;
}

declare func[is_module_name(name[ptr])] return[int] {
    expr[real] = resolve_ns_alias[name];
    limit[i = 0][i < qword[G_ncnt]][i += 1] {
        if[ident_equal[real, qword[G_names + i * 8]] == 1] {
            return 1;
        };
    };
    return 0;
}

// scan_module_decls: (module, member) of kind 0 (const/expr/pred/vec),
// 1 (func) or 2 (store). report = 1: a private match is found and flags
// member_private_flag; 0: private members are skipped. Returns module or 0.
declare func[scan_module_decls(md[ptr], member[ptr], kind[int], report[int])] return[ptr] {
    op set[qword[G_privf]] = 0;
    limit[i = 0][i < qword[G_dcnt]][i += 1] {
        expr[e] = G_decls + i * 24;
        expr[d] = qword[e];
        if[ident_equal[qword[e + 8], md] == 1] {
            expr[ty] = qword[d] & 4294967295;
            mut expr[name] = 0;
            if[kind == 1] {
                if[ty == 4] {
                    op set[name] = qword[d + 16];
                };
            } elif[kind == 2] {
                if[ty == 3] {
                    op set[name] = qword[d + 16];
                };
            } elif[ty == 12 || ty == 13 || ty == 35] {
                op set[name] = qword[d + 24];
            } elif[ty == 6] {
                op set[name] = qword[d + 16];
            };
            if[name != 0] {
                if[ident_equal[name, member] == 1] {
                    if[(qword[e + 16] & 1) == 0] {
                        return md;
                    };
                    if[report == 1] {
                        op set[qword[G_privf]] = 1;
                        return md;
                    };
                };
            };
        };
    };
    return 0;
}

// the public members re-exported into md (`public use`), transitively
declare func[reexport_search(md[ptr], member[ptr], kind[int], depth[int])] return[ptr] {
    if[depth >= 24] {
        return 0;
    };
    limit[i = 0][i < G_rx_cnt][i += 1] {
        if[ident_equal[qword[G_rx + i * 16], md] == 1] {
            expr[target] = qword[G_rx + i * 16 + 8];
            expr[r] = scan_module_decls[target, member, kind, 0];
            if[r != 0] {
                return r;
            };
            expr[r2] = reexport_search[target, member, kind, depth + 1];
            if[r2 != 0] {
                return r2;
            };
        };
    };
    return 0;
}

declare func[p_module_lookup(md[ptr], member[ptr], kind[int])] return[ptr] {
    expr[real] = resolve_ns_alias[md];
    expr[r] = scan_module_decls[real, member, kind, 1];
    if[r != 0] {
        return r;
    };
    return reexport_search[real, member, kind, 0];
}

declare func[module_member_lookup(md[ptr], member[ptr])] return[ptr] {
    return p_module_lookup[md, member, 0];
}

declare func[module_func_lookup(md[ptr], member[ptr])] return[ptr] {
    return p_module_lookup[md, member, 1];
}

declare func[module_store_lookup(md[ptr], member[ptr])] return[ptr] {
    return p_module_lookup[md, member, 2];
}

// the AST arena and how many bytes of it are in use (main's ast.bin dump)
declare func[ast_pool_base()] return[ptr] {
    if[G_app == 0] {
        eval p_setup[];
    };
    return G_pool;
}

declare func[ast_pool_used()] return[int] {
    if[G_app == 0] {
        eval p_setup[];
    };
    return qword[G_app] - G_pool;
}

declare func[reexport_register(target[ptr], reexporter[ptr])] return[void] {
    limit[i = 0][i < G_rx_cnt][i += 1] {
        if[qword[G_rx + i * 16] == reexporter] {
            if[qword[G_rx + i * 16 + 8] == target] {
                return;
            };
        };
    };
    if[G_rx_cnt < 64] {
        op set[qword[G_rx + G_rx_cnt * 16]] = reexporter;
        op set[qword[G_rx + G_rx_cnt * 16 + 8]] = target;
        op set[G_rx_cnt] += 1;
    };
}

declare func[use_decl_src(i[int])] return[void] {
    eval zork_use_source[qword[G_dsrc + i * 4] & 4294967295];
}

// record a top-level decl of an imported module (consumes `private`)
declare func[module_record_decl(d[ptr])] return[void] {
    expr[priv] = G_pend_priv;
    op set[G_pend_priv] = 0;
    if[(qword[d] & 4294967295) != 2] {
        op set[G_pend_pub] = 0;
    };
    if[G_cur_mod == 0] {
        return;
    };
    expr[n] = qword[G_dcnt];
    if[n >= 400] {
        return;
    };
    op set[qword[G_decls + n * 24]] = d;
    op set[qword[G_decls + n * 24 + 8]] = G_cur_mod;
    op set[qword[G_decls + n * 24 + 16]] = priv;
    op set[qword[G_dcnt]] = n + 1;
}

// append a top-level decl to the program; 1 if the body is full
declare func[attach(prog[ptr], d[ptr], record[int])] return[int] {
    expr[c] = qword[prog + 24];
    if[c >= 400] {
        eval set_exp[X_PROGRAM_FULL];
        return 1;
    };
    op set[qword[qword[prog + 16] + c * 8]] = d;
    eval dw_set[G_dsrc, c * 4, G_src_id];
    op set[qword[prog + 24]] = c + 1;
    if[record != 0] {
        eval module_record_decl[d];
    };
    return 0;
}

// ── types ───────────────────────────────────────────────────────────────

declare func[parse_type()] return[ptr] {
    mut expr[t] = tok[];
    expr[k] = ttype[t];
    mut expr[left] = 0;
    if[k == 11] {
        // func[<param types>] return[<ret type>]; on a malformed signature
        // report and return an empty func type node
        op set[G_idx] += 1;
        if[ttype[tok[]] != T_LBRACK] {
            eval set_exp[X_LBRACK];
            eval report_parse_error[];
            return mk[32, 48];
        };
        op set[G_idx] += 1;
        expr[params] = ast_alloc[400];
        mut expr[pc] = 0;
        eval tok[];
        // the loop tests the token parse_type stopped at (G_tok)
        limit[][ttype[G_tok] != T_RBRACK][] {
            expr[pt] = parse_type[];
            if[pt == 0] {
                eval set_exp[X_COMMA];
                eval report_parse_error[];
                return mk[32, 48];
            };
            op set[qword[params + pc * 8]] = pt;
            op set[pc] += 1;
            if[ttype[G_tok] == T_COMMA] {
                op set[G_idx] += 1;
                eval tok[];
            } elif[ttype[G_tok] != T_RBRACK] {
                eval set_exp[X_COMMA];
                eval report_parse_error[];
                return mk[32, 48];
            };
        };
        op set[G_idx] += 1;
        if[ttype[tok[]] != 23] {
            eval set_exp[X_RETURN];
            eval report_parse_error[];
            return mk[32, 48];
        };
        op set[G_idx] += 1;
        if[ttype[tok[]] != T_LBRACK] {
            eval set_exp[X_LBRACK];
            eval report_parse_error[];
            return mk[32, 48];
        };
        op set[G_idx] += 1;
        eval tok[];
        expr[ret] = parse_type[];
        if[ttype[tok[]] != T_RBRACK] {
            eval set_exp[X_RBRACK];
            eval report_parse_error[];
            return mk[32, 48];
        };
        op set[G_idx] += 1;
        op set[left] = mk[32, 48];
        op set[qword[left + 8]] = ret;
        op set[qword[left + 16]] = params;
        op set[qword[left + 24]] = pc;
        op set[t] = tok[];
    } else {
        op set[left] = mk[24, 31];
        op set[qword[left + 8]] = qword[t + 16];
        op set[G_idx] += 1;
        // dotted subtypes: int.positive.even
        limit[][][] {
            op set[t] = tok[];
            if[ttype[t] != T_DOT] {
                break;
            };
            op set[G_idx] += 1;
            op set[t] = tok[];
            if[ttype[t] != T_IDENT] {
                op set[G_idx] -= 1;
                return left;
            };
            op set[qword[left + 16]] = qword[t + 16];
            op set[G_idx] += 1;
        };
        if[ttype[t] == T_LBRACK] {
            if[k == 44] {
                // vec[<inner>]
                op set[G_idx] += 1;
                if[ttype[tok[]] == T_RBRACK] {
                    eval set_exp[X_TYPE];
                    eval report_parse_error[];
                    return left;
                };
                op set[qword[left + 16]] = parse_type[];
                if[ttype[tok[]] != T_RBRACK] {
                    eval set_exp[X_RBRACK];
                    eval report_parse_error[];
                    return left;
                };
                op set[G_idx] += 1;
                op set[t] = tok[];
            } elif[k == 100] {
                // ptr is opaque, never a type constructor
                eval set_exp[X_PTR_NO_TYPE];
                eval report_parse_error[];
                return left;
            };
        };
    };
    // union: <type> | <type> | ...
    if[ttype[t] != 87] {
        return left;
    };
    op set[G_idx] += 1;
    eval tok[];
    expr[right] = parse_type[];
    expr[u] = mk[24, 40];
    op set[qword[u + 8]] = left;
    op set[qword[u + 16]] = right;
    return u;
}

// after expr[ : a typed bind expr[type][name] parses and returns the type
// (leaving the cursor AT the name's '['); otherwise nothing is consumed
declare func[parse_expr_bind_type_peek()] return[ptr] {
    mut expr[i] = G_idx;
    if[i >= G_cnt] {
        return 0;
    };
    mut expr[depth] = 0;
    mut expr[typed] = 0;
    limit[][i < G_cnt][i += 1] {
        expr[ty] = type_at[i];
        if[ty == T_LBRACK] {
            op set[depth] += 1;
        } elif[ty == T_RBRACK] {
            if[depth != 0] {
                op set[depth] -= 1;
            } else {
                if[i + 1 >= G_cnt] {
                    return 0;
                };
                expr[nt] = type_at[i + 1];
                if[nt == T_LBRACK] {
                    op set[typed] = 1;
                    break;
                };
                if[nt != 23 && nt != 87] {
                    return 0;
                };
            };
        };
    };
    if[typed == 0] {
        return 0;
    };
    eval tok[];
    expr[t] = parse_type[];
    if[t == 0] {
        return 0;
    };
    if[ttype[G_tok] == T_RBRACK] {
        op set[G_idx] += 1;
    };
    return t;
}

// ── expressions ─────────────────────────────────────────────────────────

declare func[prec(ty[int])] return[int] {
    if[ty >= 72 && ty <= 74] {
        return 20;
    };
    if[ty == 70 || ty == 71] {
        return 10;
    };
    if[ty == 103 || ty == 104] {
        return 8;
    };
    if[ty >= 77 && ty <= 82] {
        return 5;
    };
    if[ty == 86] {
        return 4;
    };
    if[ty == 75] {
        return 3;
    };
    if[ty == 87] {
        return 2;
    };
    if[ty == 89] {
        return 1;
    };
    if[ty == 88] {
        return 0;
    };
    return 0 - 1;
}

declare func[is_assign_op(ty[int])] return[int] {
    if[ty == T_EQ || ty == 83 || ty == 84] {
        return 1;
    };
    if[ty >= 106 && ty <= 110] {
        return 1;
    };
    return 0;
}

// [ <expr> ] after a prefix keyword (addr/deref/qword): a node of kind
// head wrapping the inner expression, or 0
declare func[parse_wrapped(head[int])] return[ptr] {
    op set[G_idx] += 1;
    if[ttype[tok[]] != T_LBRACK] {
        return 0;
    };
    op set[G_idx] += 1;
    expr[e] = parse_expression[];
    if[ttype[tok[]] != T_RBRACK] {
        return 0;
    };
    op set[G_idx] += 1;
    expr[n] = mk[24, head];
    op set[qword[n + 16]] = e;
    return n;
}

declare func[parse_unary(t[ptr], opc[int])] return[ptr] {
    expr[line] = qword[t] >> 32;
    expr[col] = qword[t + 8] & 4294967295;
    op set[G_idx] += 1;
    expr[o] = parse_primary[];
    if[o == 0] {
        return 0;
    };
    expr[n] = mk[32, 21 | (opc << 32)];
    op set[qword[n + 16]] = o;
    op set[qword[n + 24]] = line | (col << 32);
    return n;
}

declare func[parse_primary()] return[ptr] {
    expr[t] = tok[];
    expr[ty] = ttype[t];
    if[ty == 1] {
        expr[n] = mk[24, 22];
        op set[qword[n + 16]] = qword[t + 16];
        op set[G_idx] += 1;
        return n;
    };
    if[ty == 32 || ty == 33] {
        expr[n] = mk[24, 24];
        if[ty == 32] {
            op set[qword[n + 16]] = 1;
        };
        op set[G_idx] += 1;
        return n;
    };
    if[ty == 3] {
        expr[n] = mk[32, 23];
        op set[qword[n + 16]] = qword[t + 16];
        op set[qword[n + 24]] = qword[t + 8] >> 32;
        op set[G_idx] += 1;
        return n;
    };
    mut expr[ident] = 0;
    if[ty == T_IDENT] {
        if[ident_equal[qword[t + 16], "qword"] == 1] {
            return parse_wrapped[34 | (1 << 32)];
        };
        op set[ident] = 1;
    } elif[ty == 90] {
        return parse_wrapped[33];
    } elif[ty == 91] {
        return parse_wrapped[34];
    } elif[ty == 71] {
        return parse_unary[t, 71];
    } elif[ty == 105] {
        return parse_unary[t, 105];
    } elif[ty == T_LPAREN] {
        op set[G_idx] += 1;
        expr[e] = parse_expression[];
        if[e == 0] {
            return 0;
        };
        if[ttype[tok[]] != T_RPAREN] {
            return 0;
        };
        op set[G_idx] += 1;
        return e;
    } elif[ty == 34] {
        expr[n] = mk[24, 41];
        op set[G_idx] += 1;
        return n;
    } elif[(ty >= 37 && ty <= 48) || ty == 92 || ty == 100] {
        // type keywords read as identifiers
        op set[ident] = 1;
    };
    if[ident == 0] {
        return 0;
    };
    mut expr[n] = mk[24, 25];
    op set[qword[n + 16]] = qword[t + 16];
    op set[G_idx] += 1;
    // postfix member chain: a.b.c or (deprecated) a::b::c
    expr[sep] = ttype[tok[]];
    if[sep != T_DOT && sep != 101] {
        return n;
    };
    limit[][][] {
        if[sep == 101] {
            op set[qword[G_dcolon]] = 1;
        };
        op set[G_idx] += 1;
        expr[f] = tok[];
        if[ttype[f] != T_IDENT] {
            return n;
        };
        op set[G_idx] += 1;
        expr[m] = mk[32, 26 | (1 << 32)];
        op set[qword[m + 8]] = n;
        op set[qword[m + 16]] = qword[f + 16];
        op set[n] = m;
        if[ttype[tok[]] != sep] {
            return n;
        };
    };
    return n;
}

declare func[parse_expression()] return[ptr] {
    return parse_expression_prec[0];
}

declare func[parse_expression_prec(min[int])] return[ptr] {
    mut expr[left] = parse_primary[];
    if[left == 0] {
        return 0;
    };
    limit[][][] {
        expr[t] = tok[];
        expr[ty] = ttype[t];
        expr[p] = prec[ty];
        if[p == 0 - 1] {
            if[ty != T_LBRACK] {
                return left;
            };
            expr[line] = qword[t] >> 32;
            expr[col] = qword[t + 8] & 4294967295;
            op set[G_idx] += 1;
            mut expr[inst] = 0;
            if[G_idx < G_cnt] {
                if[type_at[G_idx] == T_IDENT] {
                    if[G_idx + 1 < G_cnt] {
                        op set[inst] = is_assign_op[type_at[G_idx + 1]];
                    };
                };
            };
            if[inst != 0] {
                // store instance: name[field = v, field += v, ...]
                expr[fields] = ast_alloc[400];
                mut expr[fc] = 0;
                limit[][][] {
                    mut expr[f] = tok[];
                    if[ttype[f] == T_RBRACK] {
                        break;
                    };
                    mut expr[bad] = 1;
                    if[ttype[f] == T_IDENT] {
                        expr[fname] = qword[f + 16];
                        op set[G_idx] += 1;
                        op set[f] = tok[];
                        expr[opk] = ttype[f];
                        if[is_assign_op[opk]] {
                            expr[ol] = qword[f] >> 32;
                            expr[oc] = qword[f + 8] & 4294967295;
                            op set[G_idx] += 1;
                            expr[v] = parse_expression_prec[0];
                            expr[a] = mk[40, 37 | (opk << 32)];
                            op set[qword[a + 16]] = fname;
                            op set[qword[a + 24]] = v;
                            op set[qword[a + 32]] = ol | (oc << 32);
                            op set[qword[fields + fc * 8]] = a;
                            op set[fc] += 1;
                            expr[nt] = ttype[tok[]];
                            if[nt == T_COMMA] {
                                op set[G_idx] += 1;
                                op set[bad] = 0;
                            } elif[nt == T_RBRACK] {
                                break;
                            };
                        };
                    };
                    if[bad != 0] {
                        eval set_exp[X_COMMA];
                        eval report_parse_error[];
                        return 0;
                    };
                };
                op set[G_idx] += 1;
                expr[s] = mk[40, 42];
                op set[qword[s + 8]] = qword[left + 16];
                op set[qword[s + 16]] = fields;
                op set[qword[s + 24]] = fc;
                op set[qword[s + 32]] = line | (col << 32);
                op set[left] = s;
            } else {
                // call / index: base[args]
                expr[args] = ast_alloc[400];
                mut expr[ac] = 0;
                limit[][ttype[tok[]] != T_RBRACK][] {
                    expr[a] = parse_expression_prec[0];
                    if[a == 0] {
                        eval set_exp[X_COMMA];
                        eval report_parse_error[];
                        return 0;
                    };
                    op set[qword[args + ac * 8]] = a;
                    op set[ac] += 1;
                    if[ttype[tok[]] == T_COMMA] {
                        op set[G_idx] += 1;
                    };
                };
                op set[G_idx] += 1;
                expr[m] = mk[32, 26];
                op set[qword[m + 8]] = left;
                op set[qword[m + 16]] = args;
                op set[qword[m + 24]] = ac;
                op set[left] = m;
            };
        } else {
            if[p < min] {
                return left;
            };
            expr[ol] = qword[t] >> 32;
            expr[oc] = qword[t + 8] & 4294967295;
            op set[G_idx] += 1;
            expr[right] = parse_expression_prec[p + 1];
            expr[b] = mk[32, 20 | (ty << 32)];
            op set[qword[b + 8]] = left;
            op set[qword[b + 16]] = right;
            op set[qword[b + 24]] = ol | (oc << 32);
            op set[left] = b;
        };
    };
    return left;
}

// ── statements ──────────────────────────────────────────────────────────

// an argument group [e, e, ...] (cursor after '['): the args array, count
// in G_pbc; 0 on error (expected set)
declare func[parse_args()] return[ptr] {
    expr[arr] = ast_alloc[400];
    mut expr[n] = 0;
    limit[][ttype[tok[]] != T_RBRACK][] {
        if[n >= 50] {
            eval set_exp[X_TOO_MANY_ARGS];
            return 0;
        };
        expr[e] = parse_expression[];
        if[e == 0] {
            eval set_exp[X_EXPR];
            return 0;
        };
        op set[qword[arr + n * 8]] = e;
        op set[n] += 1;
        if[ttype[tok[]] == T_COMMA] {
            op set[G_idx] += 1;
        };
    };
    op set[G_idx] += 1;
    op set[G_pbc] = n;
    return arr;
}

// op/eval call node n: the bracket groups after the name. One group of
// value args, or [type][args]; a single group whose first item names a
// type (str/int/byte/bool/len) is the variadic (type, value) pair form.
// type_off / args_off: where the node keeps type_arg and args (count at
// args_off + 8). Returns 1 ok, 0 error.
declare func[parse_call_groups(n[ptr], type_off[int], args_off[int])] return[int] {
    expr[arr] = parse_args[];
    if[arr == 0] {
        return 0;
    };
    expr[cnt] = G_pbc;
    if[ttype[tok[]] == T_LBRACK] {
        if[cnt != 0] {
            if[(qword[qword[arr]] & 4294967295) == A_IDENT] {
                op set[qword[n + type_off]] = qword[qword[arr] + 16];
            };
        };
        op set[G_idx] += 1;
        expr[arr2] = parse_args[];
        if[arr2 == 0] {
            return 0;
        };
        op set[qword[n + args_off]] = arr2;
        op set[qword[n + args_off + 8]] = G_pbc;
        return 1;
    };
    if[cnt >= 2] {
        expr[first] = qword[arr];
        if[first != 0 && (qword[first] & 4294967295) == A_IDENT] {
            expr[name] = qword[first + 16];
            mut expr[typed] = 0;
            if[ident_equal[name, "str"] == 1] {
                op set[typed] = 1;
            } elif[ident_equal[name, "int"] == 1] {
                op set[typed] = 1;
            } elif[ident_equal[name, "byte"] == 1] {
                op set[typed] = 1;
            } elif[ident_equal[name, "bool"] == 1] {
                op set[typed] = 1;
            } elif[ident_equal[name, "len"] == 1] {
                op set[typed] = 1;
            };
            if[typed != 0] {
                if[(cnt & 1) != 0] {
                    eval set_exp[X_VARIADIC_EVEN];
                    return 0;
                };
                op set[qword[n + type_off]] = 0 - 1;
                op set[qword[n + args_off]] = arr;
                op set[qword[n + args_off + 8]] = cnt >> 1;
                return 1;
            };
        };
    };
    op set[qword[n + args_off]] = arr;
    op set[qword[n + args_off + 8]] = cnt;
    return 1;
}

// expr[name] = v; / expr[type][name] = v; (cursor at 'expr')
declare func[stmt_expr_bind(mutable[int])] return[ptr] {
    op set[G_idx] += 1;
    expr[n] = mk[40, 6 | (mutable << 32)];
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    expr[ty] = parse_expr_bind_type_peek[];
    if[ty != 0] {
        op set[qword[n + 32]] = ty;
        op set[G_idx] += 1;
    };
    expr[name] = expect_ident[];
    if[name == 0] {
        return 0;
    };
    op set[qword[n + 16]] = name;
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[expect[T_EQ, X_EQ] == 0] {
        return 0;
    };
    op set[qword[n + 24]] = parse_expression[];
    if[expect[T_SEMI, X_SEMI] == 0] {
        return 0;
    };
    return n;
}

// const[type][name] = v; (cursor at 'const'); flags in the head dword
declare func[parse_const_decl(head[int])] return[ptr] {
    op set[G_idx] += 1;
    expr[n] = mk[40, head];
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    if[ttype[tok[]] == T_RBRACK] {
        eval set_exp[X_TYPE];
        return 0;
    };
    op set[qword[n + 16]] = parse_type[];
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    expr[name] = expect_ident[];
    if[name == 0] {
        return 0;
    };
    op set[qword[n + 24]] = name;
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[expect[T_EQ, X_EQ] == 0] {
        return 0;
    };
    op set[qword[n + 32]] = parse_expression[];
    return n;
}

// fold a const-foldable expression into an int literal (zork_eval_const_expr
// sets parse_error_occurred on failure); returns the replacement or e
declare func[fold(e[ptr], prog[ptr])] return[ptr] {
    op set[deref[G_perr]] = 0;
    expr[v] = zork_eval_const_expr[e, prog];
    if[deref[G_perr] != 0] {
        return e;
    };
    expr[lit] = mk[24, 22];
    op set[qword[lit + 16]] = v;
    return lit;
}

// vec[type][name] size[n]; (cursor at 'vec'); folded sizes when prog != 0
declare func[parse_vec_decl(head[int], prog[ptr])] return[ptr] {
    op set[G_idx] += 1;
    expr[n] = mk[40, head];
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    expr[t] = tok[];
    if[ttype[t] == T_RBRACK] {
        eval set_exp[X_TYPE];
        return 0;
    };
    op set[qword[n + 16]] = qword[t + 16];
    op set[G_idx] += 1;
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    expr[name] = expect_ident[];
    if[name == 0] {
        return 0;
    };
    op set[qword[n + 24]] = name;
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[expect[27, X_SIZE] == 0] {
        return 0;
    };
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    mut expr[sz] = parse_expression[];
    if[prog != 0] {
        op set[sz] = fold[sz, prog];
    };
    op set[qword[n + 32]] = sz;
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[expect[T_SEMI, X_SEMI] == 0] {
        return 0;
    };
    return n;
}

// op name[args]; / op ns.name[args]; / op set[target] (op)= v;
declare func[stmt_op()] return[ptr] {
    op set[G_idx] += 1;
    mut expr[t] = tok[];
    if[ttype[t] == 25] {
        // op set[target] = v
        expr[line] = qword[t] >> 32;
        expr[col] = qword[t + 8] & 4294967295;
        op set[G_idx] += 1;
        expr[n] = mk[40, 36 | (T_EQ << 32)];
        op set[qword[n + 32]] = line | (col << 32);
        if[expect[T_LBRACK, X_LBRACK] == 0] {
            return 0;
        };
        op set[qword[n + 16]] = parse_expression[];
        if[expect[T_RBRACK, X_RBRACK] == 0] {
            return 0;
        };
        expr[opk] = ttype[tok[]];
        if[opk != T_EQ] {
            // compound updates: identifier, base[i] or dot targets only
            mut expr[ok] = 0;
            if[is_assign_op[opk]] {
                expr[tg] = qword[n + 16];
                if[tg != 0] {
                    expr[tty] = qword[tg] & 4294967295;
                    if[tty == A_IDENT] {
                        op set[ok] = 1;
                    } elif[tty == 26] {
                        expr[fl] = (qword[tg] >> 32) & 4294967295;
                        expr[b] = qword[tg + 8];
                        if[b != 0] {
                            expr[bty] = qword[b] & 4294967295;
                            if[fl == 0] {
                                if[bty == A_IDENT && qword[tg + 24] == 1] {
                                    op set[ok] = 1;
                                };
                            } elif[fl == 1] {
                                if[bty == A_IDENT || bty == 26] {
                                    op set[ok] = 1;
                                };
                            };
                        };
                    };
                };
            };
            if[ok == 0] {
                eval set_exp[X_EQ];
                return 0;
            };
        };
        eval dw_set[n, 4, opk];
        op set[G_idx] += 1;
        op set[qword[n + 24]] = parse_expression[];
        if[expect[T_SEMI, X_SEMI] == 0] {
            return 0;
        };
        return n;
    };
    // op [ns.]name[...]
    op set[t] = tok[];
    if[is_word_token[t] == 0 && ttype[t] != 24] {
        return 0;
    };
    mut expr[name] = qword[t + 16];
    mut expr[ns] = 0;
    op set[G_idx] += 1;
    if[ttype[tok[]] == T_DOT] {
        op set[G_idx] += 1;
        op set[t] = tok[];
        if[is_word_token[t] == 0] {
            eval set_exp[X_IDENT];
            return 0;
        };
        op set[ns] = name;
        op set[name] = qword[t + 16];
        op set[G_idx] += 1;
    };
    expr[n] = mk[48, 7];
    op set[qword[n + 8]] = ns;
    op set[qword[n + 16]] = name;
    if[ttype[tok[]] != T_LBRACK] {
        return 0;
    };
    op set[G_idx] += 1;
    if[parse_call_groups[n, 24, 32] == 0] {
        return 0;
    };
    if[expect[T_SEMI, X_SEMI] == 0] {
        return 0;
    };
    return n;
}

declare func[stmt_eval()] return[ptr] {
    op set[G_idx] += 1;
    expr[n] = mk[48, 8];
    mut expr[t] = tok[];
    expr[ty] = ttype[t];
    if[ty >= 35 && ty <= 39] {
        // eval num/sym/void/any/bool <call>
        eval dw_set[n, 4, ty];
        op set[G_idx] += 1;
        op set[t] = tok[];
    };
    if[is_word_token[t] == 0] {
        eval set_exp[X_IDENT];
        return 0;
    };
    op set[qword[n + 24]] = qword[t + 16];
    op set[G_idx] += 1;
    op set[t] = tok[];
    if[ttype[t] == T_DOT || ttype[t] == 101] {
        if[ttype[t] == 101] {
            op set[qword[G_dcolon]] = 1;
        };
        op set[qword[n + 16]] = qword[n + 24];
        op set[qword[n + 24]] = 0;
        op set[G_idx] += 1;
        op set[t] = tok[];
        if[is_word_token[t] == 0] {
            eval set_exp[X_IDENT];
            return 0;
        };
        op set[qword[n + 24]] = qword[t + 16];
        op set[G_idx] += 1;
        op set[t] = tok[];
    };
    if[ttype[t] == T_LBRACK] {
        op set[G_idx] += 1;
        if[parse_call_groups[n, 8, 32] == 0] {
            return 0;
        };
    };
    if[expect[T_SEMI, X_SEMI] == 0] {
        return 0;
    };
    return n;
}

// limit[init][cond][step] { body }; an assignment slot is name (op)= v
declare func[stmt_limit()] return[ptr] {
    op set[G_idx] += 1;
    expr[n] = mk[56, 9];
    limit[slot = 0][slot < 3][slot += 1] {
        if[ttype[tok[]] != T_LBRACK] {
            break;
        };
        op set[G_idx] += 1;
        expr[t] = tok[];
        if[ttype[t] == T_RBRACK] {
            op set[G_idx] += 1;
        } else {
            mut expr[e] = 0;
            mut expr[assign] = 0;
            if[ttype[t] == T_IDENT] {
                if[G_idx + 1 < G_cnt] {
                    op set[assign] = is_assign_op[type_at[G_idx + 1]];
                };
            };
            if[assign != 0] {
                expr[nx] = G_toks + (G_idx + 1) * 24;
                expr[name] = qword[t + 16];
                expr[opk] = qword[nx] & 4294967295;
                expr[ol] = qword[nx] >> 32;
                expr[oc] = qword[nx + 8] & 4294967295;
                op set[G_idx] += 2;
                expr[rhs] = parse_expression[];
                op set[e] = mk[40, 37 | (opk << 32)];
                op set[qword[e + 16]] = name;
                op set[qword[e + 24]] = rhs;
                op set[qword[e + 32]] = ol | (oc << 32);
            } else {
                op set[e] = parse_expression[];
            };
            if[expect[T_RBRACK, X_RBRACK] == 0] {
                return 0;
            };
            if[slot == 0] {
                op set[qword[n + 16]] = e;
            } elif[slot == 1] {
                op set[qword[n + 40]] = e;
            } else {
                op set[qword[n + 48]] = e;
            };
        };
    };
    op set[qword[n + 24]] = parse_block[];
    op set[qword[n + 32]] = G_pbc;
    return n;
}

// pred[type][guard] -> { body } (cursor at 'pred')
declare func[stmt_pred()] return[ptr] {
    op set[G_idx] += 1;
    expr[n] = mk[40, 11];
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    if[ttype[tok[]] == T_RBRACK] {
        eval set_exp[X_TYPE];
        return 0;
    };
    eval parse_type[];
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    op set[qword[n + 16]] = parse_expression[];
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[expect[T_ARROW, X_ARROW] == 0] {
        return 0;
    };
    op set[qword[n + 24]] = parse_block[];
    op set[qword[n + 32]] = G_pbc;
    return n;
}

declare func[stmt_base()] return[ptr] {
    op set[G_idx] += 1;
    expr[n] = mk[48, 10];
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    expr[name] = expect_ident[];
    if[name == 0] {
        return 0;
    };
    op set[qword[n + 16]] = name;
    if[expect[T_ARROW, X_ARROW] == 0] {
        return 0;
    };
    op set[qword[n + 24]] = parse_expression[];
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    op set[qword[n + 32]] = parse_block[];
    op set[qword[n + 40]] = G_pbc;
    return n;
}

// name -> { body }  /  !name[guard] -> { body }
declare func[stmt_pred_arm(negated[int])] return[ptr] {
    if[negated != 0] {
        op set[G_idx] += 1;
    };
    expr[n] = mk[40, 11 | (negated << 32)];
    if[negated == 0] {
        op set[qword[n + 8]] = qword[tok[] + 16];
        op set[G_idx] += 1;
        if[ttype[tok[]] != T_ARROW] {
            return 0;
        };
        op set[G_idx] += 1;
    } else {
        expr[name] = expect_ident[];
        if[name == 0] {
            return 0;
        };
        op set[qword[n + 8]] = name;
        if[expect[T_LBRACK, X_LBRACK] == 0] {
            return 0;
        };
        op set[qword[n + 16]] = parse_expression[];
        if[expect[T_RBRACK, X_RBRACK] == 0] {
            return 0;
        };
        if[expect[T_ARROW, X_ARROW] == 0] {
            return 0;
        };
    };
    op set[qword[n + 24]] = parse_block[];
    op set[qword[n + 32]] = G_pbc;
    return n;
}

// if[c] { } elif[c] { } else { }: the first node, or 0 after reporting
declare func[parse_if_stmt()] return[ptr] {
    expr[first] = mk[48, 44];
    mut expr[cur] = first;
    op set[G_idx] += 1;
    mut expr[ok] = 1;
    limit[][][] {
        if[expect[T_LBRACK, X_LBRACK] == 0] {
            op set[ok] = 0;
            break;
        };
        op set[qword[cur + 16]] = parse_expression[];
        if[expect[T_RBRACK, X_RBRACK] == 0] {
            op set[ok] = 0;
            break;
        };
        op set[qword[cur + 24]] = parse_block[];
        op set[qword[cur + 32]] = G_pbc;
        expr[ty] = ttype[tok[]];
        if[ty != 95 && ty != 96] {
            return first;
        };
        expr[arm] = mk[48, 44];
        op set[qword[cur + 40]] = arm;
        op set[cur] = arm;
        op set[G_idx] += 1;
        if[ty == 96] {
            op set[qword[arm + 24]] = parse_block[];
            op set[qword[arm + 32]] = G_pbc;
            return first;
        };
    };
    eval report_parse_error[];
    return 0;
}

// match[d] { [v, a..b] if [g] { } ; [] { } }: the node, or 0 after reporting
declare func[parse_match_stmt()] return[ptr] {
    expr[t] = G_tok;
    expr[line] = qword[t] >> 32;
    expr[col] = qword[t + 8] & 4294967295;
    expr[m] = mk[64, 45];
    op set[qword[m + 56]] = line | (col << 32);
    op set[G_idx] += 1;
    mut expr[ok] = 0;
    if[expect[T_LBRACK, X_LBRACK]] {
        op set[qword[m + 16]] = parse_expression[];
        if[expect[T_RBRACK, X_RBRACK]] {
            if[expect[T_LBRACE, X_LBRACE]] {
                op set[ok] = 1;
            };
        };
    };
    if[ok == 0] {
        eval report_parse_error[];
        return 0;
    };
    expr[cases] = ast_alloc[3200];
    mut expr[cc] = 0;
    limit[][ttype[tok[]] != T_RBRACE][] {
        if[expect[T_LBRACK, X_LBRACK] == 0] {
            eval report_parse_error[];
            return 0;
        };
        if[ttype[tok[]] == T_RBRACK] {
            // default arm: must be last
            op set[G_idx] += 1;
            op set[qword[m + 40]] = parse_block[];
            op set[qword[m + 48]] = G_pbc;
            if[ttype[tok[]] == T_SEMI] {
                op set[G_idx] += 1;
            };
            if[ttype[tok[]] != T_RBRACE] {
                eval set_exp[X_MATCH_LAST];
                eval report_parse_error[];
                return 0;
            };
        } else {
            expr[vt] = ast_alloc[800];
            mut expr[vc] = 0;
            limit[][][] {
                mut expr[e] = parse_expression[];
                if[e == 0] {
                    eval set_exp[X_EXPR];
                    eval report_parse_error[];
                    return 0;
                };
                if[ttype[tok[]] == 90] {
                    op set[G_idx] += 1;
                    expr[e2] = parse_expression[];
                    if[e2 == 0] {
                        eval set_exp[X_EXPR];
                        eval report_parse_error[];
                        return 0;
                    };
                    expr[r] = mk[24, 47];
                    op set[qword[r + 8]] = e;
                    op set[qword[r + 16]] = e2;
                    op set[e] = r;
                };
                op set[qword[vt + vc * 8]] = e;
                op set[vc] += 1;
                expr[nt] = ttype[tok[]];
                if[nt == T_COMMA] {
                    op set[G_idx] += 1;
                } elif[nt == T_RBRACK] {
                    break;
                } else {
                    eval set_exp[X_RBRACK];
                    eval report_parse_error[];
                    return 0;
                };
            };
            op set[G_idx] += 1;
            expr[vals] = ast_alloc[vc * 8];
            limit[k = 0][k < vc][k += 1] {
                op set[qword[vals + k * 8]] = qword[vt + k * 8];
            };
            mut expr[guard] = 0;
            if[ttype[tok[]] == 94] {
                op set[G_idx] += 1;
                if[expect[T_LBRACK, X_LBRACK] == 0] {
                    eval report_parse_error[];
                    return 0;
                };
                op set[guard] = parse_expression[];
                if[expect[T_RBRACK, X_RBRACK] == 0] {
                    eval report_parse_error[];
                    return 0;
                };
            };
            expr[body] = parse_block[];
            expr[bc] = G_pbc;
            expr[cs] = mk[56, 46];
            op set[qword[cs + 16]] = vals;
            op set[qword[cs + 24]] = vc;
            op set[qword[cs + 32]] = body;
            op set[qword[cs + 40]] = bc;
            op set[qword[cs + 48]] = guard;
            op set[qword[cases + cc * 8]] = cs;
            op set[cc] += 1;
            if[ttype[tok[]] == T_SEMI] {
                op set[G_idx] += 1;
            };
        };
    };
    op set[G_idx] += 1;
    expr[arr] = ast_alloc[cc * 8];
    limit[k = 0][k < cc][k += 1] {
        op set[qword[arr + k * 8]] = qword[cases + k * 8];
    };
    op set[qword[m + 24]] = arr;
    op set[qword[m + 32]] = cc;
    return m;
}

// { stmt ... }: the body array (count in G_pbc); 0 when there is no '{'
declare func[parse_block()] return[ptr] {
    if[ttype[tok[]] != T_LBRACE] {
        op set[G_pbc] = 0;
        return 0;
    };
    op set[G_idx] += 1;
    // the capacity lives in the slot before the array
    expr[first] = ast_alloc[808];
    op set[qword[first]] = 100;
    mut expr[body] = first + 8;
    mut expr[n] = 0;
    limit[][][] {
        expr[cap] = qword[body - 8];
        if[n >= cap] {
            expr[grown] = ast_alloc[cap * 16 + 8];
            limit[k = 0][k < cap][k += 1] {
                op set[qword[grown + 8 + k * 8]] = qword[body + k * 8];
            };
            op set[qword[grown]] = cap * 2;
            op set[body] = grown + 8;
        };
        mut expr[t] = tok[];
        mut expr[ty] = ttype[t];
        if[ty == 0] {
            eval report_parse_error[];
            break;
        };
        if[ty == T_RBRACE] {
            break;
        };
        mut expr[mutable] = 0;
        if[ty == 21] {
            op set[mutable] = 1;
            op set[G_idx] += 1;
            op set[t] = tok[];
            op set[ty] = ttype[t];
        };
        mut expr[s] = 0;
        // 1: the statement parsed; 0: error (report, end the block);
        // 2: attach s even if 0 (if/match report their own errors);
        // 3: nothing to attach
        mut expr[how] = 1;
        if[ty == 13] {
            op set[s] = stmt_expr_bind[mutable];
        } elif[ty == 20] {
            op set[s] = parse_const_decl[12];
            if[s != 0] {
                if[expect[T_SEMI, X_SEMI] == 0] {
                    op set[s] = 0;
                };
            };
        } elif[ty == 14] {
            op set[s] = stmt_op[];
        } elif[ty == 44] {
            op set[s] = parse_vec_decl[35, 0];
        } elif[ty == 15] {
            op set[s] = stmt_eval[];
        } elif[ty == 16] {
            op set[s] = stmt_pred[];
        } elif[ty == 17] {
            op set[s] = stmt_limit[];
        } elif[ty == 18] {
            op set[s] = stmt_base[];
        } elif[ty == 24] {
            // halt;
            op set[s] = mk[48, 7];
            op set[qword[s + 16]] = qword[t + 16];
            op set[G_idx] += 1;
            if[expect[T_SEMI, X_SEMI] == 0] {
                op set[s] = 0;
            };
        } elif[ty == 23] {
            // return [v];
            op set[s] = mk[24, 38];
            op set[G_idx] += 1;
            if[ttype[tok[]] != T_SEMI] {
                op set[qword[s + 8]] = parse_expression[];
            };
            if[expect[T_SEMI, X_SEMI] == 0] {
                op set[s] = 0;
            };
        } elif[ty == 93] {
            op set[s] = mk[16, 43];
            op set[G_idx] += 1;
            if[expect[T_SEMI, X_SEMI] == 0] {
                op set[s] = 0;
            };
        } elif[ty == 94] {
            op set[s] = parse_if_stmt[];
            op set[how] = 2;
        } elif[ty == 102] {
            op set[s] = parse_match_stmt[];
            op set[how] = 2;
        } elif[ty == 85] {
            op set[s] = stmt_pred_arm[1];
        } elif[ty == T_IDENT && type_at[G_idx + 1] == T_ARROW] {
            op set[s] = stmt_pred_arm[0];
        } elif[ty == T_SEMI] {
            op set[G_idx] += 1;
            op set[how] = 3;
        } else {
            // a trailing expression is the block's implicit return value
            expr[e] = parse_expression[];
            if[e != 0] {
                if[ttype[tok[]] != T_RBRACE] {
                    eval set_exp[X_SEMI];
                } else {
                    op set[s] = mk[16, 39];
                    op set[qword[s + 8]] = e;
                };
            };
        };
        if[how == 1 && s == 0] {
            eval report_parse_error[];
            break;
        };
        if[how != 3] {
            op set[qword[body + n * 8]] = s;
            op set[n] += 1;
        };
    };
    op set[G_idx] += 1;
    op set[G_pbc] = n;
    return body;
}

// ── declarations ────────────────────────────────────────────────────────

// (p[type], q, ...) param list (cursor at '('); params stored in d at
// +24 (array) / +32 (count). typed: params may carry [type]. 0 on error.
declare func[parse_params(d[ptr], typed[int])] return[int] {
    op set[G_idx] += 1;
    expr[arr] = ast_alloc[400];
    op set[qword[d + 24]] = arr;
    limit[][][] {
        expr[t] = tok[];
        if[ttype[t] == T_RPAREN] {
            break;
        };
        if[ttype[t] != T_IDENT] {
            eval set_exp[X_IDENT];
            return 0;
        };
        expr[p] = mk[32, 32];
        op set[qword[p + 16]] = qword[t + 16];
        op set[qword[arr + qword[d + 32] * 8]] = p;
        op set[qword[d + 32]] = qword[d + 32] + 1;
        op set[G_idx] += 1;
        if[typed != 0 && ttype[tok[]] == T_LBRACK] {
            op set[G_idx] += 1;
            if[ttype[tok[]] == T_RBRACK] {
                eval set_exp[X_TYPE];
                return 0;
            };
            op set[qword[p + 24]] = parse_type[];
            if[expect[T_RBRACK, X_RBRACK] == 0] {
                return 0;
            };
        };
        if[ttype[tok[]] == T_COMMA] {
            op set[G_idx] += 1;
        };
    };
    op set[G_idx] += 1;
    return 1;
}

// op[name(params)] = @asm { ... } / = expr / { block } ; (cursor at 'op')
declare func[parse_op_decl()] return[ptr] {
    op set[G_idx] += 1;
    expr[n] = mk[56, 5];
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    expr[name] = expect_ident[];
    if[name == 0] {
        return 0;
    };
    op set[qword[n + 16]] = name;
    if[ttype[tok[]] == T_LPAREN] {
        if[parse_params[n, 1] == 0] {
            return 0;
        };
    };
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    expr[ty] = ttype[tok[]];
    if[ty == T_LBRACE] {
        op set[qword[n + 40]] = parse_block[];
        op set[qword[n + 48]] = G_pbc;
    } elif[ty == T_EQ] {
        op set[G_idx] += 1;
        if[ttype[tok[]] == 60] {
            // @asm { raw text }: the body spans the source between the
            // first token after '{' and the closing '}'
            op set[G_idx] += 1;
            if[ttype[tok[]] != T_IDENT] {
                eval set_exp[X_IDENT];
                return 0;
            };
            op set[G_idx] += 1;
            if[expect[T_LBRACE, X_LBRACE] == 0] {
                return 0;
            };
            expr[a] = mk[32, 27];
            op set[qword[a + 16]] = qword[tok[] + 16];
            limit[][][] {
                expr[at] = tok[];
                if[ttype[at] == 0] {
                    eval set_exp[X_EOF];
                    return 0;
                };
                if[ttype[at] == T_RBRACE] {
                    break;
                };
                op set[G_idx] += 1;
            };
            op set[qword[a + 24]] = qword[G_tok + 16] - qword[a + 16];
            op set[G_idx] += 1;
            op set[qword[n + 40]] = a;
        } else {
            op set[qword[n + 40]] = parse_expression[];
        };
    } else {
        eval set_exp[X_EQ];
        return 0;
    };
    if[expect[T_SEMI, X_SEMI] == 0] {
        return 0;
    };
    return n;
}

// func[name(params)]() return[type] { body } (cursor at 'func'). in_store:
// a store member (never extern, no trailing `return` marker, and the
// return type may be empty).
declare func[parse_func_decl(in_store[int])] return[ptr] {
    op set[G_idx] += 1;
    expr[n] = mk[80, 4];
    if[in_store == 0] {
        op set[qword[n + 72]] = G_ext_pend;
        op set[G_ext_pend] = 0;
    };
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    expr[name] = expect_ident[];
    if[name == 0] {
        return 0;
    };
    op set[qword[n + 16]] = name;
    if[ttype[tok[]] == T_LPAREN] {
        if[parse_params[n, 1] == 0] {
            return 0;
        };
    };
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[ttype[tok[]] == T_LPAREN] {
        // func[main]() spelling
        op set[G_idx] += 1;
        if[expect[T_RPAREN, X_RPAREN] == 0] {
            return 0;
        };
    };
    if[ttype[tok[]] == 23] {
        op set[G_idx] += 1;
        if[expect[T_LBRACK, X_LBRACK] == 0] {
            return 0;
        };
        if[in_store == 0 && ttype[tok[]] == T_RBRACK] {
            eval set_exp[X_TYPE];
            return 0;
        };
        eval tok[];
        op set[qword[n + 40]] = parse_type[];
        if[expect[T_RBRACK, X_RBRACK] == 0] {
            return 0;
        };
    };
    if[qword[n + 72] == 1] {
        // extern: no body
        if[ttype[tok[]] == T_SEMI] {
            op set[G_idx] += 1;
        };
        return n;
    };
    op set[qword[n + 48]] = parse_block[];
    op set[qword[n + 56]] = G_pbc;
    if[in_store == 0 && ttype[tok[]] == 23] {
        // trailing `return` marks the function recursive
        op set[qword[n + 64]] = 1;
        op set[G_idx] += 1;
    };
    return n;
}

// a store field: [public|private] [mut] (type | var) [name] [= v];
declare func[parse_field(t0[ptr])] return[ptr] {
    mut expr[t] = t0;
    expr[f] = mk[32, 30];
    mut expr[flags] = 0;
    if[ttype[t] == 97] {
        op set[flags] = 2;
        op set[G_idx] += 1;
        op set[t] = tok[];
    } elif[ttype[t] == 98] {
        op set[G_idx] += 1;
        op set[t] = tok[];
    };
    if[ttype[t] == 21] {
        op set[flags] |= 1;
        op set[G_idx] += 1;
        op set[t] = tok[];
    };
    eval dw_set[f, 4, flags];
    if[ttype[t] == 22] {
        op set[G_idx] += 1;
    } else {
        op set[qword[f + 8]] = parse_type[];
    };
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 0;
    };
    expr[name] = expect_ident[];
    if[name == 0] {
        return 0;
    };
    op set[qword[f + 16]] = name;
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 0;
    };
    if[ttype[tok[]] == T_EQ] {
        op set[G_idx] += 1;
        op set[qword[f + 24]] = parse_expression[];
    };
    if[expect[T_SEMI, X_SEMI] == 0] {
        return 0;
    };
    return f;
}

// store[name] { members } (cursor at 'store'); 1 on error
declare func[parse_store(prog[ptr])] return[int] {
    expr[n] = mk[40, 3];
    op set[G_idx] += 1;
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 1;
    };
    expr[nt] = tok[];
    if[is_word_token[nt] == 0] {
        eval set_exp[X_IDENT];
        return 1;
    };
    op set[qword[n + 16]] = qword[nt + 16];
    op set[G_idx] += 1;
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 1;
    };
    if[expect[T_LBRACE, X_LBRACE] == 0] {
        return 1;
    };
    expr[fields] = ast_alloc[800];
    op set[qword[n + 24]] = fields;
    limit[][][] {
        mut expr[t] = tok[];
        expr[ty] = ttype[t];
        if[ty == T_RBRACE] {
            break;
        };
        if[ty == 0] {
            eval set_exp[X_RBRACE];
            return 1;
        };
        mut expr[m] = 0;
        mut expr[skip] = 0;
        if[ty == 10] {
            // declare op / declare func
            op set[G_idx] += 1;
            expr[dty] = ttype[tok[]];
            if[dty == 14] {
                op set[m] = parse_op_decl[];
            } elif[dty == 11] {
                op set[m] = parse_func_decl[1];
            } else {
                op set[G_idx] += 1;
                op set[skip] = 1;
            };
        } else {
            mut expr[pub_vec] = 0;
            mut expr[mut_const] = 0;
            if[ty == 97 && G_idx + 1 < G_cnt] {
                op set[pub_vec] = type_at[G_idx + 1] == 44;
            };
            if[ty == 21 && G_idx + 1 < G_cnt] {
                op set[mut_const] = type_at[G_idx + 1] == 20;
            };
            if[pub_vec != 0] {
                op set[G_idx] += 1;
                eval tok[];
                op set[m] = parse_vec_decl[35 | (2 << 32), prog];
            } elif[ty == 44] {
                op set[m] = parse_vec_decl[35, prog];
            } elif[mut_const != 0] {
                op set[G_idx] += 1;
                eval tok[];
                op set[m] = parse_const_decl[12 | (1 << 32)];
                if[m != 0] {
                    if[expect[T_SEMI, X_SEMI] == 0] {
                        op set[m] = 0;
                    };
                };
            } elif[ty == 20] {
                op set[m] = parse_const_decl[12];
                if[m != 0] {
                    if[expect[T_SEMI, X_SEMI] == 0] {
                        op set[m] = 0;
                    };
                };
            } else {
                op set[m] = parse_field[t];
            };
        };
        if[skip == 0] {
            if[m == 0] {
                return 1;
            };
            op set[qword[fields + qword[n + 32] * 8]] = m;
            op set[qword[n + 32]] = qword[n + 32] + 1;
        };
    };
    op set[G_idx] += 1;
    return attach[prog, n, 1];
}

// use[a.b.c as x]; (cursor at 'use'); 1 on error
declare func[parse_use(prog[ptr])] return[int] {
    expr[n] = mk[40, 2];
    expr[path] = ast_alloc[80];
    op set[qword[n + 16]] = path;
    op set[G_idx] += 1;
    if[ttype[tok[]] != T_LBRACK] {
        return 1;
    };
    op set[G_idx] += 1;
    limit[][][] {
        expr[t] = tok[];
        if[is_word_token[t] == 0] {
            return 1;
        };
        expr[c] = qword[n + 24];
        op set[qword[path + c * 8]] = qword[t + 16];
        op set[qword[n + 24]] = c + 1;
        if[c + 1 >= 4] {
            eval set_exp[X_NS_DEPTH];
            return 1;
        };
        op set[G_idx] += 1;
        if[ttype[tok[]] != T_DOT] {
            break;
        };
        op set[G_idx] += 1;
    };
    if[ttype[tok[]] == 31] {
        op set[G_idx] += 1;
        expr[a] = tok[];
        if[is_word_token[a] == 0] {
            return 1;
        };
        op set[qword[n + 32]] = qword[a + 16];
        op set[G_idx] += 1;
    };
    if[ttype[tok[]] != T_RBRACK] {
        return 1;
    };
    op set[G_idx] += 1;
    if[ttype[tok[]] != T_SEMI] {
        eval set_exp[X_SEMI];
        return 1;
    };
    op set[G_idx] += 1;
    if[attach[prog, n, 1]] {
        return 1;
    };
    // `public use` inside a module re-exports the imported module
    expr[pub] = G_pend_pub;
    op set[G_pend_pub] = 0;
    op set[G_pend_priv] = 0;
    if[pub != 0 && G_cur_mod != 0 && qword[n + 24] > 0] {
        eval reexport_register[qword[path + (qword[n + 24] - 1) * 8], G_cur_mod];
    };
    return 0;
}

// declare pred[type][name(params)] = expr; (cursor at 'pred'); 1 on error
declare func[parse_pred_decl(prog[ptr])] return[int] {
    op set[G_idx] += 1;
    expr[n] = mk[56, 13];
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 1;
    };
    if[ttype[tok[]] == T_RBRACK] {
        eval set_exp[X_TYPE];
        return 1;
    };
    op set[qword[n + 16]] = parse_type[];
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 1;
    };
    if[expect[T_LBRACK, X_LBRACK] == 0] {
        return 1;
    };
    expr[name] = expect_ident[];
    if[name == 0] {
        return 1;
    };
    op set[qword[n + 24]] = name;
    if[ttype[tok[]] == T_LPAREN] {
        // params at +32/+40 (no type annotations)
        op set[G_idx] += 1;
        expr[arr] = ast_alloc[400];
        op set[qword[n + 32]] = arr;
        limit[][][] {
            expr[t] = tok[];
            if[ttype[t] == T_RPAREN] {
                break;
            };
            if[ttype[t] != T_IDENT] {
                eval set_exp[X_IDENT];
                return 1;
            };
            expr[p] = mk[32, 32];
            op set[qword[p + 16]] = qword[t + 16];
            op set[qword[arr + qword[n + 40] * 8]] = p;
            op set[qword[n + 40]] = qword[n + 40] + 1;
            op set[G_idx] += 1;
            if[ttype[tok[]] == T_COMMA] {
                op set[G_idx] += 1;
            };
        };
        op set[G_idx] += 1;
    };
    if[expect[T_RBRACK, X_RBRACK] == 0] {
        return 1;
    };
    if[expect[T_EQ, X_EQ] == 0] {
        return 1;
    };
    op set[qword[n + 48]] = parse_expression[];
    if[expect[T_SEMI, X_SEMI] == 0] {
        return 1;
    };
    return attach[prog, n, 1];
}

// top-level expr[name] = v; (a mutable global)
declare func[parse_expr_top(prog[ptr])] return[int] {
    expr[n] = stmt_expr_bind[1];
    if[n == 0] {
        return 1;
    };
    return attach[prog, n, 1];
}

declare func[parse_const_top(prog[ptr])] return[int] {
    expr[n] = parse_const_decl[12];
    if[n == 0] {
        return 1;
    };
    // fold const-foldable initializers (1 << 13, 255 & ~15, other consts)
    expr[v] = qword[n + 32];
    if[v != 0] {
        expr[vty] = qword[v] & 4294967295;
        if[vty == 20 || vty == 21 || vty == 25] {
            op set[qword[n + 32]] = fold[v, prog];
        };
    };
    if[expect[T_SEMI, X_SEMI] == 0] {
        return 1;
    };
    return attach[prog, n, 1];
}

declare func[parse_vec_top(prog[ptr])] return[int] {
    expr[n] = parse_vec_decl[35, prog];
    if[n == 0] {
        return 1;
    };
    return attach[prog, n, 1];
}

// declare func / extern func / op / pred (cursor at 'declare' or 'extern')
declare func[parse_declare(prog[ptr], is_extern[int])] return[int] {
    op set[G_idx] += 1;
    mut expr[ty] = ttype[tok[]];
    mut expr[ext] = is_extern;
    if[ext == 0 && ty == 111] {
        op set[ext] = 1;
        op set[G_idx] += 1;
        op set[ty] = ttype[tok[]];
    };
    if[ext != 0] {
        op set[G_ext_pend] = 1;
        if[ty != 11] {
            eval set_exp[X_IDENT];
            return 1;
        };
    };
    if[ty == 11] {
        expr[n] = parse_func_decl[0];
        if[n == 0] {
            return 1;
        };
        return attach[prog, n, 1];
    };
    if[ty == 14] {
        expr[n] = parse_op_decl[];
        if[n == 0] {
            return 1;
        };
        // ops are never module decls
        return attach[prog, n, 0];
    };
    if[ty == 16] {
        return parse_pred_decl[prog];
    };
    op set[G_idx] += 1;
    return 0;
}

declare func[parse_tokens(toks[ptr], cnt[int])] return[ptr] {
    op set[G_toks] = toks;
    op set[G_cnt] = cnt;
    op set[G_idx] = 0;
    eval parser_init[];
    eval zork_note_epoch[0];
    expr[prog] = mk[32, 1];
    op set[qword[prog + 16]] = ast_alloc[3200];
    limit[][][] {
        expr[t] = tok[];
        expr[ty] = ttype[t];
        if[ty == 0] {
            break;
        };
        mut expr[err] = 0;
        if[ty == 19] {
            op set[err] = parse_use[prog];
        } elif[ty == 12] {
            op set[err] = parse_store[prog];
        } elif[ty == 10] {
            op set[err] = parse_declare[prog, 0];
        } elif[ty == 111] {
            op set[err] = parse_declare[prog, 1];
        } elif[ty == 20] {
            op set[err] = parse_const_top[prog];
        } elif[ty == 13] {
            op set[err] = parse_expr_top[prog];
        } elif[ty == 44] {
            op set[err] = parse_vec_top[prog];
        } elif[ty == 200] {
            // module marker: the following tokens come from another file
            expr[src] = qword[t] >> 32;
            op set[G_src_id] = src;
            eval zork_use_source[src];
            eval zork_note_epoch[src];
            expr[md] = qword[t + 16];
            op set[G_cur_mod] = md;
            if[md != 0 && qword[G_ncnt] < 64] {
                op set[qword[G_names + qword[G_ncnt] * 8]] = md;
                op set[qword[G_ncnt]] = qword[G_ncnt] + 1;
            };
            op set[G_idx] += 1;
        } elif[ty == 98] {
            op set[G_pend_priv] = 1;
            op set[G_pend_pub] = 0;
            op set[G_idx] += 1;
        } elif[ty == 97 || ty == 99] {
            op set[G_pend_pub] = 1;
            op set[G_pend_priv] = 0;
            op set[G_idx] += 1;
        } else {
            op set[G_pend_priv] = 0;
            op set[G_pend_pub] = 0;
            op set[G_idx] += 1;
        };
        if[err != 0] {
            eval report_parse_error[];
            break;
        };
    };
    return prog;
}
