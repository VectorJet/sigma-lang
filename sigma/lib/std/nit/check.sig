/*
 * nit/check — sigc nit's lints over a checked program (book 27.13).
 *
 *   nit_override[arg]          a -A / -W / -D flag: "name=level"
 *   nit_check[p]               lint the root module of a program checked by
 *                              std::syntax; 1 when a lint at deny level
 *                              fired (or [nit] is invalid)
 *
 * The lints read the program only through std::syntax (the frontend as a
 * library): kinds, roles, operators, types, declarations, spans and edits.
 * Nodes are held as their handle ids (Node.id) so the walks stay simple
 * loops; nd[x] turns one back into a Node. Strings from the facade are views
 * into the source, so a name's text is (pointer, length) as before.
 *
 * The walk visits every function and op of the root module (imports are
 * linted where they are the root). A lint reports through Zork under its own
 * code, N001.., with its name as the badge. @nit allow[lint, ..., "reason"]
 * before a function leaves the named lints (or groups) alone inside it.
 */

use[
    buf_cstr,
    buf_cstr_copy,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_at,
    byte_of,
    cat2,
    cat3,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    err_cstr,
    fe_cstr_of,
    mem_eq,
    range_is,
    vec_at,
    vec_len,
    vec_new,
    vec_push,
    from std::nit::raw
];
use[std::alloc::heap];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::syntax];
use[
    nit_code,
    nit_count,
    nit_group_name,
    nit_level,
    nit_level_of,
    nit_lookup,
    nit_max_cc,
    nit_max_nesting,
    nit_max_params,
    nit_name,
    nit_set,
    nit_unsafe_allowed,
    nit_unsafe_count,
    nit_unsafe_entry,
    from std::nit::table
];
use[nit_init from std::nit::lints];

// ── the facade, on handle ids ─────────────────────────────────────────

// a name the compiler generates (__sigma_ ...): never a user's import to remove
func generated_name[p: i64, n: i64] return[bool] {
    expr prefix: cstr = "__sigma_";
    if[n < 8] {
        return false;
    };
    return mem_eq[p, 8, prefix, 8] == 1;
}

func nd[x: i64] return[syntax::Node] {
    return syntax::Node[id = x];
}

func nk[x: i64] return[syntax::Kind] {
    return nd[x].kind[];
}

func kid[x: i64, r: syntax::Role] return[i64] {
    return nd[x].child[r].id;
}

func first[x: i64, r: syntax::Role] return[i64] {
    return nd[x].first[r].id;
}

func node_next[x: i64] return[i64] {
    return nd[x].next[].id;
}

func sdata[s: str] return[i64] {
    if[s.len == 0] {
        return 0;
    };
    @unsafe {
        return bitcast[s.data, i64];
    };
}

// a node's name as (pointer, length)
func name_p[x: i64] return[i64] {
    return sdata[nd[x].name[]];
}

func name_n[x: i64] return[i64] {
    return nd[x].name[].len as i64;
}

// a literal as written, as (pointer, length)
func lit_p[x: i64] return[i64] {
    return sdata[nd[x].literal[]];
}

func lit_n[x: i64] return[i64] {
    return nd[x].literal[].len as i64;
}

func op_of[x: i64] return[syntax::Op] {
    return nd[x].operator[];
}

func call_of[x: i64] return[syntax::CallKind] {
    return nd[x].call_kind[];
}

func flags_of[x: i64] return[syntax::Flags] {
    return nd[x].flags[];
}

// a statement block (not a block used as a value: that holds a Body)
func is_stmt_block[x: i64] return[bool] {
    expr k = nk[x];
    return (k == syntax::Kind.Block || k == syntax::Kind.UnsafeBlock) && kid[x, syntax::Role.Body] == 0;
}

func is_block[x: i64] return[bool] {
    expr k = nk[x];
    return k == syntax::Kind.Block || k == syntax::Kind.UnsafeBlock;
}

// the one child the old walk reached as slot a: a statement's value, a
// unary form's operand, a block value's body
func sole[x: i64] return[i64] {
    expr k = nk[x];
    if[k == syntax::Kind.Return || k == syntax::Kind.ExprStmt] {
        return kid[x, syntax::Role.Value];
    };
    if[k == syntax::Kind.Defer || k == syntax::Kind.Comptime || is_block[x]] {
        return kid[x, syntax::Role.Body];
    };
    if[k == syntax::Kind.Addr || k == syntax::Kind.Try || k == syntax::Kind.Unary || k == syntax::Kind.Deref || k == syntax::Kind.As] {
        return kid[x, syntax::Role.Operand];
    };
    return 0;
}

func is_sole_kind[x: i64] return[bool] {
    expr k = nk[x];
    return k == syntax::Kind.Return || k == syntax::Kind.ExprStmt || k == syntax::Kind.Defer || k == syntax::Kind.Comptime
        || k == syntax::Kind.Addr || k == syntax::Kind.Try || (is_block[x] && kid[x, syntax::Role.Body] != 0);
}

// a set's or binding's value
func value_of[x: i64] return[i64] {
    expr k = nk[x];
    if[k == syntax::Kind.Set || k == syntax::Kind.Bind || k == syntax::Kind.Const] {
        return kid[x, syntax::Role.Value];
    };
    return 0;
}

func ty_of[x: i64] return[syntax::Type] {
    return nd[x].ty[];
}

const NL_ALLOW: i64 = 0;
const NL_DENY: i64  = 2;

const L_EQ_OP: i64           = 0;
const L_SELF_ASSIGN: i64     = 1;
const L_ABSURD: i64          = 2;
const L_EMPTY_IF: i64        = 3;
const L_CONST_COND: i64      = 4;
const L_PRINT_PAIR: i64      = 5;
const L_BOOL_CMP: i64        = 6;
const L_NEEDLESS_BOOL: i64   = 7;
const L_COLLAPSIBLE: i64     = 8;
const L_NEEDLESS_RET: i64    = 9;
const L_PARAMS: i64          = 10;
const L_INFINITE: i64        = 11;
const L_DOCS: i64            = 12;
const L_REDUNDANT_ELSE: i64  = 13;
const L_UNDOC_UNSAFE: i64    = 14;
const L_PUB_UNSAFE: i64      = 15;
const L_PRECEDENCE: i64      = 16;
const L_CONST_OVERFLOW: i64  = 17;
const L_FFI_SIZE: i64        = 18;
const L_UNREACHABLE: i64     = 19;
const L_SHADOW_PTR: i64      = 20;
const L_FFI_UNCHECKED: i64   = 21;
const L_UNFREED: i64         = 22;
const L_NULL_UNGUARDED: i64  = 23;
const L_ASM_SAVED: i64       = 24;
const L_LARGE_COPY: i64      = 25;
const L_ALLOC_LOOP: i64      = 26;
const L_REDUNDANT_CAST: i64  = 27;
const L_C_IDIOM: i64         = 28;
const L_UNUSED_BINDING: i64  = 29;
const L_UNUSED_IMPORT: i64   = 30;
const L_MAGIC: i64           = 31;
const L_CYCLOMATIC: i64      = 32;
const L_GUARD_CLAUSE: i64    = 33;
const L_NEEDLESS_UNSAFE: i64 = 34;
const L_RAW_OFFSET: i64      = 35;
const L_DEEP_NESTING: i64    = 36;

mut G_over: i64      = 0; // the flags' "name=level", in order
mut G_deny_warn: i64 = 0; // --deny-warnings
mut G_fallow: i64    = 0; // the names @nit allow[...] gives the current function
mut G_path: i64      = 0;
mut G_elif: i64      = 0; // the if being walked as another if's elif
mut G_incond: i64    = 0; // inside an if / limit / guard condition
mut G_loop: i64      = 0; // inside a loop body
mut G_branch: i64    = 0; // inside an if / match branch within that loop
mut G_cc: i64        = 0; // the current function's decision points
mut G_ininit: i64    = 0; // inside a binding's or constant's initializer
mut G_src: i64       = 0; // the root's text
mut G_srclen: i64    = 0;
mut G_prog: i64      = 0; // the Program's handle

export func nit_override[arg: i64] {
    if[G_over == 0] {
        set G_over = vec_new[];
    };
    vec_push[G_over, cstr_at[arg]];
}

// 1 when the lint is off here: its level, or the function's @nit allow
func quiet[l: i64] return[i64] {
    if[nit_level[l] == NL_ALLOW] {
        return 1;
    };
    mut i: i64 = 0;
    limit[i < vec_len[G_fallow]][i +%= 1] {
        expr a = vec_at[G_fallow, i];
        if[cstr_eq[a, nit_name[l]] == 1 || cstr_eq[a, nit_group_name[l]] == 1 || cstr_eq[a, "all"] == 1] {
            return 1;
        };
    };
    return 0;
}

// 1 when lint l reports at pos: its level, the function's @nit allow, and a
// `// nit:ignore[name, ...] reason` line directly above (names, groups or
// all, in [ ] or ( ))
func on_at[l: i64, pos: i64] return[i64] {
    if[quiet[l] == 1] {
        return 0;
    };
    if[find_line[(pos >> 24) -% 1] == 1 && line_starts["// nit:ignore"] == 1] {
        mut q: i64 = G_ls +% 13;
        if[q < G_le && (byte_of[q] == 91 || byte_of[q] == 40)] {
            set q +%= 1;
            limit[q < G_le && byte_of[q] != 93 && byte_of[q] != 41] {
                limit[q < G_le && (byte_of[q] == 32 || byte_of[q] == 44)][q +%= 1] {};
                expr s = q;
                limit[q < G_le && byte_of[q] != 32 && byte_of[q] != 44 && byte_of[q] != 93 && byte_of[q] != 41][q +%= 1] {};
                if[q > s] {
                    expr w = fe_cstr_of[s, q -% s];
                    if[cstr_eq[w, nit_name[l]] == 1 || cstr_eq[w, nit_group_name[l]] == 1 || cstr_eq[w, "all"] == 1] {
                        return 0;
                    };
                };
            };
        };
    };
    return 1;
}

// a node's packed position, line << 24 | column
func pos_of_node[n: i64] return[i64] {
    expr x = nd[n];
    return (x.line[] << 24) | x.column[];
}

func on[l: i64, n: i64] return[i64] {
    if[nd[n].generated[]] {
        // generated code (book 22.15): the generator's author did not
        // write this instance; the template is linted where it is written
        return 0;
    };
    return on_at[l, pos_of_node[n]];
}

// ── reports and edits ─────────────────────────────────────────────────

mut G_edits: array[vector[syntax::Edit], 1];
mut G_edits_on: bool = false;

func edits[] return[vector[syntax::Edit]] {
    if[!G_edits_on] {
        set G_edits[0] = vector_new[syntax::Edit][heap::default_allocator[]];
        set G_edits_on = true;
    };
    return G_edits[0];
}

func add_edit[e: syntax::Edit] {
    mut v = edits[];
    match v.push[e] {
        Ok[x] => {},
        Err[er] => { panic["nit: out of memory"]; },
    };
    set G_edits[0] = v;
}

// replace [p, e) of the root's text (pointers into it) with text
func edit_range[p: i64, e: i64, text_text: cstr] {
    expr t = cstr_addr[text_text];
    @unsafe {
        add_edit[syntax::Edit[
            span = syntax::Span[
                start = p -% G_src,
                end = e -% G_src,
            ],
            replacement = view[bitcast[t, ptr[u8]], cstr_len[text_text]] as str,
        ]];
    };
}

// remove statement s: the whole line when nothing else is on it
func edit_delete_stmt[s: i64] {
    add_edit[syntax::delete_stmt[nd[s]]];
}

func cview[p: i64] return[str] {
    if[p == 0] {
        return "";
    };
    @unsafe {
        return view[bitcast[p, ptr[u8]], cstr_len[cstr_at[p]]] as str;
    };
}

// a byte offset in the root text from a packed position
func off_of_pos[pos: i64] return[i64] {
    if[find_line_raw[pos >> 24] == 0] {
        return 0;
    };
    return G_lraw +% (pos & 16777215) -% 1 -% G_src;
}

// report lint l at pos: its code, its badge and the message; edits added
// just before go with it
func report_at[l: i64, pos: i64, msg_text: cstr] {
    if[on_at[l, pos] == 0] {
        set G_edits_on = false;
        return;
    };
    expr o = off_of_pos[pos];
    mut lv = syntax::Level.Warning;
    if[nit_level[l] == NL_DENY] {
        set lv = syntax::Level.Error;
    };
    expr d = syntax::Diagnostic[
        domain = "Nit",
        code = cview[nit_code[l]],
        label = cview[cstr_addr[cat3["nit[", nit_name[l], "]"]]],
        level = lv,
        span = syntax::Span[start = o, end = o +% 1], // (an empty span at 0 is no position)
        message = cview[cstr_addr[msg_text]],
        edits = edits[],
    ];
    syntax::Program[prog = G_prog].report[d];
    set G_edits_on = false;
}

func report[l: i64, n: i64, msg_text: cstr] {
    report_at[l, pos_of_node[n], msg_text];
}

// ── expressions ───────────────────────────────────────────────────────

func same[a: i64, b: i64] return[i64] {
    if[syntax::same_expr[nd[a], nd[b]]] {
        return 1;
    };
    return 0;
}

func is_literal[n: i64] return[i64] {
    if[n != 0 && (nk[n] == syntax::Kind.Int || nk[n] == syntax::Kind.Bool)] {
        return 1;
    };
    return 0;
}

// a literal, or a comparison of two literals (`1 == 1`)
func is_constant[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    if[nk[n] == syntax::Kind.Bool] {
        return 1;
    };
    if[nk[n] == syntax::Kind.Binary && is_literal[kid[n, syntax::Role.Lhs]] == 1 && is_literal[kid[n, syntax::Role.Rhs]] == 1] {
        return 1;
    };
    return 0;
}

// an integer type's width in bits, or 0
func int_bits[t: syntax::Type] return[i64] {
    if[t.kind[] != syntax::TypeKind.Int] {
        return 0;
    };
    return t.bits[];
}

func int_text[v: i64] return[i64] {
    expr b = buf_new[24];
    buf_int[b, v];
    return buf_cstr_copy[b];
}

// an integer literal's value (decimal, 0x, 0o, 0b, with _), or -1 when it
// does not fit in 62 bits
func lit_value[n: i64] return[i64] {
    expr p         = lit_p[n];
    expr len       = lit_n[n];
    mut radix: i64 = 10;
    mut i: i64     = 0;
    if[len > 2 && byte_of[p] == 48 && (byte_of[p +% 1] == 120 || byte_of[p +% 1] == 88)] {
        set radix = 16;
        set i     = 2;
    } elif[len > 2 && byte_of[p] == 48 && (byte_of[p +% 1] == 98 || byte_of[p +% 1] == 66)] {
        set radix = 2;
        set i     = 2;
    } elif[len > 2 && byte_of[p] == 48 && (byte_of[p +% 1] == 111 || byte_of[p +% 1] == 79)] {
        set radix = 8;
        set i     = 2;
    };
    mut v: i64 = 0;
    limit[i < len][i +%= 1] {
        expr c     = byte_of[p +% i];
        mut d: i64 = 0 -% 1;
        if[c >= 48 && c <= 57] {
            set d = c -% 48;
        } elif[c >= 97 && c <= 102] {
            set d = c -% 87;
        } elif[c >= 65 && c <= 70] {
            set d = c -% 55;
        } elif[c == 95] {
            continue;
        } else {
            break;
        };
        if[d < 0 || d >= radix || v > 1152921504606846975 / radix] {
            return 0 -% 1;
        };
        set v = v *% radix +% d;
    };
    return v;
}

func is_arith_op[k: syntax::Op] return[i64] {
    if[k == syntax::Op.Add || k == syntax::Op.Sub || k == syntax::Op.Mul || k == syntax::Op.Div || k == syntax::Op.Rem
        || k == syntax::Op.AddWrap || k == syntax::Op.SubWrap || k == syntax::Op.MulWrap] {
        return 1;
    };
    return 0;
}

func is_bit_op[k: syntax::Op] return[i64] {
    if[k == syntax::Op.Shl || k == syntax::Op.Shr || k == syntax::Op.BitAnd || k == syntax::Op.BitOr || k == syntax::Op.Xor] {
        return 1;
    };
    return 0;
}

// the text right around [p, e) is ( ... ): the expression is parenthesised
func parenthesised[p: i64, e: i64] return[bool] {
    mut a: i64 = p;
    limit[a > G_src && (byte_of[a -% 1] == 32 || byte_of[a -% 1] == 9 || byte_of[a -% 1] == 10)][a -%= 1] {};
    mut b: i64 = e;
    limit[b < G_src +% G_srclen && (byte_of[b] == 32 || byte_of[b] == 9 || byte_of[b] == 10)][b +%= 1] {};
    return a > G_src && byte_of[a -% 1] == 40 && b < G_src +% G_srclen && byte_of[b] == 41;
}

// arithmetic and a shift or bitwise operator, one inside the other, with no
// parentheses round the inner one (1 << n - 1)
func check_precedence[n: i64, c: i64] {
    if[c == 0 || nk[c] != syntax::Kind.Binary] {
        return;
    };
    expr po = op_of[n];
    expr co = op_of[c];
    if[!((is_bit_op[po] == 1 && is_arith_op[co] == 1) || (is_arith_op[po] == 1 && is_bit_op[co] == 1))] {
        return;
    };
    if[span_of[c, 0] == 0] {
        return;
    };
    if[parenthesised[span_start[], span_end[]]] {
        return;
    };
    if[on[L_PRECEDENCE, n] == 1] {
        expr p = span_start[];
        expr e = span_end[];
        edit_range[p, p, "("];
        edit_range[e, e, ")"];
        report[
            L_PRECEDENCE,
            c,
            "Arithmetic and a shift or bitwise operator meet without parentheses: add them to say which grouping is meant",
        ];
    };
}

func is_float_ty[n: i64] return[i64] {
    if[n != 0 && ty_of[n].kind[] == syntax::TypeKind.Float] {
        return 1;
    };
    return 0;
}

func is_unsigned_ty[n: i64] return[i64] {
    expr t = ty_of[n];
    if[t.kind[] == syntax::TypeKind.Int && !t.signed[]] {
        return 1;
    };
    return 0;
}

func is_zero[n: i64] return[i64] {
    if[n != 0 && nk[n] == syntax::Kind.Int && range_is[lit_p[n], lit_n[n], "0"] == 1] {
        return 1;
    };
    return 0;
}

func op_text[opk: syntax::Op] return[i64] {
    if[opk == syntax::Op.Eq] { return cstr_addr["=="]; };
    if[opk == syntax::Op.Ne] { return cstr_addr["!="]; };
    if[opk == syntax::Op.Lt] { return cstr_addr["<"]; };
    if[opk == syntax::Op.Gt] { return cstr_addr[">"]; };
    if[opk == syntax::Op.Le] { return cstr_addr["<="]; };
    if[opk == syntax::Op.Ge] { return cstr_addr[">="]; };
    if[opk == syntax::Op.And] { return cstr_addr["&&"]; };
    if[opk == syntax::Op.Or] { return cstr_addr["||"]; };
    if[opk == syntax::Op.Sub] { return cstr_addr["-"]; };
    if[opk == syntax::Op.Xor] { return cstr_addr["^^"]; };
    if[opk == syntax::Op.BitAnd] { return cstr_addr["&"]; };
    if[opk == syntax::Op.BitOr] { return cstr_addr["|"]; };
    if[opk == syntax::Op.Div] { return cstr_addr["/"]; };
    return 0;
}

func visit_binary[n: i64] {
    expr opk      = op_of[n];
    expr l        = kid[n, syntax::Role.Lhs];
    expr r        = kid[n, syntax::Role.Rhs];
    expr ot: cstr = cstr_at[op_text[opk]];
    if[ot != null && is_float_ty[l] == 0 && is_literal[l] == 0 && same[l, r] == 1] {
        report[L_EQ_OP, n, cat3["Both sides of '", ot, "' are the same expression"]];
    };
    if[opk == syntax::Op.Eq || opk == syntax::Op.Ne] {
        mut lit: i64   = 0;
        mut other: i64 = 0;
        if[l != 0 && nk[l] == syntax::Kind.Bool] {
            set lit   = l;
            set other = r;
        } elif[r != 0 && nk[r] == syntax::Kind.Bool] {
            set lit   = r;
            set other = l;
        };
        if[lit != 0 && on[L_BOOL_CMP, n] == 1] {
            // x == true is x; x == false is !x (and != the other way round)
            mut neg: i64 = 0;
            expr bv      = nd[lit].bool_value[];
            if[(opk == syntax::Op.Eq && !bv) || (opk == syntax::Op.Ne && bv)] {
                set neg = 1;
            };
            expr t = text_of[other];
            if[t != 0 && span_of[n, 0] == 1] {
                if[neg == 1] {
                    edit_range[span_start[], span_end[], cat2["!", paren[t]]];
                } else {
                    edit_range[span_start[], span_end[], cstr_at[t]];
                };
            };
            report[L_BOOL_CMP, n, "Comparison with a bool literal: write the condition, or !condition"];
        };
    };
    check_precedence[n, l];
    check_precedence[n, r];
    if[(opk == syntax::Op.Shl || opk == syntax::Op.Shr) && r != 0 && nk[r] == syntax::Kind.Int] {
        expr bits = int_bits[ty_of[l]];
        expr sh   = lit_value[r];
        if[bits > 0 && sh >= bits] {
            report[
                L_CONST_OVERFLOW,
                n,
                cat3[
                    "Shifting a ",
                    cstr_at[int_text[bits]],
                    "-bit value by its width or more loses every bit",
                ],
            ];
        };
    };
    if[(opk == syntax::Op.Lt && is_zero[r] == 1 && is_unsigned_ty[l] == 1) || (opk == syntax::Op.Gt && is_zero[l] == 1 && is_unsigned_ty[r] == 1)] {
        report[L_ABSURD, n, "An unsigned value is never below zero: this comparison is always false"];
    };
    if[(opk == syntax::Op.Ge && is_zero[r] == 1 && is_unsigned_ty[l] == 1) || (opk == syntax::Op.Le && is_zero[l] == 1 && is_unsigned_ty[r] == 1)] {
        report[L_ABSURD, n, "An unsigned value is never below zero: this comparison is always true"];
    };
}

// ── statements ────────────────────────────────────────────────────────

func stmts_of[b: i64] return[i64] {
    if[b == 0 || !is_stmt_block[b]] {
        return 0;
    };
    return first[b, syntax::Role.Stmts];
}

// the only statement of block b, or 0
func only_stmt[b: i64] return[i64] {
    expr s = stmts_of[b];
    if[s == 0 || node_next[s] != 0] {
        return 0;
    };
    return s;
}

func last_stmt[b: i64] return[i64] {
    mut s: i64 = stmts_of[b];
    if[s == 0] {
        return 0;
    };
    limit[node_next[s] != 0] {
        set s = node_next[s];
    };
    return s;
}

// `return true;` / `return false;`: 1 or 0, else -1
func returns_bool[s: i64] return[i64] {
    if[s == 0 || nk[s] != syntax::Kind.Return] {
        return 0 -% 1;
    };
    expr v = kid[s, syntax::Role.Value];
    if[v == 0 || nk[v] != syntax::Kind.Bool] {
        return 0 -% 1;
    };
    if[nd[v].bool_value[]] {
        return 1;
    };
    return 0;
}

func visit_if[n: i64] {
    expr c  = kid[n, syntax::Role.Cond];
    expr th = kid[n, syntax::Role.Then];
    expr el = kid[n, syntax::Role.Else];
    if[is_constant[c] == 1] {
        report[L_CONST_COND, c, "The condition is a constant: the branch always or never runs"];
    };
    if[el == 0 && n != G_elif && th != 0 && is_stmt_block[th] && stmts_of[th] == 0] {
        report[L_EMPTY_IF, n, "This if has an empty body and no else"];
    };
    if[el != 0 && is_stmt_block[el]] {
        expr a = returns_bool[only_stmt[th]];
        expr b = returns_bool[only_stmt[el]];
        if[a >= 0 && b >= 0 && a != b && on[L_NEEDLESS_BOOL, n] == 1] {
            expr ct = text_of[c];
            if[ct != 0 && span_of[n, 1] == 1] {
                if[a == 1] {
                    edit_range[span_start[], span_end[], cat3["return ", cstr_at[ct], ";"]];
                } else {
                    edit_range[span_start[], span_end[], cat3["return !", paren[ct], ";"]];
                };
            };
            report[
                L_NEEDLESS_BOOL,
                n,
                "Both branches return a bool literal: return the condition (or its negation)",
            ];
        };
    };
    if[el == 0 && n != G_elif] {
        // (an elif is a link of a chain: folding its if would break the
        // chain's shape, so it is left alone)
        expr inner = only_stmt[th];
        if[inner != 0 && nk[inner] == syntax::Kind.If && kid[inner, syntax::Role.Else] == 0] {
            report[L_COLLAPSIBLE, n, "This if holds only another if: join the conditions with &&"];
        };
    };
    if[el != 0] {
        expr ls = last_stmt[th];
        if[ls != 0 && (nk[ls] == syntax::Kind.Return || nk[ls] == syntax::Kind.Break || nk[ls] == syntax::Kind.Continue)] {
            report[
                L_REDUNDANT_ELSE,
                el,
                "The if's body always leaves it, so the else is not needed: unindent its body",
            ];
        };
        if[n != G_elif && always_leaves[el] == 1 && always_leaves[th] == 0] {
            report[
                L_GUARD_CLAUSE,
                n,
                "The else branch always exits: invert the condition and handle this case first",
            ];
        };
    };
}

// 1 when n (a loop body) can leave its loop: a return or halt anywhere, or
// a break outside any nested loop
func exits[n: i64, nested: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = nk[n];
    if[k == syntax::Kind.Return || k == syntax::Kind.Halt] {
        return 1;
    };
    if[k == syntax::Kind.Break && nested == 0] {
        return 1;
    };
    mut inner: i64 = nested;
    if[k == syntax::Kind.Limit || k == syntax::Kind.Over] {
        set inner = 1;
    };
    if[is_stmt_block[n]] {
        mut s: i64 = first[n, syntax::Role.Stmts];
        limit[s != 0] {
            if[exits[s, inner] == 1] {
                return 1;
            };
            set s = node_next[s];
        };
        return 0;
    };
    if[k == syntax::Kind.If] {
        if[exits[kid[n, syntax::Role.Then], inner] == 1] {
            return 1;
        };
        return exits[kid[n, syntax::Role.Else], inner];
    };
    if[k == syntax::Kind.Limit || k == syntax::Kind.Over] {
        return exits[kid[n, syntax::Role.Body], 1];
    };
    if[k == syntax::Kind.Match] {
        mut a: i64 = first[n, syntax::Role.Arms];
        limit[a != 0] {
            if[exits[kid[a, syntax::Role.Body], inner] == 1] {
                return 1;
            };
            set a = node_next[a];
        };
        return 0;
    };
    if[k == syntax::Kind.ExprStmt || k == syntax::Kind.Defer || k == syntax::Kind.Return] {
        // a ? or catch inside may return
        return may_return[sole[n]];
    };
    if[k == syntax::Kind.Bind || k == syntax::Kind.Set] {
        return may_return[kid[n, syntax::Role.Target]] | may_return[value_of[n]];
    };
    return 0;
}

// the expression holds a ? (try), a catch or a block, any of which may return
func may_return[e: i64] return[i64] {
    if[e == 0] {
        return 0;
    };
    expr k = nk[e];
    if[k == syntax::Kind.Try || k == syntax::Kind.Catch || is_block[e] || k == syntax::Kind.Match || k == syntax::Kind.If] {
        return 1;
    };
    if[k == syntax::Kind.Binary] {
        return may_return[kid[e, syntax::Role.Lhs]] | may_return[kid[e, syntax::Role.Rhs]];
    };
    if[k == syntax::Kind.Unary || k == syntax::Kind.Deref || k == syntax::Kind.As] {
        return may_return[kid[e, syntax::Role.Operand]];
    };
    if[k == syntax::Kind.Member] {
        return may_return[kid[e, syntax::Role.Object]];
    };
    if[k == syntax::Kind.NamedArg] {
        return may_return[kid[e, syntax::Role.Value]];
    };
    if[k == syntax::Kind.Apply] {
        if[may_return[kid[e, syntax::Role.Callee]] == 1] {
            return 1;
        };
        mut a: i64 = first[e, syntax::Role.Args];
        limit[a != 0] {
            if[may_return[a] == 1] {
                return 1;
            };
            set a = node_next[a];
        };
        return 0;
    };
    if[k == syntax::Kind.Tuple || k == syntax::Kind.ArrayLit] {
        mut x: i64 = first[e, syntax::Role.Elems];
        limit[x != 0] {
            if[may_return[x] == 1] {
                return 1;
            };
            set x = node_next[x];
        };
    };
    return 0;
}

func visit_limit[n: i64] {
    expr c = kid[n, syntax::Role.Cond];
    if[is_constant[c] == 1] {
        report[
            L_CONST_COND,
            c,
            "The loop condition is a constant: write limit { } for a loop that runs until it breaks",
        ];
    };
    if[c == 0 && exits[kid[n, syntax::Role.Body], 0] == 0] {
        report[L_INFINITE, n, "This loop has no condition and nothing in it leaves it"];
    };
}

func visit_set[n: i64] {
    if[op_of[n] == syntax::Op.Assign && same[kid[n, syntax::Role.Target], kid[n, syntax::Role.Value]] == 1 && on[L_SELF_ASSIGN, n] == 1] {
        edit_delete_stmt[n];
        report[L_SELF_ASSIGN, n, "The place is assigned its own value"];
    };
}

// an io::out[x] / io::print[...] statement (not io::out[T][x])
func print_stmt[s: i64] return[i64] {
    if[s == 0 || nk[s] != syntax::Kind.ExprStmt] {
        return 0;
    };
    expr e = kid[s, syntax::Role.Value];
    if[e == 0 || nk[e] != syntax::Kind.Apply || (call_of[e] != syntax::CallKind.Out && call_of[e] != syntax::CallKind.Print)] {
        return 0;
    };
    if[nk[kid[e, syntax::Role.Callee]] == syntax::Kind.Apply] {
        return 0;
    };
    return 1;
}

func visit_block[n: i64] {
    mut prev: i64 = 0;
    mut dead: i64 = 0;
    mut s: i64    = first[n, syntax::Role.Stmts];
    limit[s != 0] {
        if[print_stmt[prev] == 1 && print_stmt[s] == 1] {
            expr la = nd[prev].line[];
            expr lb = nd[s].line[];
            if[(lb == la || lb == la +% 1) && on[L_PRINT_PAIR, s] == 1] {
                edit_print_pair[prev, s];
                report[
                    L_PRINT_PAIR,
                    s,
                    "Two print statements in a row: io::print takes any number of values, so these are one call",
                ];
            };
        };
        visit_stmt_call[s];
        if[dead == 0 && prev != 0 && leaves[prev] == 1] {
            set dead = 1;
            report[L_UNREACHABLE, s, "Nothing reaches this statement: the one before always leaves"];
        };
        set prev = s;
        set s    = node_next[s];
    };
}

// ── the walk ──────────────────────────────────────────────────────────

func wl[n: i64] {
    mut x: i64 = n;
    limit[x != 0] {
        w[x];
        set x = node_next[x];
    };
}

mut G_depth: i64      = 0; // blocks open around the statement being walked
mut G_deep_shown: i64 = 0; // deep-nesting reported in this function

// an @unsafe { } block sema checked in which nothing needed unsafe
func visit_unsafe_block[n: i64] {
    expr f = flags_of[n];
    if[!f.is_unsafe || !f.is_unsafe_seen || f.is_unsafe_used] {
        return;
    };
    report[L_NEEDLESS_UNSAFE, n, "Nothing in this @unsafe { } block needs unsafe: drop the wrapper"];
}

// the function body is depth 1: a block at depth > 1 + max-nesting is too deep
func visit_depth[n: i64] {
    if[G_deep_shown == 1 || G_depth <= nit_max_nesting[] +% 1] {
        return;
    };
    set G_deep_shown = 1;
    report[
        L_DEEP_NESTING,
        n,
        cat3[
            "Blocks nest ",
            cstr_at[int_text[G_depth -% 1]],
            cat2[" deep here; [nit.config] max-nesting allows ", cstr_at[int_text[nit_max_nesting[]]]],
        ],
    ];
}

// deref[bitcast[p +% K, rawptr], T] with K a literal or a constant's name
func visit_deref[n: i64] {
    expr bc = kid[n, syntax::Role.Operand];
    if[bc == 0 || nk[bc] != syntax::Kind.Apply] {
        return;
    };
    expr callee = cstr_addr[callee_name[bc]];
    if[callee == 0 || cstr_eq[callee, "bitcast"] == 0] {
        return;
    };
    expr target = first[bc, syntax::Role.Args];
    if[target == 0 || nk[target] != syntax::Kind.Binary] {
        return;
    };
    expr operator = op_of[target];
    if[operator != syntax::Op.AddWrap && operator != syntax::Op.Add] {
        return;
    };
    if[!is_constant_offset[kid[target, syntax::Role.Rhs]]] {
        return;
    };
    report[L_RAW_OFFSET, n, "A field read by byte offset: declare the record as a store and name the field"];
}

func is_constant_offset[e: i64] return[bool] {
    if[e == 0] {
        return false;
    };
    if[nk[e] == syntax::Kind.Int] {
        return true;
    };
    if[nk[e] != syntax::Kind.Ident || name_n[e] < 2] {
        return false;
    };
    // a constant's name: capitals, digits and '_'
    expr p     = name_p[e];
    mut i: i64 = 0;
    limit[i < name_n[e]][i +%= 1] {
        expr c = byte_at[p, i];
        if[!((c >= 'A' as i64 && c <= 'Z' as i64) || (c >= '0' as i64 && c <= '9' as i64) || c == '_' as i64)] {
            return false;
        };
    };
    return true;
}

func w[n: i64] {
    if[n == 0] {
        return;
    };
    expr k = nk[n];
    if[k == syntax::Kind.Binary] {
        if[(op_of[n] == syntax::Op.And || op_of[n] == syntax::Op.Or) && G_incond > 0] {
            set G_cc += 1;
        };
        visit_binary[n];
        w[kid[n, syntax::Role.Lhs]];
        w[kid[n, syntax::Role.Rhs]];
    } elif[is_stmt_block[n]] {
        visit_block[n];
        visit_unsafe_block[n];
        set G_depth += 1;
        visit_depth[n];
        wl[first[n, syntax::Role.Stmts]];
        set G_depth -= 1;
    } elif[k == syntax::Kind.If] {
        visit_if[n];
        set G_cc += 1;
        set G_incond += 1;
        w[kid[n, syntax::Role.Cond]];
        set G_incond -= 1;
        set G_branch += 1;
        w[kid[n, syntax::Role.Then]];
        set G_elif = kid[n, syntax::Role.Else];
        w[kid[n, syntax::Role.Else]];
        set G_branch -= 1;
    } elif[k == syntax::Kind.Limit] {
        visit_limit[n];
        set G_cc += 1;
        w[kid[n, syntax::Role.Init]];
        set G_incond += 1;
        w[kid[n, syntax::Role.Cond]];
        set G_incond -= 1;
        w[kid[n, syntax::Role.Step]];
        expr sb      = G_branch;
        set G_branch = 0;
        set G_loop += 1;
        w[kid[n, syntax::Role.Body]];
        set G_loop -= 1;
        set G_branch = sb;
    } elif[k == syntax::Kind.Set] {
        visit_set[n];
        w[kid[n, syntax::Role.Target]];
        w[kid[n, syntax::Role.Value]];
    } elif[k == syntax::Kind.Over] {
        set G_cc += 1;
        w[kid[n, syntax::Role.From]];
        w[kid[n, syntax::Role.To]];
        w[kid[n, syntax::Role.Step]];
        expr sb2     = G_branch;
        set G_branch = 0;
        set G_loop += 1;
        w[kid[n, syntax::Role.Body]];
        set G_loop -= 1;
        set G_branch = sb2;
    } elif[k == syntax::Kind.Guard] {
        set G_cc += 1;
        set G_incond += 1;
        w[kid[n, syntax::Role.Cond]];
        set G_incond -= 1;
        w[kid[n, syntax::Role.Else]];
    } elif[k == syntax::Kind.Match] {
        w[kid[n, syntax::Role.Scrutinee]];
        wl[first[n, syntax::Role.Arms]];
    } elif[k == syntax::Kind.Arm] {
        set G_cc += 1;
        w[kid[n, syntax::Role.Guard]];
        set G_branch += 1;
        w[kid[n, syntax::Role.Body]];
        set G_branch -= 1;
    } elif[k == syntax::Kind.Member] {
        w[kid[n, syntax::Role.Object]];
    } elif[k == syntax::Kind.Unary] {
        w[kid[n, syntax::Role.Operand]];
    } elif[k == syntax::Kind.Apply] {
        visit_apply[n];
        w[kid[n, syntax::Role.Callee]];
        wl[first[n, syntax::Role.Args]];
    } elif[k == syntax::Kind.Catch] {
        w[kid[n, syntax::Role.Operand]];
        wl[kid[n, syntax::Role.Pattern]];
        w[kid[n, syntax::Role.Handler]];
    } elif[k == syntax::Kind.Deref || k == syntax::Kind.As] {
        if[k == syntax::Kind.As] {
            visit_as[n];
        } else {
            visit_deref[n];
        };
        w[kid[n, syntax::Role.Operand]];
    } elif[k == syntax::Kind.NamedArg] {
        w[kid[n, syntax::Role.Value]];
    } elif[k == syntax::Kind.Range] {
        w[kid[n, syntax::Role.Lo]];
        w[kid[n, syntax::Role.Hi]];
    } elif[k == syntax::Kind.Tuple || k == syntax::Kind.ArrayLit] {
        wl[first[n, syntax::Role.Elems]];
    } elif[k == syntax::Kind.Closure] {
        w[kid[n, syntax::Role.Body]];
    } elif[k == syntax::Kind.Handle] {
        w[kid[n, syntax::Role.Body]];
        wl[first[n, syntax::Role.Arms]];
    } elif[k == syntax::Kind.HandlerArm] {
        w[kid[n, syntax::Role.Body]];
    } elif[k == syntax::Kind.Resume] {
        w[kid[n, syntax::Role.Value]];
    } elif[k == syntax::Kind.Bind || k == syntax::Kind.Const] {
        if[k == syntax::Kind.Bind] {
            visit_copy[n, value_of[n]];
        };
        set G_ininit += 1;
        w[value_of[n]];
        set G_ininit -= 1;
    } elif[k == syntax::Kind.Int] {
        visit_int[n];
    } elif[is_sole_kind[n]] {
        w[sole[n]];
    };
}

// ── functions ─────────────────────────────────────────────────────────

// the source line (1-based) at index i of the root's text: [start, end)
mut G_ls: i64   = 0;
mut G_le: i64   = 0;
mut G_lraw: i64 = 0; // the line's first byte (find_line_raw)

// the line's start, its indent included, into G_lraw; 0 past the end
func find_line_raw[line: i64] return[i64] {
    if[line < 1] {
        return 0;
    };
    mut p: i64 = 0;
    mut l: i64 = 1;
    limit[l < line && p < G_srclen][p +%= 1] {
        if[byte_of[G_src +% p] == 10] {
            set l += 1;
        };
    };
    if[l != line] {
        return 0;
    };
    set G_lraw = G_src +% p;
    return 1;
}

func find_line[line: i64] return[i64] {
    if[find_line_raw[line] == 0] {
        return 0;
    };
    mut p: i64 = G_lraw -% G_src;
    mut e: i64 = p;
    limit[e < G_srclen && byte_of[G_src +% e] != 10][e +%= 1] {};
    // its text without the indent
    limit[p < e && (byte_of[G_src +% p] == 32 || byte_of[G_src +% p] == 9)][p +%= 1] {};
    set G_ls = G_src +% p;
    set G_le = G_src +% e;
    return 1;
}

func line_starts[s_text: cstr] return[i64] {
    expr n = cstr_len[s_text];
    if[G_le -% G_ls < n] {
        return 0;
    };
    return mem_eq[G_ls, n, s_text, n];
}

// the `@nit allow[...]` names on function f, into G_fallow
func collect_allow[f: i64] {
    set G_fallow = vec_new[];
    expr ats     = nd[f].attrs[];
    over[i = 0 until ats.count[]] {
        expr x = ats.get[i].id;
        if[nk[x] != syntax::Kind.Attr || name_n[x] != 3 || range_is[name_p[x], 3, "nit"] == 0] {
            continue;
        };
        expr c = kid[x, syntax::Role.Value];
        if[c == 0 || nk[c] != syntax::Kind.Apply] {
            continue;
        };
        expr cal = kid[c, syntax::Role.Callee];
        if[cal == 0 || nk[cal] != syntax::Kind.Ident || range_is[name_p[cal], name_n[cal], "allow"] == 0] {
            continue;
        };
        mut a: i64 = first[c, syntax::Role.Args];
        limit[a != 0] {
            // infinite-loop arrives as infinite - loop; "name" works too
            expr nm: cstr = cstr_at[allow_name[a]];
            if[nm != null] {
                vec_push[G_fallow, nm];
            };
            set a = node_next[a];
        };
    };
}

// a lint or group name written in @nit allow[...], or 0 (the reason string)
func allow_name[a: i64] return[i64] {
    expr k = nk[a];
    if[k == syntax::Kind.Ident] {
        return fe_cstr_of[name_p[a], name_n[a]];
    };
    if[k == syntax::Kind.Binary && op_of[a] == syntax::Op.Sub] {
        expr l: cstr = cstr_at[allow_name[kid[a, syntax::Role.Lhs]]];
        expr r: cstr = cstr_at[allow_name[kid[a, syntax::Role.Rhs]]];
        if[l != null && r != null] {
            return cstr_addr[cat3[l, "-", r]];
        };
        return 0;
    };
    if[k == syntax::Kind.Str && lit_n[a] >= 2] {
        expr t = fe_cstr_of[lit_p[a] +% 1, lit_n[a] -% 2];
        if[nit_lookup[t] >= 0 || is_group_name[t] == 1] {
            return t;
        };
    };
    return 0;
}

func is_group_name[t: i64] return[i64] {
    mut l: i64 = 0;
    limit[l < nit_count[]][l +%= 1] {
        if[cstr_eq[cstr_addr[nit_group_name[l]], cstr_at[t]] == 1] {
            return 1;
        };
    };
    if[cstr_eq[t, "all"] == 1] {
        return 1;
    };
    return 0;
}

func is_public[f: i64] return[i64] {
    if[flags_of[f].is_private] {
        return 0;
    };
    return 1;
}

func is_internal[f: i64] return[i64] {
    if[flags_of[f].is_internal] {
        return 1;
    };
    return 0;
}

func lint_func[f: i64] {
    collect_allow[f];
    expr name: cstr = cstr_at[fe_cstr_of[name_p[f], name_n[f]]];
    // too many parameters
    mut np: i64 = 0;
    mut p: i64  = first[f, syntax::Role.Params];
    limit[p != 0] {
        set np += 1;
        set p = node_next[p];
    };
    if[np > nit_max_params[]] {
        expr b = buf_new[96];
        buf_cstr[b, cat3["'", name, "' has "]];
        buf_int[b, np];
        buf_cstr[b, " parameters; the most [nit.config] too-many-params allows is "];
        buf_int[b, nit_max_params[]];
        report[L_PARAMS, f, cstr_at[buf_cstr_copy[b]]];
    };
    // the line above the declaration (attributes skipped)
    mut line: i64 = nd[f].line[] -% 1;
    limit[find_line[line] == 1 && (line_starts["#["] == 1 || line_starts["@"] == 1)][line -%= 1] {};
    expr above = find_line[line];
    if[is_public[f] == 1 && is_internal[f] == 0 && cstr_eq[cstr_addr[name], "main"] == 0 && (above == 0 || line_starts["//"] == 0)] {
        report[
            L_DOCS,
            f,
            cat3["Public function '", name, "' has no comment above it saying what it does"],
        ];
    };
    if[flags_of[f].is_unsafe && is_public[f] == 1 && is_internal[f] == 0] {
        expr entry = cat3[cstr_at[G_path], " ", name];
        if[nit_unsafe_allowed[cstr_addr[entry]] == 0] {
            report[
                L_PUB_UNSAFE,
                f,
                cat3[
                    "Public unsafe function '",
                    entry,
                    "' is not in [nit.config] public-unsafe: make it private or internal, or add it there",
                ],
            ];
        };
    };
    // a bare return at the end
    expr body = kid[f, syntax::Role.Body];
    expr ls   = last_stmt[body];
    if[ls != 0 && nk[ls] == syntax::Kind.Return && kid[ls, syntax::Role.Value] == 0 && on[L_NEEDLESS_RET, ls] == 1] {
        edit_delete_stmt[ls];
        report[L_NEEDLESS_RET, ls, "The function ends here anyway: drop the return"];
    };
    set G_cc         = 1;
    set G_loop       = 0;
    set G_incond     = 0;
    set G_depth      = 0;
    set G_deep_shown = 0;
    w[body];
    if[G_cc > nit_max_cc[]] {
        report[
            L_CYCLOMATIC,
            f,
            cat3[
                cat3["'", name, "' has "],
                cstr_at[int_text[G_cc]],
                cat2[" decision points; [nit.config] cyclomatic-complexity allows ", cstr_at[int_text[nit_max_cc[]]]],
            ],
        ];
    };
    lint_bindings[f];
    lint_asm[f];
    set G_fallow = vec_new[];
}

// a `// unsafe:` line that is not directly above an unsafe declaration. The
// line below is read as text: a function chosen by architecture (@asm per
// target) is in the AST only for the target being checked.
func stale_rationales[] {
    mut p: i64    = 0;
    mut line: i64 = 1;
    limit[p < G_srclen] {
        mut q: i64 = p;
        limit[q < G_srclen && (byte_of[G_src +% q] == 32 || byte_of[G_src +% q] == 9)][q +%= 1] {};
        // an unsafe declaration that is not private needs the rationale
        if[find_line[line] == 1 && unsafe_decl_text[] == 1 && private_text[] == 0 && (find_line[line -% 1] == 0 || line_starts["// unsafe:"] == 0 || G_le -% G_ls <= 13)] {
            report_at[
                L_UNDOC_UNSAFE,
                (line << 24) | (q -% p +% 1),
                "This unsafe function needs a '// unsafe: <reason>' line directly above it",
            ];
        };
        if[q +% 10 <= G_srclen && mem_eq[G_src +% q, 10, "// unsafe:", 10] == 1 && (find_line[line +% 1] == 0 || unsafe_decl_text[] == 0)] {
            report_at[
                L_UNDOC_UNSAFE,
                (line << 24) | (q -% p +% 1),
                "This '// unsafe:' rationale is not directly above an unsafe function",
            ];
        };
        limit[p < G_srclen && byte_of[G_src +% p] != 10][p +%= 1] {};
        set p +%= 1;
        set line += 1;
    };
}

// q past an effect[...] clause that starts there, and the space after it
func past_effect[q: i64] return[i64] {
    if[q +% 7 > G_le || mem_eq[q, 7, "effect[", 7] == 0] {
        return q;
    };
    mut r: i64 = q;
    limit[r < G_le && byte_of[r] != 93][r +%= 1] {};
    if[r +% 1 < G_le && byte_of[r +% 1] == 32] {
        return r +% 2;
    };
    return q;
}

// the line in [G_ls, G_le) has the word private before its first [
func private_text[] return[i64] {
    mut q: i64 = G_ls;
    limit[q +% 8 <= G_le && byte_of[q] != 91][q +%= 1] {
        set q = past_effect[q];
        if[q +% 8 <= G_le && mem_eq[q, 8, "private ", 8] == 1 && (q == G_ls || byte_of[q -% 1] == 32)] {
            return 1;
        };
    };
    return 0;
}

// the line in [G_ls, G_le) declares an unsafe func or op
func unsafe_decl_text[] return[i64] {
    mut q: i64       = G_ls;
    mut quoted: i64  = 0;
    mut escaped: i64 = 0;
    limit[q +% 7 <= G_le][q +%= 1] {
        expr c = byte_of[q];
        if[quoted == 1] {
            if[escaped == 1] {
                set escaped = 0;
            } elif[c == 92] {
                set escaped = 1;
            } elif[c == 34] {
                set quoted = 0;
            };
        } else {
            if[c == 34] {
                set quoted = 1;
            } elif[c == 47 && q +% 1 < G_le && byte_of[q +% 1] == 47] {
                break;
            } elif[mem_eq[q, 8, "@unsafe ", 8] == 1 && (q == G_ls || byte_of[q -% 1] == 32)] {
                mut r: i64 = q +% 8;
                set r      = past_effect[r];
                if[r +% 8 <= G_le && mem_eq[r, 8, "noalias ", 8] == 1] {
                    set r = past_effect[r +% 8];
                };
                if[(r +% 5 <= G_le && mem_eq[r, 5, "func ", 5] == 1) || (r +% 3 <= G_le && mem_eq[r, 3, "op ", 3] == 1)] {
                    return 1;
                };
            };
        };
    };
    return 0;
}

// [nit.config] public_unsafe entries naming this file must name one of its
// public unsafe functions (an entry for a file that is gone is not seen)
func stale_unsafe_entries[] {
    expr pl    = cstr_len[cstr_at[G_path]];
    mut i: i64 = 0;
    limit[i < nit_unsafe_count[]][i +%= 1] {
        expr e = nit_unsafe_entry[i];
        if[cstr_len[cstr_at[e]] <= pl +% 1 || mem_eq[e, pl, cstr_at[G_path], pl] == 0 || byte_of[e +% pl] != 32] {
            continue;
        };
        expr name = e +% pl +% 1;
        if[declares_unsafe[name] == 0] {
            report_at[
                L_PUB_UNSAFE,
                (1 << 24) | 1,
                cat3[
                    "[nit.config] public-unsafe lists '",
                    cstr_at[e],
                    "', which this file does not declare: remove the entry",
                ],
            ];
        };
    };
}

// a line of the file declares `@unsafe func NAME[` or `@unsafe op NAME[`
func declares_unsafe[name: i64] return[i64] {
    expr nl       = cstr_len[cstr_at[name]];
    mut line: i64 = 1;
    limit[find_line[line] == 1][line += 1] {
        if[unsafe_decl_text[] == 1 && private_text[] == 0] {
            mut q: i64 = G_ls;
            limit[q +% nl < G_le][q +%= 1] {
                if[mem_eq[q, nl, cstr_at[name], nl] == 1 && byte_of[q +% nl] == 91 && byte_of[q -% 1] == 32] {
                    return 1;
                };
            };
        };
    };
    return 0;
}

func lint_items[items: i64] {
    mut x: i64 = items;
    limit[x != 0] {
        expr k = nk[x];
        if[k == syntax::Kind.Func || k == syntax::Kind.OpDecl] {
            if[nd[x].in_root[]] {
                lint_func[x];
            };
        } elif[k == syntax::Kind.Store] {
            lint_items[first[x, syntax::Role.Fields]];
        };
        set x = node_next[x];
    };
}

// the file's path relative to its SIGMA.toml's directory, without .sig
func rel_module[p: syntax::Program] return[i64] {
    expr ab    = fe_cstr_of[sdata[p.abs_path[]], p.abs_path[].len as i64];
    expr pd    = p.project_dir[];
    expr rn    = pd.len as i64;
    mut r: i64 = ab;
    if[rn > 0 && cstr_len[cstr_at[ab]] > rn && mem_eq[ab, rn, cstr_at[fe_cstr_of[sdata[pd], rn]], rn] == 1] {
        set r = ab +% rn;
    };
    expr n = cstr_len[cstr_at[r]];
    if[n > 4 && mem_eq[r +% n -% 4, 4, ".sig", 4] == 1] {
        return fe_cstr_of[r, n -% 4];
    };
    return r;
}

// lint the root module of p (std::syntax's analyze callback)
export func nit_check[p: syntax::Program] return[i64] {
    nit_init[];
    mut bad: i64 = 0;
    if[G_over != 0] {
        mut i: i64 = 0;
        limit[i < vec_len[G_over]][i +%= 1] {
            expr a      = vec_at[G_over, i];
            mut eq: i64 = 0;
            limit[byte_of[a +% eq] != 0 && byte_of[a +% eq] != 61][eq +%= 1] {};
            expr nm = fe_cstr_of[a, eq];
            if[cstr_eq[nm, "warnings"] == 1] {
                // --deny-warnings: every lint left at warn is an error
                set G_deny_warn = 1;
            } elif[byte_of[a +% eq] != 61 || nit_set[nm, nit_level_of[a +% eq +% 1]] == 0] {
                err_cstr["sigc nit: no lint or group named "];
                err_cstr[cstr_at[nm]];
                err_cstr[" (sigc nit --list shows them)\n"];
                set bad = 1;
            };
        };
    };
    mut l: i64 = 0;
    limit[l < nit_count[]][l +%= 1] {
        if[G_deny_warn == 1 && nit_level[l] == 1] {
            nit_set[cstr_addr[nit_name[l]], NL_DENY];
        };
    };
    set G_prog   = p.prog;
    set G_fallow = vec_new[];
    expr src     = syntax::source[];
    set G_src    = sdata[src];
    set G_srclen = src.len as i64;
    set G_path   = rel_module[p];
    expr items   = first[p.root[].id, syntax::Role.Items];
    lint_items[items];
    lint_uses[items];
    stale_rationales[];
    stale_unsafe_entries[];
    if[bad == 1 || p.error_count[] > 0] {
        return 1;
    };
    return 0;
}

// ── spans (for edits) ─────────────────────────────────────────────────

mut G_ss: i64 = 0; // the last span_of: [G_ss, G_se) as pointers into the root's text
mut G_se: i64 = 0;

// node n's span (its tokens, brackets balanced; with_semi: and a following
// ';') into G_ss..G_se; 0 when it has none here
func span_of[n: i64, with_semi: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    mut sp = nd[n].span[];
    if[with_semi == 1] {
        set sp = nd[n].stmt_span[];
    };
    if[sp.is_empty[]] {
        return 0;
    };
    set G_ss = G_src +% sp.start;
    set G_se = G_src +% sp.end;
    return 1;
}

func span_start[] return[i64] {
    return G_ss;
}

func span_end[] return[i64] {
    return G_se;
}

// node n's source text, as a C string (0 when it has no span)
func text_of[n: i64] return[i64] {
    if[span_of[n, 0] == 0] {
        return 0;
    };
    return fe_cstr_of[span_start[], span_end[] -% span_start[]];
}

// t in parentheses unless it is one parenthesised whole already, or a word
func paren[t: i64] return[cstr] {
    expr n          = cstr_len[cstr_at[t]];
    mut simple: i64 = 1;
    mut i: i64      = 0;
    limit[i < n][i +%= 1] {
        expr c = byte_of[t +% i];
        if[c == 32 || c == 61 || c == 60 || c == 62 || c == 38 || c == 124 || c == 43 || c == 45 || c == 42 || c == 47] {
            set simple = 0;
        };
    };
    if[simple == 1] {
        return cstr_at[t];
    };
    if[byte_of[t] == 40 && byte_of[t +% n -% 1] == 41] {
        // one group from the first ( to the last )?
        mut d: i64     = 0;
        mut whole: i64 = 1;
        set i          = 0;
        limit[i < n][i +%= 1] {
            if[byte_of[t +% i] == 40] {
                set d += 1;
            } elif[byte_of[t +% i] == 41] {
                set d -= 1;
                if[d == 0 && i +% 1 < n] {
                    set whole = 0;
                };
            };
        };
        if[whole == 1] {
            return cstr_at[t];
        };
    };
    return cat3["(", cstr_at[t], ")"];
}

// io::out[a]; io::print[b, c]; as io::print[a, b, c];
func edit_print_pair[s1: i64, s2: i64] {
    expr e1       = kid[s1, syntax::Role.Value];
    expr e2       = kid[s2, syntax::Role.Value];
    expr a1: cstr = cstr_at[args_text[e1]];
    expr a2: cstr = cstr_at[args_text[e2]];
    if[a1 == null || a2 == null || span_of[s2, 1] == 0] {
        return;
    };
    expr end = span_end[];
    if[span_of[kid[e1, syntax::Role.Callee], 0] == 0] {
        return;
    };
    expr callee_at = span_start[];
    if[span_of[s1, 0] == 0] {
        return;
    };
    expr start = span_start[];
    // what came before the callee (normally nothing)
    expr pre: cstr = cstr_at[fe_cstr_of[start, callee_at -% start]];
    expr b         = buf_new[128];
    buf_cstr[b, pre];
    buf_cstr[b, "io::print["];
    buf_cstr[b, a1];
    buf_cstr[b, ", "];
    buf_cstr[b, a2];
    buf_cstr[b, "];"];
    edit_range[start, end, cstr_at[buf_cstr_copy[b]]];
}

// the text between a call's brackets, or 0
func args_text[e: i64] return[i64] {
    expr first = first[e, syntax::Role.Args];
    if[first == 0] {
        return 0;
    };
    mut last: i64 = first;
    limit[node_next[last] != 0] {
        set last = node_next[last];
    };
    if[span_of[first, 0] == 0] {
        return 0;
    };
    expr p = span_start[];
    if[span_of[last, 0] == 0] {
        return 0;
    };
    return fe_cstr_of[p, span_end[] -% p];
}

// 1 when statement s never lets control reach the next one
func leaves[s: i64] return[i64] {
    if[s == 0] {
        return 0;
    };
    expr k = nk[s];
    if[k == syntax::Kind.Return || k == syntax::Kind.Halt || k == syntax::Kind.Break || k == syntax::Kind.Continue] {
        return 1;
    };
    if[is_stmt_block[s]] {
        mut x: i64 = first[s, syntax::Role.Stmts];
        limit[x != 0] {
            if[leaves[x] == 1] {
                return 1;
            };
            set x = node_next[x];
        };
        return 0;
    };
    if[k == syntax::Kind.If] {
        if[kid[s, syntax::Role.Else] == 0] {
            return 0;
        };
        if[leaves[kid[s, syntax::Role.Then]] == 1 && leaves[kid[s, syntax::Role.Else]] == 1] {
            return 1;
        };
        return 0;
    };
    if[k == syntax::Kind.Limit && kid[s, syntax::Role.Cond] == 0 && exits[kid[s, syntax::Role.Body], 0] == 0] {
        return 1;
    };
    if[k == syntax::Kind.ExprStmt && nk[kid[s, syntax::Role.Value]] == syntax::Kind.Apply && call_of[kid[s, syntax::Role.Value]] == syntax::CallKind.Panic] {
        return 1;
    };
    return 0;
}

// 1 only when every path through s leaves the current block. Unlike leaves,
// this follows the block's final statement and requires both if arms to exit.
func always_leaves[s: i64] return[i64] {
    if[s == 0] {
        return 0;
    };
    expr k = nk[s];
    if[k == syntax::Kind.Return || k == syntax::Kind.Halt || k == syntax::Kind.Break || k == syntax::Kind.Continue] {
        return 1;
    };
    if[is_stmt_block[s]] {
        return always_leaves[last_stmt[s]];
    };
    if[k == syntax::Kind.If] {
        if[kid[s, syntax::Role.Else] == 0 || always_leaves[kid[s, syntax::Role.Then]] == 0] {
            return 0;
        };
        return always_leaves[kid[s, syntax::Role.Else]];
    };
    if[k == syntax::Kind.Limit && kid[s, syntax::Role.Cond] == 0 && exits[kid[s, syntax::Role.Body], 0] == 0] {
        return 1;
    };
    if[k == syntax::Kind.ExprStmt && nk[kid[s, syntax::Role.Value]] == syntax::Kind.Apply && call_of[kid[s, syntax::Role.Value]] == syntax::CallKind.Panic] {
        return 1;
    };
    return 0;
}

// ── calls, casts and literals ─────────────────────────────────────────

// the declaration a call goes to, or 0
func callee_decl[e: i64] return[i64] {
    expr c = kid[e, syntax::Role.Callee];
    if[c == 0 || (nk[c] != syntax::Kind.Ident && nk[c] != syntax::Kind.Member)] {
        return 0;
    };
    expr d = nd[c].decl[];
    if[d.kind[] != syntax::DeclKind.Func] {
        return 0;
    };
    return d.node[].id;
}

// the called name's text (f in f[..], m in x::m[..] or x.m[..]), or 0
func callee_name[e: i64] return[cstr] {
    expr c = kid[e, syntax::Role.Callee];
    if[c == 0 || (nk[c] != syntax::Kind.Ident && nk[c] != syntax::Kind.Member)] {
        return cstr_at[0];
    };
    return cstr_at[fe_cstr_of[name_p[c], name_n[c]]];
}

func is_foreign_call[e: i64] return[i64] {
    if[e == 0 || nk[e] != syntax::Kind.Apply || call_of[e] != syntax::CallKind.Call] {
        return 0;
    };
    expr d = callee_decl[e];
    if[d != 0 && flags_of[d].is_foreign] {
        return 1;
    };
    return 0;
}

func name_in[nm: i64, list_text: cstr] return[i64] {
    expr list = cstr_addr[list_text];
    // list: names separated by spaces, ending with a space
    expr n     = cstr_len[cstr_at[nm]];
    mut p: i64 = list;
    limit[byte_of[p] != 0] {
        mut q: i64 = p;
        limit[byte_of[q] != 32 && byte_of[q] != 0][q +%= 1] {};
        if[q -% p == n && mem_eq[p, n, cstr_at[nm], n] == 1] {
            return 1;
        };
        set p = q;
        if[byte_of[p] == 32] {
            set p +%= 1;
        };
    };
    return 0;
}

// a call that allocates heap memory (malloc and friends, std's allocators)
func is_alloc_call[e: i64] return[i64] {
    if[e == 0 || nk[e] != syntax::Kind.Apply || (call_of[e] != syntax::CallKind.Call && call_of[e] != syntax::CallKind.OpCall)] {
        return 0;
    };
    expr nm = cstr_addr[callee_name[e]];
    if[nm == 0] {
        return 0;
    };
    return name_in[nm, "malloc calloc realloc alloc_addr alloc_bytes alloc_raw "];
}

// the C function's native Sigma replacement, or 0
func c_native[nm: i64] return[i64] {
    if[name_in[nm, "strlen "] == 1] {
        return cstr_addr["a str's .len (or strings::len)"];
    };
    if[name_in[nm, "strcmp strncmp memcmp "] == 1] {
        return cstr_addr["strings::equal / bytes::compare"];
    };
    if[name_in[nm, "memcpy memmove "] == 1] {
        return cstr_addr["bytes::copy"];
    };
    if[name_in[nm, "memset bzero "] == 1] {
        return cstr_addr["bytes::fill"];
    };
    if[name_in[nm, "malloc calloc realloc free "] == 1] {
        return cstr_addr["an allocator from std::alloc"];
    };
    if[name_in[nm, "printf puts putchar fputs fprintf "] == 1] {
        return cstr_addr["io::print"];
    };
    if[name_in[nm, "atoi atol strtol strtoll "] == 1] {
        return cstr_addr["strings::parse_i64"];
    };
    return 0;
}

// the byte size of the array an argument points into (addr[buf], addr[buf[i]],
// buf), or 0
func arg_array_bytes[a: i64] return[i64] {
    mut x: i64 = a;
    if[x != 0 && nk[x] == syntax::Kind.Addr] {
        set x = kid[x, syntax::Role.Operand];
    };
    if[x != 0 && nk[x] == syntax::Kind.Apply && call_of[x] == syntax::CallKind.Index] {
        set x = kid[x, syntax::Role.Callee];
    };
    if[x == 0 || nk[x] != syntax::Kind.Ident || ty_of[x].kind[] != syntax::TypeKind.Array] {
        return 0;
    };
    return ty_of[x].size[];
}

func visit_apply[e: i64] {
    if[G_loop > 0 && G_branch == 0 && is_alloc_call[e] == 1] {
        report[
            L_ALLOC_LOOP,
            e,
            "A heap allocation inside a loop: allocate once before it and reuse the memory",
        ];
    };
    if[is_foreign_call[e] == 1] {
        expr nm        = callee_name[e];
        expr nat: cstr = cstr_at[c_native[cstr_addr[nm]]];
        if[nat != null] {
            report[
                L_C_IDIOM,
                e,
                cat3[
                    cat3["The C function '", nm, "' has a native Sigma form: "],
                    nat,
                    "",
                ],
            ];
        };
        // a buffer and a larger byte count
        mut cap: i64 = 0;
        mut a: i64   = first[e, syntax::Role.Args];
        limit[a != 0] {
            expr sz = arg_array_bytes[a];
            if[sz > cap] {
                set cap = sz;
            };
            set a = node_next[a];
        };
        if[cap > 0] {
            set a = first[e, syntax::Role.Args];
            limit[a != 0] {
                if[nk[a] == syntax::Kind.Int && lit_value[a] > cap] {
                    report[
                        L_FFI_SIZE,
                        a,
                        cat3[
                            cat3["'", nm, "' is told "],
                            cstr_at[int_text[lit_value[a]]],
                            cat3[" bytes, but the buffer passed with it holds ", cstr_at[int_text[cap]], ""],
                        ],
                    ];
                };
                set a = node_next[a];
            };
        };
    };
}

// the statement throws away a C function's result
func visit_stmt_call[s: i64] {
    if[nk[s] != syntax::Kind.ExprStmt] {
        return;
    };
    expr e = kid[s, syntax::Role.Value];
    if[is_foreign_call[e] == 0] {
        return;
    };
    expr tk = ty_of[e].kind[];
    if[tk == syntax::TypeKind.NoType || tk == syntax::TypeKind.Void] {
        return;
    };
    report[
        L_FFI_UNCHECKED,
        s,
        cat3[
            "The result of the C function '",
            callee_name[e],
            "' is thrown away: check it (C reports failure through it)",
        ],
    ];
}

func same_type[a: syntax::Type, b: syntax::Type] return[i64] {
    if[a.is_none[] || b.is_none[]] {
        return 0;
    };
    if[syntax::same_type[a, b]] {
        return 1;
    };
    expr k = a.kind[];
    if[k != b.kind[]] {
        return 0;
    };
    if[k == syntax::TypeKind.Int && a.bits[] == b.bits[] && a.signed[] == b.signed[]] {
        return 1;
    };
    if[k == syntax::TypeKind.Bool || k == syntax::TypeKind.Char] {
        return 1;
    };
    return 0;
}

// a whole store or array value read from a variable (a copy when bound)
func big_copy[x: i64] return[i64] {
    if[x == 0 || nk[x] != syntax::Kind.Ident] {
        return 0;
    };
    expr t  = ty_of[x];
    expr tk = t.kind[];
    if[(tk == syntax::TypeKind.Store || tk == syntax::TypeKind.Array || tk == syntax::TypeKind.Tuple) && t.size[] > 64] {
        return t.size[];
    };
    return 0;
}

func visit_copy[n: i64, x: i64] {
    if[G_loop == 0] {
        return;
    };
    expr sz = big_copy[x];
    if[sz > 0] {
        report[
            L_LARGE_COPY,
            n,
            cat3[
                "This copies ",
                cstr_at[int_text[sz]],
                " bytes on every iteration: read the fields needed, or copy once outside the loop",
            ],
        ];
    };
}

// every literal: a constant expression takes its type from the cast
func const_expr[x: i64] return[i64] {
    if[x == 0] {
        return 0;
    };
    expr k = nk[x];
    if[k == syntax::Kind.Int || k == syntax::Kind.Float || k == syntax::Kind.Bool || k == syntax::Kind.Char] {
        return 1;
    };
    if[k == syntax::Kind.Binary] {
        return const_expr[kid[x, syntax::Role.Lhs]] & const_expr[kid[x, syntax::Role.Rhs]];
    };
    if[k == syntax::Kind.Unary] {
        return const_expr[kid[x, syntax::Role.Operand]];
    };
    return 0;
}

// the operand is a variable whose type is the same on every target: declared
// as a builtin scalar, or inferred from a literal. (A type alias may be
// target-dependent: Address is 32 bits on arm32 and 64 elsewhere.)
func fixed_type[x: i64] return[i64] {
    if[nk[x] != syntax::Kind.Ident] {
        return 0;
    };
    expr s  = nd[x].decl[];
    expr sk = s.kind[];
    if[sk != syntax::DeclKind.Local && sk != syntax::DeclKind.Param] {
        return 0;
    };
    expr d = s.node[].id;
    if[d == 0] {
        return 0;
    };
    mut tn: i64 = 0;
    if[nk[d] == syntax::Kind.Bind] {
        set tn = kid[d, syntax::Role.Type];
        if[tn == 0] {
            // inferred: only from a literal
            if[value_of[d] != 0 && const_expr[value_of[d]] == 1] {
                return 1;
            };
            return 0;
        };
    } elif[nk[d] == syntax::Kind.Param] {
        set tn = kid[d, syntax::Role.Type];
    };
    if[tn == 0 || nk[tn] != syntax::Kind.Ident] {
        return 0;
    };
    expr nm = fe_cstr_of[name_p[tn], name_n[tn]];
    return name_in[nm, "i8 i16 i32 i64 i128 u8 u16 u32 u64 u128 bool char f32 f64 "];
}

func visit_as[n: i64] {
    expr x = kid[n, syntax::Role.Operand];
    if[x == 0] {
        return;
    };
    // (a literal the type cannot hold is S005; a literal's type is the cast's)
    if[const_expr[x] == 1] {
        return;
    };
    if[same_type[ty_of[x], ty_of[n]] == 1 && fixed_type[x] == 1 && on[L_REDUNDANT_CAST, n] == 1] {
        expr xt: cstr = cstr_at[text_of[x]];
        if[xt != null && span_of[n, 0] == 1] {
            edit_range[span_start[], span_end[], xt];
        };
        report[L_REDUNDANT_CAST, n, "The value already has this type: drop the as"];
    };
}

func visit_int[n: i64] {
    if[G_ininit > 0] {
        return;
    };
    expr v = lit_value[n];
    if[v > 2] {
        report[
            L_MAGIC,
            n,
            cat3["The number ", cstr_at[int_text[v]], " has no name: make it a const that says what it is"],
        ];
    };
}

// ── bindings: unused, shadowed pointers, allocations ──────────────────

mut G_binds: i64 = 0; // the function's binding nodes
mut G_idp: i64   = 0; // its identifier uses: name pointers
mut G_idn: i64   = 0; // ... and lengths

func add_use[p: i64, n: i64] {
    vec_push[G_idp, cstr_at[p]];
    vec_push[G_idn, cstr_at[n]];
}

func collect[n: i64] {
    if[n == 0] {
        return;
    };
    expr k = nk[n];
    if[k == syntax::Kind.Bind] {
        vec_push[G_binds, cstr_at[n]];
    };
    if[k == syntax::Kind.Ident] {
        add_use[name_p[n], name_n[n]];
    };
    if[k == syntax::Kind.Closure] {
        collect_list[first[n, syntax::Role.Captures]];
    };
    if[k == syntax::Kind.Arm] {
        collect[kid[n, syntax::Role.Pattern]];
    };
    if[is_block[n] && flags_of[n].is_quoted] {
        // @ast { ... } (book 22.15): the generator's names it reads are
        // holes, identifiers and name holes alike
        collect_quote[n];
        return;
    };
    collect_kids[n];
}

// the reads in quoted code: every identifier, and the name in each hole of
// a template name, get_(f) / x.(f)
func collect_quote[n: i64] {
    if[n == 0] {
        return;
    };
    expr k = nk[n];
    if[k == syntax::Kind.Ident] {
        add_use[name_p[n], name_n[n]];
    };
    // the holes of a template name, an identifier or not: a_(x)_(y)
    expr p     = name_p[n];
    expr len   = name_n[n];
    mut l: i64 = 0;
    limit[l < len][l +%= 1] {
        if[byte_of[p +% l] == 40] {
            mut r: i64 = l +% 1;
            limit[r < len && byte_of[p +% r] != 41][r +%= 1] {};
            add_use[p +% l +% 1, r -% l -% 1];
            set l = r;
        };
    };
    expr kids = nd[n].children[];
    over[i = 0 until kids.count[]] {
        collect_quote[kids.get[i].id];
    };
    expr ats = nd[n].attrs[];
    over[j = 0 until ats.count[]] {
        collect_quote[ats.get[j].id];
    };
}

func collect_list[n: i64] {
    mut x: i64 = n;
    limit[x != 0] {
        collect[x];
        set x = node_next[x];
    };
}

func collect_kids[n: i64] {
    expr k = nk[n];
    if[k == syntax::Kind.Binary] {
        collect[kid[n, syntax::Role.Lhs]];
        collect[kid[n, syntax::Role.Rhs]];
    } elif[is_stmt_block[n]] {
        collect_list[first[n, syntax::Role.Stmts]];
    } elif[k == syntax::Kind.If] {
        collect[kid[n, syntax::Role.Cond]];
        collect[kid[n, syntax::Role.Then]];
        collect[kid[n, syntax::Role.Else]];
    } elif[k == syntax::Kind.Limit] {
        collect[kid[n, syntax::Role.Init]];
        collect[kid[n, syntax::Role.Cond]];
        collect[kid[n, syntax::Role.Step]];
        collect[kid[n, syntax::Role.Body]];
    } elif[k == syntax::Kind.Over] {
        collect[kid[n, syntax::Role.From]];
        collect[kid[n, syntax::Role.To]];
        collect[kid[n, syntax::Role.Step]];
        collect[kid[n, syntax::Role.Body]];
    } elif[k == syntax::Kind.Set] {
        collect[kid[n, syntax::Role.Target]];
        collect[kid[n, syntax::Role.Value]];
    } elif[k == syntax::Kind.Guard] {
        collect[kid[n, syntax::Role.Cond]];
        collect[kid[n, syntax::Role.Else]];
    } elif[k == syntax::Kind.Match] {
        collect[kid[n, syntax::Role.Scrutinee]];
        collect_list[first[n, syntax::Role.Arms]];
    } elif[k == syntax::Kind.Arm] {
        collect[kid[n, syntax::Role.Guard]];
        collect[kid[n, syntax::Role.Body]];
    } elif[k == syntax::Kind.Member] {
        collect[kid[n, syntax::Role.Object]];
    } elif[k == syntax::Kind.Unary || k == syntax::Kind.Deref || k == syntax::Kind.As] {
        collect[kid[n, syntax::Role.Operand]];
    } elif[k == syntax::Kind.Apply] {
        collect[kid[n, syntax::Role.Callee]];
        collect_list[first[n, syntax::Role.Args]];
    } elif[k == syntax::Kind.Catch] {
        collect[kid[n, syntax::Role.Operand]];
        collect_list[kid[n, syntax::Role.Pattern]];
        collect[kid[n, syntax::Role.Handler]];
    } elif[k == syntax::Kind.NamedArg] {
        collect[kid[n, syntax::Role.Value]];
    } elif[k == syntax::Kind.Range] {
        collect[kid[n, syntax::Role.Lo]];
        collect[kid[n, syntax::Role.Hi]];
    } elif[k == syntax::Kind.Tuple || k == syntax::Kind.ArrayLit] {
        collect_list[first[n, syntax::Role.Elems]];
    } elif[k == syntax::Kind.Closure] {
        collect[kid[n, syntax::Role.Body]];
    } elif[k == syntax::Kind.Handle] {
        collect[kid[n, syntax::Role.Body]];
        collect_list[first[n, syntax::Role.Arms]];
    } elif[k == syntax::Kind.HandlerArm] {
        collect[kid[n, syntax::Role.Callee]];
        collect[kid[n, syntax::Role.Body]];
    } elif[k == syntax::Kind.Resume] {
        collect[kid[n, syntax::Role.Value]];
    } elif[k == syntax::Kind.Bind || k == syntax::Kind.Const] {
        collect[value_of[n]];
    } elif[is_sole_kind[n]] {
        collect[sole[n]];
    };
}

func uses_of[p: i64, n: i64] return[i64] {
    mut c: i64 = 0;
    mut i: i64 = 0;
    limit[i < vec_len[G_idp]][i +%= 1] {
        if[vec_at[G_idn, i] == n && mem_eq[vec_at[G_idp, i], n, cstr_at[p], n] == 1] {
            set c += 1;
        };
    };
    return c;
}

func is_ptr_ty[t: syntax::Type] return[i64] {
    expr k = t.kind[];
    if[k == syntax::TypeKind.Ptr || k == syntax::TypeKind.RawPtr || k == syntax::TypeKind.Slice] {
        return 1;
    };
    return 0;
}

// the type a binding or parameter has: its symbol's, else its node's, else
// its initializer's
func decl_ty[n: i64] return[syntax::Type] {
    expr st = nd[n].decl[].ty[];
    if[!st.is_none[]] {
        return st;
    };
    if[!ty_of[n].is_none[]] {
        return ty_of[n];
    };
    if[nk[n] == syntax::Kind.Bind && value_of[n] != 0] {
        return ty_of[value_of[n]];
    };
    return syntax::Type[id = 0];
}

// the initializer's call, under a ? or a catch
func init_call[b: i64] return[i64] {
    expr x = value_of[b];
    if[x != 0 && nk[x] == syntax::Kind.Try] {
        return 0;
    };
    return x;
}

// does the name escape after statement s: passed to a call, returned,
// stored, put in a literal, deferred?
mut G_esc_p: i64 = 0;
mut G_esc_n: i64 = 0;

func is_name[x: i64] return[i64] {
    if[x != 0 && nk[x] == syntax::Kind.Ident && name_n[x] == G_esc_n && mem_eq[name_p[x], G_esc_n, cstr_at[G_esc_p], G_esc_n] == 1] {
        return 1;
    };
    return 0;
}

func mentions[n: i64] return[i64] {
    set G_binds = vec_new[];
    expr save_p = G_idp;
    expr save_n = G_idn;
    set G_idp   = vec_new[];
    set G_idn   = vec_new[];
    collect[n];
    expr c    = uses_of[G_esc_p, G_esc_n];
    set G_idp = save_p;
    set G_idn = save_n;
    return c;
}

// 1 when the subtree lets the name go somewhere that may free it
func escapes[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = nk[n];
    if[k == syntax::Kind.Return || k == syntax::Kind.Defer] {
        return mentions[sole[n]];
    };
    if[k == syntax::Kind.Set && mentions[kid[n, syntax::Role.Value]] > 0] {
        return 1;
    };
    if[k == syntax::Kind.Apply && (call_of[n] == syntax::CallKind.Call || call_of[n] == syntax::CallKind.OpCall)] {
        mut a: i64 = first[n, syntax::Role.Args];
        limit[a != 0] {
            if[is_name[a] == 1] {
                return 1;
            };
            set a = node_next[a];
        };
    };
    if[(k == syntax::Kind.Tuple || k == syntax::Kind.ArrayLit || k == syntax::Kind.NamedArg) && mentions[n] > 0] {
        return 1;
    };
    // the children
    if[is_stmt_block[n]] {
        mut s: i64 = first[n, syntax::Role.Stmts];
        limit[s != 0] {
            if[escapes[s] == 1] {
                return 1;
            };
            set s = node_next[s];
        };
        return 0;
    };
    if[k == syntax::Kind.If] {
        return escapes[kid[
            n,
            syntax::Role.Then,
        ]] | escapes[kid[n, syntax::Role.Else]] | escapes[kid[n, syntax::Role.Cond]];
    };
    if[k == syntax::Kind.Limit || k == syntax::Kind.Over] {
        return escapes[kid[n, syntax::Role.Body]];
    };
    if[k == syntax::Kind.Match] {
        mut a: i64 = first[n, syntax::Role.Arms];
        limit[a != 0] {
            if[escapes[kid[a, syntax::Role.Body]] == 1] {
                return 1;
            };
            set a = node_next[a];
        };
        return escapes[kid[n, syntax::Role.Scrutinee]];
    };
    if[k == syntax::Kind.Apply || k == syntax::Kind.Catch] {
        mut head: i64 = kid[n, syntax::Role.Callee];
        mut a: i64    = first[n, syntax::Role.Args];
        if[k == syntax::Kind.Catch] {
            set head = kid[n, syntax::Role.Operand];
            set a    = kid[n, syntax::Role.Pattern];
        };
        if[escapes[head] == 1] {
            return 1;
        };
        limit[a != 0] {
            if[escapes[a] == 1] {
                return 1;
            };
            set a = node_next[a];
        };
        return 0;
    };
    if[k == syntax::Kind.Binary] {
        return escapes[kid[n, syntax::Role.Lhs]] | escapes[kid[n, syntax::Role.Rhs]];
    };
    if[k == syntax::Kind.ExprStmt || k == syntax::Kind.Try || (is_block[n] && kid[n, syntax::Role.Body] != 0)] {
        return escapes[sole[n]];
    };
    if[k == syntax::Kind.Bind] {
        // bound to another name: that one carries it
        return mentions[value_of[n]];
    };
    return 0;
}

// 1 when statement s guards the name (a test of it in a condition)
func guards[s: i64] return[i64] {
    expr k = nk[s];
    if[k == syntax::Kind.If || k == syntax::Kind.Guard] {
        return mentions[kid[s, syntax::Role.Cond]];
    };
    return 0;
}

// 1 when the subtree does arithmetic or a deref on the name
func uses_raw[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = nk[n];
    if[k == syntax::Kind.Binary] {
        expr opk = op_of[n];
        expr l   = kid[n, syntax::Role.Lhs];
        expr r   = kid[n, syntax::Role.Rhs];
        if[(opk == syntax::Op.Add || opk == syntax::Op.Sub || opk == syntax::Op.AddWrap || opk == syntax::Op.SubWrap) && (is_name[l] == 1 || is_name[r] == 1)] {
            return 1;
        };
        return uses_raw[l] | uses_raw[r];
    };
    if[k == syntax::Kind.Deref] {
        if[mentions[kid[n, syntax::Role.Operand]] > 0] {
            return 1;
        };
        return 0;
    };
    if[k == syntax::Kind.Apply || k == syntax::Kind.Catch] {
        mut head: i64 = kid[n, syntax::Role.Callee];
        mut a: i64    = first[n, syntax::Role.Args];
        if[k == syntax::Kind.Catch] {
            set head = kid[n, syntax::Role.Operand];
            set a    = kid[n, syntax::Role.Pattern];
        };
        if[uses_raw[head] == 1] {
            return 1;
        };
        limit[a != 0] {
            if[uses_raw[a] == 1] {
                return 1;
            };
            set a = node_next[a];
        };
        return 0;
    };
    if[k == syntax::Kind.Set] {
        return uses_raw[kid[n, syntax::Role.Target]] | uses_raw[kid[n, syntax::Role.Value]];
    };
    if[k == syntax::Kind.As || k == syntax::Kind.Unary] {
        return uses_raw[kid[n, syntax::Role.Operand]];
    };
    if[k == syntax::Kind.Member] {
        return uses_raw[kid[n, syntax::Role.Object]];
    };
    if[k == syntax::Kind.ExprStmt || k == syntax::Kind.Return] {
        return uses_raw[sole[n]];
    };
    if[k == syntax::Kind.Bind] {
        return uses_raw[value_of[n]];
    };
    return 0;
}

// the statements after binding b in its block: what happens to its value
func after_alloc[b: i64] {
    set G_esc_p = name_p[b];
    set G_esc_n = name_n[b];
    // owned results (own T, T!E) are the compiler's to track
    expr t  = decl_ty[b];
    expr tk = t.kind[];
    if[!t.is_none[] && tk != syntax::TypeKind.Int && tk != syntax::TypeKind.RawPtr && tk != syntax::TypeKind.Ptr] {
        return;
    };
    mut s: i64         = node_next[b];
    mut gone: i64      = 0;
    mut checked: i64   = 0;
    mut raw_first: i64 = 0;
    limit[s != 0] {
        if[checked == 0 && raw_first == 0] {
            if[guards[s] == 1] {
                set checked = 1;
            } elif[uses_raw[s] == 1] {
                set raw_first = s;
            };
        };
        if[escapes[s] == 1] {
            set gone = 1;
        };
        set s = node_next[s];
    };
    if[raw_first != 0] {
        report[
            L_NULL_UNGUARDED,
            raw_first,
            cat3[
                "'",
                cstr_at[fe_cstr_of[G_esc_p, G_esc_n]],
                "' comes from an allocation that can fail with 0, and is used before it is tested",
            ],
        ];
    };
    if[gone == 0] {
        report[
            L_UNFREED,
            b,
            cat3[
                "The memory bound to '",
                cstr_at[fe_cstr_of[G_esc_p, G_esc_n]],
                "' is never freed, returned, stored or passed on: it leaks",
            ],
        ];
    };
}

// statements of every block in the subtree, so a binding's followers are known
func alloc_binds[n: i64] {
    if[n == 0] {
        return;
    };
    if[is_stmt_block[n]] {
        mut s: i64 = first[n, syntax::Role.Stmts];
        limit[s != 0] {
            if[nk[s] == syntax::Kind.Bind && is_alloc_call[init_call[s]] == 1] {
                expr sv_b = G_binds;
                expr sv_p = G_idp;
                expr sv_n = G_idn;
                after_alloc[s];
                set G_binds = sv_b;
                set G_idp   = sv_p;
                set G_idn   = sv_n;
            };
            alloc_binds[s];
            set s = node_next[s];
        };
        return;
    };
    expr k = nk[n];
    if[k == syntax::Kind.If] {
        alloc_binds[kid[n, syntax::Role.Then]];
        alloc_binds[kid[n, syntax::Role.Else]];
    } elif[k == syntax::Kind.Limit || k == syntax::Kind.Over] {
        alloc_binds[kid[n, syntax::Role.Body]];
    } elif[k == syntax::Kind.Match] {
        mut a: i64 = first[n, syntax::Role.Arms];
        limit[a != 0] {
            alloc_binds[kid[a, syntax::Role.Body]];
            set a = node_next[a];
        };
    };
}

// shadowed pointers: a walk with the names in scope
mut G_scope: i64 = 0; // vector of binding / parameter nodes

func scope_name_eq[x: i64, p: i64, n: i64] return[i64] {
    if[name_n[x] == n && mem_eq[name_p[x], n, cstr_at[p], n] == 1] {
        return 1;
    };
    return 0;
}

func shadow_walk[n: i64] {
    if[n == 0] {
        return;
    };
    if[is_stmt_block[n]] {
        expr mark  = vec_len[G_scope];
        mut s: i64 = first[n, syntax::Role.Stmts];
        limit[s != 0] {
            if[nk[s] == syntax::Kind.Bind] {
                mut i: i64   = 0;
                mut hit: i64 = 0;
                limit[i < vec_len[G_scope] && hit == 0][i +%= 1] {
                    expr o = vec_at[G_scope, i];
                    if[scope_name_eq[o, name_p[s], name_n[s]] == 1 && is_ptr_ty[decl_ty[o]] == 1] {
                        set hit = 1;
                    };
                };
                if[hit == 1] {
                    report[
                        L_SHADOW_PTR,
                        s,
                        cat3[
                            "'",
                            cstr_at[fe_cstr_of[name_p[s], name_n[s]]],
                            "' hides an outer pointer of the same name",
                        ],
                    ];
                };
                vec_push[G_scope, cstr_at[s]];
            };
            shadow_walk[s];
            set s = node_next[s];
        };
        // drop the block's bindings
        expr keep  = vec_new[];
        mut j: i64 = 0;
        limit[j < mark][j +%= 1] {
            vec_push[keep, cstr_at[vec_at[G_scope, j]]];
        };
        set G_scope = keep;
        return;
    };
    expr k = nk[n];
    if[k == syntax::Kind.If] {
        shadow_walk[kid[n, syntax::Role.Then]];
        shadow_walk[kid[n, syntax::Role.Else]];
    } elif[k == syntax::Kind.Limit || k == syntax::Kind.Over] {
        shadow_walk[kid[n, syntax::Role.Body]];
    } elif[k == syntax::Kind.Match] {
        mut a: i64 = first[n, syntax::Role.Arms];
        limit[a != 0] {
            shadow_walk[kid[a, syntax::Role.Body]];
            set a = node_next[a];
        };
    };
}

func lint_bindings[f: i64] {
    expr body = kid[f, syntax::Role.Body];
    // unused bindings
    set G_binds = vec_new[];
    set G_idp   = vec_new[];
    set G_idn   = vec_new[];
    collect[body];
    mut i: i64 = 0;
    limit[i < vec_len[G_binds]][i +%= 1] {
        expr b = vec_at[G_binds, i];
        expr p = name_p[b];
        expr n = name_n[b];
        if[n > 0 && byte_of[p] != 95 && uses_of[p, n] == 0] {
            expr nm: cstr = cstr_at[fe_cstr_of[p, n]];
            if[value_of[b] != 0 && nk[value_of[b]] == syntax::Kind.Apply] {
                report[
                    L_UNUSED_BINDING,
                    b,
                    cat3[
                        "'",
                        nm,
                        "' is never read: drop it, or call it as a statement to keep it for its effect",
                    ],
                ];
            } else {
                report[
                    L_UNUSED_BINDING,
                    b,
                    cat3["'", nm, "' is never read: drop it, or name it _ if it must stay"],
                ];
            };
        };
    };
    // shadowed pointers
    set G_scope = vec_new[];
    mut pa: i64 = first[f, syntax::Role.Params];
    limit[pa != 0] {
        vec_push[G_scope, cstr_at[pa]];
        set pa = node_next[pa];
    };
    shadow_walk[body];
    // allocations
    alloc_binds[body];
}

// ── @asm: callee-saved registers ──────────────────────────────────────

func reg_callee_saved[p: i64, n: i64] return[i64] {
    expr r = fe_cstr_of[p, n];
    return name_in[
        r,
        "rbx rbp r12 r13 r14 r15 ebx ebp r12d r13d r14d r15d x19 x20 x21 x22 x23 x24 x25 x26 x27 x28 x29 w19 w20 w21 w22 w23 w24 w25 w26 w27 w28 s1 s2 s3 s4 s5 s6 s7 s8 s9 s10 s11 ",
    ];
}

// does the text save the register: push REG, stp/str/sd of it
func saves[t: i64, len: i64, rp: i64, rn: i64] return[i64] {
    mut q: i64 = 0;
    limit[q +% rn <= len][q +%= 1] {
        if[mem_eq[t +% q, rn, cstr_at[rp], rn] == 1 && (q +% rn == len || is_regsep[byte_of[t +% q +% rn]] == 1) && (q == 0 || is_regsep[byte_of[t +% q -% 1]] == 1)] {
            // the line it is on
            mut ls: i64 = q;
            limit[ls > 0 && byte_of[t +% ls -% 1] != 10][ls -%= 1] {};
            limit[ls < q && (byte_of[t +% ls] == 32 || byte_of[t +% ls] == 9)][ls +%= 1] {};
            if[mem_eq[t +% ls, 5, "push ", 5] == 1 || mem_eq[t +% ls, 4, "stp ", 4] == 1 || mem_eq[t +% ls, 4, "str ", 4] == 1 || mem_eq[t +% ls, 3, "sd ", 3] == 1] {
                return 1;
            };
        };
    };
    return 0;
}

func is_regsep[c: i64] return[i64] {
    if[c == 32 || c == 9 || c == 44 || c == 10 || c == 91 || c == 93] {
        return 1;
    };
    return 0;
}

func has_ret[t: i64, len: i64] return[i64] {
    mut q: i64 = 0;
    limit[q +% 3 <= len][q +%= 1] {
        if[mem_eq[t +% q, 3, "ret", 3] == 1 && (q == 0 || is_regsep[byte_of[t +% q -% 1]] == 1) && (q +% 3 == len || is_regsep[byte_of[t +% q +% 3]] == 1)] {
            return 1;
        };
    };
    return 0;
}

func lint_asm[f: i64] {
    expr s = only_stmt[kid[f, syntax::Role.Body]];
    if[s == 0 || sole[s] == 0 || nk[sole[s]] != syntax::Kind.Asm] {
        return;
    };
    expr rb = sole[s];
    if[range_is[name_p[rb], name_n[rb], "@asm"] == 0] {
        return;
    };
    expr t   = lit_p[rb];
    expr len = lit_n[rb];
    // a body that never returns (a context switch that jumps away) owes the
    // caller nothing
    if[has_ret[t, len] == 0] {
        return;
    };
    mut q: i64 = 0;
    limit[q < len] {
        // one line: mnemonic, then its first operand
        mut e: i64 = q;
        limit[e < len && byte_of[t +% e] != 10][e +%= 1] {};
        mut a: i64 = q;
        limit[a < e && (byte_of[t +% a] == 32 || byte_of[t +% a] == 9)][a +%= 1] {};
        mut m: i64 = a;
        limit[m < e && byte_of[t +% m] != 32 && byte_of[t +% m] != 9][m +%= 1] {};
        expr mn    = fe_cstr_of[t +% a, m -% a];
        mut r: i64 = m;
        limit[r < e && (byte_of[t +% r] == 32 || byte_of[t +% r] == 9)][r +%= 1] {};
        mut re: i64 = r;
        limit[re < e && is_regsep[byte_of[t +% re]] == 0][re +%= 1] {};
        if[re > r && name_in[mn, "push pop stp ldp str ldr sd ld cmp test ret b bl br blr j jal jalr call jmp beq bne cbz cbnz tst "] == 0 && byte_of[t +% a] != 47 && byte_of[t +% a] != 35 && reg_callee_saved[t +% r, re -% r] == 1 && saves[t, len, t +% r, re -% r] == 0] {
            report[
                L_ASM_SAVED,
                f,
                cat3[
                    "This @asm body writes the callee-saved register ",
                    cstr_at[fe_cstr_of[t +% r, re -% r]],
                    " without saving it: the caller's value is lost",
                ],
            ];
            return;
        };
        set q = e +% 1;
    };
}

// ── use[...]: names nothing refers to ─────────────────────────────────

// occurrences of the identifier in the text outside [skip0, skip1), not in
// comments or strings
func word_uses[p: i64, n: i64, skip0: i64, skip1: i64] return[i64] {
    mut c: i64 = 0;
    mut q: i64 = 0;
    limit[q < G_srclen] {
        expr ch = byte_of[G_src +% q];
        if[ch == 47 && q +% 1 < G_srclen && byte_of[G_src +% q +% 1] == 47] {
            limit[q < G_srclen && byte_of[G_src +% q] != 10][q +%= 1] {};
            continue;
        };
        if[ch == 34] {
            set q +%= 1;
            limit[q < G_srclen && byte_of[G_src +% q] != 34 && byte_of[G_src +% q] != 10][q +%= 1] {
                if[byte_of[G_src +% q] == 92] {
                    set q +%= 1;
                };
            };
            set q +%= 1;
            continue;
        };
        if[(G_src +% q < skip0 || G_src +% q >= skip1) && q +% n <= G_srclen && mem_eq[G_src +% q, n, cstr_at[p], n] == 1 && (q == 0 || is_identc[byte_of[G_src +% q -% 1]] == 0) && (q +% n == G_srclen || is_identc[byte_of[G_src +% q +% n]] == 0)] {
            set c += 1;
            set q +%= n;
            continue;
        };
        set q +%= 1;
    };
    return c;
}

func is_identc[c: i64] return[i64] {
    if[(c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95] {
        return 1;
    };
    return 0;
}

// --fix for an unused import: drop the use, or keep only the used names
func edit_unused_names[u: i64, all_unused: bool, s0: i64, s1: i64, keep: i64] {
    if[all_unused] {
        edit_delete_stmt[u];
        return;
    };
    // the use without the unused names
    mut fr: i64 = s0;
    limit[fr +% 6 <= s1 && mem_eq[
        fr,
        6,
        " from ",
        6,
    ] == 0 && mem_eq[fr, 6, "\nfrom ", 6] == 0][fr +%= 1] {};
    if[fr +% 6 <= s1] {
        edit_range[s0, s1, cat3["use[", cstr_at[buf_cstr_copy[keep]], cstr_at[fe_cstr_of[fr, s1 -% fr]]]];
    };
}

func lint_uses[items: i64] {
    mut u: i64 = items;
    limit[u != 0] {
        if[nk[u] == syntax::Kind.Use && nd[u].in_root[] && !flags_of[u].is_exported && !flags_of[u].is_foreign && !flags_of[u].is_quoted && !nd[u].is_syntax_import[] && span_of[u, 1] == 1] {
            // (an import that gives syntax forms, book 22.17, is used through them)
            expr s0     = span_start[];
            expr s1     = span_end[];
            expr items0 = first[u, syntax::Role.Items];
            if[items0 != 0] {
                // use[a, b from x]: each name
                mut unused: i64 = 0;
                mut total: i64  = 0;
                expr keep       = buf_new[64];
                mut it: i64     = items0;
                limit[it != 0] {
                    set total += 1;
                    if[word_uses[name_p[it], name_n[it], s0, s1] == 0] {
                        set unused += 1;
                    } else {
                        if[buf_len[keep] > 0] {
                            buf_cstr[keep, ", "];
                        };
                        buf_mem[keep, name_p[it], name_n[it]];
                    };
                    set it = node_next[it];
                };
                mut first: i64 = 1;
                set it         = items0;
                limit[it != 0] {
                    if[word_uses[name_p[it], name_n[it], s0, s1] == 0 && on_at[L_UNUSED_IMPORT, pos_of_node[u]] == 1] {
                        if[first == 1] {
                            edit_unused_names[u, unused == total, s0, s1, keep];
                            set first = 0;
                        };
                        report[
                            L_UNUSED_IMPORT,
                            it,
                            cat3[
                                "'",
                                cstr_at[fe_cstr_of[name_p[it], name_n[it]]],
                                "' is imported and never used",
                            ],
                        ];
                    };
                    set it = node_next[it];
                };
            } else {
                // use[a::b] / use[a::b as c]: the name it binds
                mut bp: i64 = 0;
                mut bn: i64 = 0;
                expr al     = kid[u, syntax::Role.Alias];
                if[al != 0] {
                    set bp = name_p[al];
                    set bn = name_n[al];
                } else {
                    mut x: i64 = first[u, syntax::Role.Path];
                    limit[x != 0] {
                        set bp = name_p[x];
                        set bn = name_n[x];
                        set x  = node_next[x];
                    };
                };
                // the compiler's own import of a program's wrapper (__sigma_zork) is not the
                // user's to remove
                if[bn > 0 && !generated_name[bp, bn] && word_uses[bp, bn, s0, s1] == 0 && on_at[L_UNUSED_IMPORT, pos_of_node[u]] == 1] {
                    edit_delete_stmt[u];
                    report[
                        L_UNUSED_IMPORT,
                        u,
                        cat3["'", cstr_at[fe_cstr_of[bp, bn]], "' is imported and never used"],
                    ];
                };
            };
        };
        set u = node_next[u];
    };
}
