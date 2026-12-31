/*
 * features/expressions/parse — expressions (book ch. 6, 9).
 *
 * Binary operators by precedence, unary operators, postfix forms (calls
 * `f[args]`, fields, indexing, `?`, `catch`) and primaries. `parse_type_or_expr`
 * settles the ambiguity of `name[...]`, which may be a call or a type.
 */

use[at_handle, parse_handle from sigma::compiler::features::effects::parse];
use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    F_CSTR,
    F_PAREN,
    F_PATH,
    F_QUOTE,
    F_RAW,
    F_UNTIL,
    KW_BASE,
    KW_LAST,
    PH_PARSE,
    TOK_SIZE,
    T_AMP,
    T_ANDAND,
    T_ASSIGN_OFS,
    T_ATNAME,
    T_BANG,
    T_BYTE,
    T_CARET,
    T_CHAR,
    T_COLON,
    T_COMMA,
    T_CSTR,
    T_DCOLON,
    T_DOT,
    T_DOTDOT,
    T_EOF,
    T_EQ,
    T_EQEQ,
    T_FATARROW,
    T_FLOAT,
    T_GE,
    T_GT,
    T_HASH,
    T_IDENT,
    T_INT,
    T_LBRACE,
    T_LBRACK,
    T_LE,
    T_LPAREN,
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
    T_QUESTION,
    T_RAWBLOCK,
    T_RBRACE,
    T_RBRACK,
    T_ROTL,
    T_ROTR,
    T_RPAREN,
    T_RSTR,
    T_SEMI,
    T_SHL,
    T_SHR,
    T_SLASH,
    T_STAR,
    T_STARS,
    T_STARSTAR,
    T_STARW,
    T_STR,
    T_TILDE,
    T_XOR,
    from defs
];
use[
    KW_ADDR,
    KW_AND,
    KW_AS,
    KW_CLOSURE,
    KW_COMPTIME,
    KW_DEREF,
    KW_EFFECT,
    KW_EXPR,
    KW_FALSE,
    KW_FUNC,
    KW_IF,
    KW_INFTY,
    KW_ISOLATED,
    KW_MATCH,
    KW_MUT,
    KW_NOR,
    KW_NOT,
    KW_NULL,
    KW_OR,
    KW_OWN,
    KW_TRUE,
    KW_XOR,
    N_ADDR,
    N_APPLY,
    N_ARM,
    N_ARRAYLIT,
    N_AS,
    N_ATNAME,
    N_ATTR,
    N_BINARY,
    N_BLOCKEXPR,
    N_BOOL,
    N_BYTE,
    N_CATCH,
    N_CHAR,
    N_COMPTIME,
    N_DEREF,
    N_FLOAT,
    N_IDENT,
    N_INFTY,
    N_INT,
    N_MEMBER,
    N_NAMEDARG,
    N_NULL,
    N_PARAM,
    N_RANGE,
    N_RAWBLOCK,
    N_STR,
    N_SYMEVAL,
    N_TRY,
    N_TUPLE,
    N_UNARY,
    N_WILD,
    N_WRT,
    W_SWAP,
    W_TAKE,
    W_UNTIL,
    W_WRT,
    from syntax
];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_len,
    buf_mem,
    buf_new,
    cstr_addr,
    cstr_at,
    fe_alloc,
    fe_perm_begin,
    fe_perm_end,
    range_is,
    str_of,
    from rt
];
use[
    node_a,
    node_b,
    node_d,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_c,
    node_set_d,
    node_set_flags,
    node_set_next,
    node_set_toki,
    node_set_tokn,
    node_set_toks,
    from node
];
use[as_tok, tok_txt from records];
use[zork_fix, zork_ref, zork_why from sigma::zork::context];
use[zork_report from sigma::zork::zork];
use[ext_find, parse_ext_use, quote_items from sigma::compiler::core::hooks];
use[gget_G_last_err, gset_G_last_err, is_decl_kw from sigma::compiler::core::hooks];
use[
    accept,
    advance,
    at_id,
    at_range_word,
    close_paren,
    cur_kind,
    cur_tok,
    expect,
    gget_G_pos,
    gget_G_psrc,
    gget_G_toks,
    list_append,
    list_first,
    list_push,
    list_sep,
    node_at,
    node_text,
    parse_error,
    peek_kind,
    report_unclosed,
    skip_balanced,
    sync_to_bracket,
    tok_at,
    from sigma::compiler::infrastructure::parser::cursor
];
use[on_new_line_at from sigma::compiler::core::hooks];
use[is_type_keyword, parse_func_type, parse_type, parse_type_atom from sigma::compiler::core::hooks];
use[parse_arm_body, parse_match from sigma::compiler::core::hooks];
use[parse_block, parse_if from sigma::compiler::core::hooks];
use[parse_closure from sigma::compiler::core::hooks];
use[ctx_enter, ctx_enter_named, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[rawblock_set_asmsigil, rawblock_set_raw, rawblock_set_raw_len from sigma::compiler::features::asm::ast];
use[
    apply_args,
    apply_callee,
    apply_set_args,
    apply_set_callee,
    binary_set_lhs,
    binary_set_operator,
    binary_set_rhs,
    range_set_hi,
    range_set_lo,
    unary_set_operand,
    unary_set_operator,
    from sigma::compiler::features::expressions::ast
];
use[arm_set_body, arm_set_pattern from sigma::compiler::features::match::ast];

// G_nobrace: while parsing a match scrutinee, `{` ends the expression
mut G_nobrace: i64 = 0;

// Recursive expression forms (parentheses, unary chains and right-associative
// operators) share this budget. Keep it well below the native stack limit;
// skip_balanced provides an iterative recovery path for a too-deep group.
const MAX_EXPR_NESTING: i64 = 256;
mut G_expr_nesting: i64     = 0;

// binary operator precedence (book 6.2): larger binds tighter; 0 = not a
// binary operator
// > 0 while an @ast { expression } is parsed: x.(f) is a name hole there
mut G_ast_expr_depth: i64 = 0;

// a binary operator's precedence by token kind, one byte each (0: not one)
mut G_prec: i64 = 0;

export func binop_prec[k: i64] return[i64] {
    if[G_prec == 0] {
        fe_perm_begin[];
        set G_prec = fe_alloc[KW_LAST +% 1];
        fe_perm_end[];
        mut i: i64 = 0;
        limit[i <= KW_LAST][i +%= 1] {
            @unsafe {
                set deref[bitcast[G_prec +% i, rawptr], u8] = prec_of[i] as u8;
            };
        };
    };
    if[k < 0 || k > KW_LAST] {
        return 0;
    };
    @unsafe {
        return deref[bitcast[G_prec +% k, rawptr], u8] as i64;
    };
}

func prec_of[k: i64] return[i64] {
    match k {
        _ where k == T_CARET => return 11,
        _ where k == T_STAR || k == T_SLASH || k == T_PERCENT || k == T_STARSTAR || k == T_STARW || k == T_STARS => return 10,
        _ where k == T_PLUS || k == T_MINUS || k == T_PLUSPLUS || k == T_PLUSW || k == T_MINUSW || k == T_PLUSS || k == T_MINUSS => return 9,
        _ where k == T_SHL || k == T_SHR || k == T_ROTL || k == T_ROTR => return 8,
        _ where k == T_LT || k == T_GT || k == T_LE || k == T_GE => return 7,
        _ where k == T_EQEQ || k == T_NE => return 6,
        _ where k == T_AMP => return 5,
        _ where k == T_XOR => return 4,
        _ where k == T_PIPE => return 3,
        _ where k == T_ANDAND || k == KW_AND => return 2,
        _ where k == T_OROR || k == KW_OR || k == KW_XOR || k == KW_NOR => return 1,
        _ => return 0,
    };
}

export func parse_expr_nobrace[] return[i64] {
    expr save     = G_nobrace;
    set G_nobrace = 1;
    expr e        = parse_expr[0];
    set G_nobrace = save;
    return e;
}

// parse_expr(stop): Pratt loop over binary operators. A nonzero stop is a
// token kind that ends the expression (T_DOTDOT in patterns).
export func parse_expr[stop: i64] return[i64] {
    return parse_binary[1, stop];
}

export func parse_binary[min: i64, stop: i64] return[i64] {
    mut lhs: i64 = parse_unary[];
    limit {
        expr t = cur_tok[];
        expr k = as_tok[t].kind;
        if[k == stop && stop != 0] {
            return lhs;
        };
        if[k == T_DOTDOT && stop == 0 && min <= 1] {
            // a range a..b (slices, loops, patterns)
            advance[];
            expr r = node_at[N_RANGE, t];
            range_set_lo[r, lhs];
            if[starts_expr[cur_kind[]] == 1 && at_range_word[] == 0] {
                range_set_hi[r, parse_binary[2, stop]];
            };
            set lhs = r;
        } else {
            expr p = binop_prec[k];
            if[p == 0 || p < min] {
                return lhs;
            };
            advance[];
            // ^ is right-associative; everything else is left
            mut next_min: i64 = p +% 1;
            if[k == T_CARET] {
                set next_min = p;
            };
            if[starts_expr[cur_kind[]] == 0] {
                // a + ;  -> name the operator whose right side is missing
                expr eb = buf_new[64];
                buf_cstr[eb, "expected an expression after '"];
                buf_mem[eb, tok_txt[t], as_tok[t].len];
                buf_cstr[eb, "'"];
                parse_error[cstr_at[buf_cstr_copy[eb]]];
            };
            expr rhs     = parse_binary[next_min, stop];
            expr b       = node_at[N_BINARY, t];
            mut opk: i64 = k;
            if[k == KW_AND] {
                set opk = T_ANDAND;
            };
            if[k == KW_OR] {
                set opk = T_OROR;
            };
            binary_set_operator[b, opk];
            binary_set_lhs[b, lhs];
            binary_set_rhs[b, rhs];
            set lhs = b;
        };
    };
    return lhs;
}

// can this token start an expression?
export func starts_expr[k: i64] return[i64] {
    if[k == T_RBRACK || k == T_RPAREN || k == T_RBRACE || k == T_COMMA || k == T_SEMI || k == T_FATARROW || k == T_EOF || k == T_EQ] {
        return 0;
    };
    return 1;
}

export func parse_unary[] return[i64] {
    expr t = cur_tok[];
    if[G_expr_nesting >= MAX_EXPR_NESTING] {
        parse_error["expression nesting exceeds the maximum supported depth (256)"];
        expr k = cur_kind[];
        if[k == T_LPAREN || k == T_LBRACK || k == T_LBRACE] {
            // Consume the entire over-nested group without recursing.
            skip_balanced[];
        } else {
            // Drop a unary prefix chain, then consume its operand (or group).
            limit[cur_kind[] == T_MINUS || cur_kind[] == T_BANG || cur_kind[] == T_TILDE || cur_kind[] == T_MINUSW || cur_kind[] == KW_NOT || cur_kind[] == KW_OWN || cur_kind[] == KW_MUT] {
                advance[];
            };
            if[cur_kind[] == T_LPAREN || cur_kind[] == T_LBRACK || cur_kind[] == T_LBRACE] {
                skip_balanced[];
            } elif[cur_kind[] != T_EOF] {
                advance[];
            };
        };
        return node_at[N_WILD, t];
    };
    set G_expr_nesting += 1;
    expr n = parse_unary_inner[];
    set G_expr_nesting -= 1;
    return n;
}

func parse_unary_inner[] return[i64] {
    expr t = cur_tok[];
    expr k = as_tok[t].kind;
    if[k == T_MINUS || k == T_BANG || k == T_TILDE || k == T_MINUSW || k == KW_NOT] {
        advance[];
        expr n       = node_at[N_UNARY, t];
        mut opk: i64 = k;
        if[k == KW_NOT] {
            set opk = T_BANG;
        };
        unary_set_operator[n, opk];
        unary_set_operand[n, parse_unary[]];
        return n;
    };
    if[k == KW_OWN || (k == KW_MUT && peek_kind[1] != KW_EXPR)] {
        // own T / mut slice[T] in type positions inside expressions
        advance[];
        expr n = node_at[N_UNARY, t];
        unary_set_operator[n, k];
        unary_set_operand[n, parse_unary[]];
        return n;
    };
    return parse_postfix[parse_primary[]];
}

// [args]: expressions or name = value
export func parse_args[close: i64] return[i64] {
    // the opener just consumed, for P003 if the list runs into EOF
    expr ot       = tok_at[gget_G_pos[] - 1];
    expr head     = fe_alloc[8];
    mut tail: i64 = 0;
    limit[cur_kind[] != close && cur_kind[] != T_EOF] {
        expr t     = cur_tok[];
        mut a: i64 = 0;
        expr k1    = peek_kind[1];
        if[as_tok[t].kind == T_IDENT && (k1 == T_EQ || (k1 > T_ASSIGN_OFS && k1 < T_ASSIGN_OFS +% 80))] {
            advance[];
            set a = node_text[N_NAMEDARG, t];
            node_set_d[a, advance[]];
            node_set_d[a, as_tok[node_d[a]].kind];
            node_set_c[a, parse_expr[0]];
        } elif[as_tok[t].kind == T_IDENT && k1 == T_COLON && close == T_RBRACK] {
            // a binding in a bracket list (closure params): name: T
            advance[];
            advance[];
            set a = node_text[N_PARAM, t];
            node_set_c[a, parse_type[0]];
        } elif[as_tok[t].kind == T_COLON && k1 == close] {
            // [:] the whole container as a slice (book 6.7)
            advance[];
            set a = node_at[N_RANGE, t];
        } elif[as_tok[t].kind == T_DOTDOT && close == T_RBRACK] {
            // [..b] / [..]: an open-start slice (book 6.10)
            advance[];
            set a = node_at[N_RANGE, t];
            if[cur_kind[] != close] {
                node_set_b[a, cstr_at[parse_expr[0]]];
            };
        } elif[cur_kind[] == T_IDENT && range_is[tok_txt[t], as_tok[t].len, "_"] == 1 && (k1 == T_FATARROW)] {
            advance[];
            set a = node_at[N_WILD, t];
        } else {
            set a = parse_type_or_expr[];
            if[close == T_RBRACK && at_id[W_UNTIL] == 1] {
                // x[a until b]: a half-open slice, empty when a = b (book 6.10)
                expr ut = advance[];
                expr un = node_at[N_RANGE, ut];
                range_set_lo[un, a];
                range_set_hi[un, parse_expr[0]];
                node_set_flags[un, F_UNTIL];
                set a = un;
            };
            if[at_id[W_WRT] == 1] {
                // grad[f wrt x] (book 21.4)
                expr wt = advance[];
                expr wn = node_at[N_WRT, wt];
                node_set_a[wn, cstr_at[a]];
                node_set_b[wn, cstr_at[parse_expr[0]]];
                set a = wn;
            };
        };
        if[cur_kind[] == T_FATARROW] {
            // catch[Pattern => handler] arms inside brackets
            advance[];
            expr arm = node_at[N_ARM, t];
            arm_set_pattern[arm, a];
            arm_set_body[arm, parse_arm_body[]];
            set a = arm;
        };
        set tail = list_push[head, tail, a];
        if[list_sep[close] == 0] {
            break;
        };
    };
    if[cur_kind[] == T_EOF && (as_tok[ot].kind == T_LBRACK || as_tok[ot].kind == T_LPAREN)] {
        report_unclosed[ot];
        return list_first[head];
    };
    if[cur_kind[] != close] {
        if[close == T_RBRACK] {
            expect[close, "']' to close the bracket list"];
        } else {
            expect[close, "')'"];
        };
        sync_to_bracket[];
    } else {
        advance[];
    };
    return list_first[head];
}

// a builtin written name(...): not C's call syntax, so no P001
func paren_builtin[p: i64, n: i64] return[i64] {
    return match str_of[p, n] {
        "sizeof" => 1,
        "alignof" => 1,
        "require_sendable" => 1,
        "typeof" => 1,
        _ => 0,
    };
}

/*
 * @eval[g, x = 2, ...] (book 21.4): the symbolic formula g (a sym binding,
 * or one written in place) applied to its bindings, as N_SYMEVAL over the
 * application g[x = 2, ...]; any other call is n itself
 */
func at_eval[n: i64, t: i64] return[i64] {
    expr c = apply_callee[n];
    if[node_kind[c] != N_ATNAME || range_is[node_a[c], node_b[c], "@eval"] == 0] {
        return n;
    };
    expr g  = apply_args[n];
    expr sn = node_at[N_SYMEVAL, t];
    if[g == 0] {
        parse_error["@eval needs a formula: @eval[g, x = 2]"];
        return sn;
    };
    expr binds = node_next[g];
    if[binds == 0] {
        node_set_a[sn, cstr_at[g]];
        return sn;
    };
    node_set_next[g, 0];
    apply_set_callee[n, g];
    apply_set_args[n, binds];
    node_set_a[sn, cstr_at[n]];
    return sn;
}

export func parse_postfix[e0: i64] return[i64] {
    mut e: i64 = e0;
    limit[e != 0] {
        expr t = cur_tok[];
        expr k = as_tok[t].kind;
        if[k == T_LBRACK] {
            advance[];
            expr n = node_at[N_APPLY, t];
            apply_set_callee[n, e];
            // a call or index: "the bracket list after 'foo'" for Zork
            mut cd: i64 = 0;
            if[node_kind[e] == N_IDENT] {
                set cd = ctx_enter_named[PH_PARSE, "the bracket list after", node_a[e], node_b[e]];
            } else {
                set cd = ctx_enter[PH_PARSE, "the bracket list"];
            };
            apply_set_args[n, parse_args[T_RBRACK]];
            ctx_leave[cd];
            set e = at_eval[n, t];
        } elif[k == T_LPAREN && node_kind[e] == N_IDENT && G_ast_expr_depth > 0 && node_a[e] +% node_b[e] == tok_txt[t] && peek_kind[1] == T_IDENT && peek_kind[2] == T_RPAREN] {
            // get_(f) in an @ast { statements }: one template name, its parts
            // adjacent, as in quoted declarations (comptime/quote)
            advance[];
            advance[];
            expr rp = cur_tok[];
            advance[];
            node_set_b[e, cstr_at[tok_txt[rp] +% as_tok[rp].len -% node_a[e]]];
        } elif[k == T_LPAREN && node_kind[e] == N_IDENT] {
            /*
             * `f(x)`: C's call syntax. Sigma calls with brackets, so this
             * is a parse error at the '(' (book 13.8). The argument list
             * is still parsed as a call, so one habit is one error and
             * the compile keeps going. The builtins Sigma itself spells
             * this way stay accepted: sizeof(T), alignof(T),
             * require_sendable(T) (book 5.13), and typeof (x), whose
             * operand may be parenthesised (book 1.1).
             */
            if[paren_builtin[node_a[e], node_b[e]] == 0] {
                expr wb = buf_new[96];
                buf_cstr[wb, "'"];
                buf_mem[wb, node_a[e], node_b[e]];
                buf_cstr[
                    wb,
                    "' is called with parentheses, but Sigma calls a function with square brackets.",
                ];
                zork_why[cstr_at[buf_cstr_copy[wb]]];
                expr fb = buf_new[96];
                buf_cstr[fb, "Write "];
                buf_mem[fb, node_a[e], node_b[e]];
                buf_cstr[fb, "[x] instead of "];
                buf_mem[fb, node_a[e], node_b[e]];
                buf_cstr[fb, "(x)."];
                zork_fix[cstr_at[buf_cstr_copy[fb]]];
                parse_error["a call is written with square brackets"];
            };
            advance[];
            expr n = node_at[N_APPLY, t];
            apply_set_callee[n, e];
            apply_set_args[n, parse_args[T_RPAREN]];
            node_set_flags[n, F_PAREN];
            set e = n;
        } elif[k == T_DOT || k == T_DCOLON] {
            advance[];
            expr m  = cur_tok[];
            expr mk = as_tok[m].kind;
            if[k == T_DOT && mk == T_LPAREN && G_ast_expr_depth > 0 && peek_kind[1] == T_IDENT && peek_kind[2] == T_RPAREN] {
                // x.(f) in an @ast { expression }: a template name whose
                // text holds the parentheses, filled when the quote is
                // spliced (comptime/quote, book 22.15.1)
                advance[];
                expr hm = cur_tok[];
                advance[];
                advance[];
                expr hb = buf_new[24];
                buf_byte[hb, 40];
                buf_mem[hb, tok_txt[hm], as_tok[hm].len];
                buf_byte[hb, 41];
                expr hn = node_at[N_MEMBER, hm];
                apply_set_callee[hn, e];
                apply_set_args[hn, buf_cstr_copy[hb]];
                node_set_c[hn, buf_len[hb]];
                set e = hn;
            } else {
                if[mk != T_IDENT && mk != T_INT && (mk < KW_BASE || mk > KW_LAST)] {
                    if[k == T_DCOLON] {
                        parse_error["expected a module member name after '::'"];
                    } else {
                        parse_error["expected a member name after '.'"];
                    };
                    return e;
                };
                advance[];
                expr n = node_at[N_MEMBER, m];
                apply_set_callee[n, e];
                apply_set_args[n, tok_txt[m]];
                node_set_c[n, as_tok[m].len];
                if[k == T_DCOLON] {
                    node_set_flags[n, F_PATH];
                };
                set e = n;
            };
        } elif[k == T_QUESTION] {
            advance[];
            expr n = node_at[N_TRY, t];
            apply_set_callee[n, e];
            set e = n;
        } elif[k == KW_AS] {
            advance[];
            expr n = node_at[N_AS, t];
            apply_set_callee[n, e];
            if[cur_kind[] == T_QUESTION] {
                // as? T: the checked optional form
                advance[];
                node_set_flags[n, F_RAW];
            };
            if[cur_kind[] == T_LBRACK] {
                // as[T] / as[truncate, T]
                advance[];
                apply_set_args[n, node_at[N_TUPLE, t]];
                node_set_a[apply_args[n], cstr_at[parse_args[T_RBRACK]]];
            } else {
                apply_set_args[n, parse_type[0]];
            };
            set e = n;
        } elif[k == T_IDENT && range_is[tok_txt[t], as_tok[t].len, "catch"] == 1 && peek_kind[1] == T_LBRACK] {
            advance[];
            advance[];
            expr n = node_at[N_CATCH, t];
            apply_set_callee[n, e];
            apply_set_args[n, parse_args[T_RBRACK]];
            if[cur_kind[] == T_LBRACE] {
                node_set_c[n, parse_block[]];
            };
            set e = n;
        } elif[k == T_LBRACE && node_kind[e] == N_IDENT && G_nobrace == 0 && is_type_like[e] == 1] {
            // not an initializer form in this language; stop here
            return e;
        } else {
            return e;
        };
    };
    return e;
}

// an identifier that can name a type (capitalized or a known type word)
export func is_type_like[e: i64] return[i64] {
    return 0;
}

export func parse_primary[] return[i64] {
    expr t = cur_tok[];
    expr k = as_tok[t].kind;
    if[k == T_IDENT && peek_kind[1] == T_LBRACE && at_handle[] == 1] {
        // handle { } with { }: only when `with {` follows the block (17.9.5)
        return parse_handle[];
    };
    if[k == T_IDENT && ext_find[t, 1] != 0] {
        // an expression extension (book 22.17): its generator's call
        return cstr_addr[parse_ext_use[ext_find[t, 1]]];
    };
    if[k == T_INT] {
        advance[];
        return node_text[N_INT, t];
    };
    if[k == T_FLOAT] {
        advance[];
        return node_text[N_FLOAT, t];
    };
    if[k == T_STR || k == T_RSTR || k == T_CSTR] {
        advance[];
        expr n = node_text[N_STR, t];
        if[k == T_RSTR] {
            node_set_flags[n, F_RAW];
        } elif[k == T_CSTR] {
            // the text starts at the quote, as a plain literal's does
            node_set_flags[n, F_CSTR];
            node_set_a[n, cstr_at[node_a[n] +% 1]];
            node_set_b[n, cstr_at[node_b[n] -% 1]];
        };
        // adjacent literals concatenate? (no: ++ does) — one token
        return n;
    };
    if[k == T_CHAR] {
        advance[];
        return node_text[N_CHAR, t];
    };
    if[k == T_BYTE] {
        advance[];
        return node_text[N_BYTE, t];
    };
    if[k == KW_TRUE || k == KW_FALSE] {
        advance[];
        expr n = node_at[N_BOOL, t];
        if[k == KW_TRUE] {
            node_set_a[n, cstr_at[1]];
        };
        return n;
    };
    if[k == KW_NULL] {
        advance[];
        return node_at[N_NULL, t];
    };
    if[k == KW_INFTY] {
        advance[];
        return node_at[N_INFTY, t];
    };
    if[k == T_IDENT && range_is[tok_txt[t], as_tok[t].len, "typeof"] == 1 && peek_kind[1] != T_LBRACK && peek_kind[1] != T_LPAREN && starts_expr[peek_kind[1]] == 1 && on_new_line_at[gget_G_pos[] +% 1] == 0] {
        // typeof T (prose notation of book 1.x) = typeof[T]
        advance[];
        expr tn = node_at[N_APPLY, t];
        apply_set_callee[tn, node_text[N_IDENT, t]];
        apply_set_args[tn, parse_unary[]];
        return tn;
    };
    if[(at_id[W_TAKE] == 1 || at_id[W_SWAP] == 1) && peek_kind[1] == T_LBRACK] {
        // take[p] / swap[p, v] (book 5.10): builtin operations
        advance[];
        expr kn = node_text[N_IDENT, t];
        node_set_c[kn, k];
        return kn;
    };
    if[k == T_IDENT] {
        advance[];
        if[range_is[tok_txt[t], as_tok[t].len, "_"] == 1] {
            return node_at[N_WILD, t];
        };
        return node_text[N_IDENT, t];
    };
    if[k == KW_ADDR || k == KW_DEREF] {
        advance[];
        if[expect[T_LBRACK, "'['"] == 0] {
            return node_at[N_NULL, t];
        };
        mut n: i64 = 0;
        if[k == KW_ADDR] {
            set n = node_at[N_ADDR, t];
        } else {
            set n = node_at[N_DEREF, t];
        };
        node_set_a[n, cstr_at[parse_expr[0]]];
        // deref[p, T] / addr[x], each with an optional trailing comma
        if[accept[T_COMMA] == 1 && cur_kind[] != T_RBRACK] {
            node_set_b[n, cstr_at[parse_type[0]]];
            accept[T_COMMA];
        };
        expect[T_RBRACK, "']'"];
        return n;
    };
    if[k == KW_MATCH] {
        return parse_match[];
    };
    if[k == KW_COMPTIME && peek_kind[1] == T_LBRACE] {
        advance[];
        expr n = node_at[N_COMPTIME, t];
        node_set_a[n, cstr_at[parse_block[]]];
        return n;
    };

    if[k == KW_IF] {
        return parse_if[];
    };
    if[k == T_LBRACE && G_nobrace == 0] {
        // a block used as a value: { stmts; value }
        expr n = node_at[N_BLOCKEXPR, t];
        node_set_a[n, cstr_at[parse_block[]]];
        return n;
    };
    if[(k == KW_FUNC || k == KW_CLOSURE) && peek_kind[1] != T_LBRACK] {
        // bare func / closure name a callable sub-family (book 1.8): typeof f == closure
        advance[];
        return node_text[N_IDENT, t];
    };
    if[k == KW_FUNC] {
        return parse_func_type[];
    };
    if[k == KW_CLOSURE] {
        return parse_closure[];
    };
    if[k == T_LPAREN] {
        advance[];
        expr first = parse_type_or_expr[];
        if[cur_kind[] == T_COMMA] {
            expr n    = node_at[N_TUPLE, t];
            expr head = fe_alloc[8];
            list_append[head, first];
            limit[accept[T_COMMA] == 1] {
                if[cur_kind[] == T_RPAREN] {
                    break;
                };
                list_append[head, parse_type_or_expr[]];
            };
            close_paren[];
            node_set_a[n, cstr_at[list_first[head]]];
            return n;
        };
        close_paren[];
        return first;
    };
    if[k == T_LBRACK] {
        // array literal [a, b, c]
        advance[];
        expr n = node_at[N_ARRAYLIT, t];
        node_set_a[n, cstr_at[parse_args[T_RBRACK]]];
        return n;
    };
    if[k == T_ATNAME] {
        advance[];
        if[cur_kind[] == T_IDENT && peek_kind[1] == T_RAWBLOCK] {
            // @sigil x86_64 { ... }: the architecture-specific form (book 25.3)
            expr arch = advance[];
            expr raw2 = advance[];
            expr n2   = node_at[N_RAWBLOCK, t];
            rawblock_set_asmsigil[n2, node_text[N_ATNAME, t]];
            rawblock_set_raw[n2, tok_txt[raw2]];
            rawblock_set_raw_len[n2, as_tok[raw2].len];
            node_set_d[n2, node_text[N_IDENT, arch]];
            return n2;
        };
        if[cur_kind[] == T_RAWBLOCK] {
            expr raw_ = advance[];
            expr n    = node_at[N_RAWBLOCK, t];
            node_set_a[n, cstr_at[node_text[N_ATNAME, t]]];
            node_set_b[n, cstr_at[tok_txt[raw_]]];
            node_set_c[n, as_tok[raw_].len];
            return n;
        };
        if[cur_kind[] == T_LBRACE && is_decl_kw[peek_kind[1]] == 1] {
            // @ast { declarations } (book 22.4, 22.8): quoted once, here;
            // each splice is an instance of the tree (comptime/quote)
            expr dn = node_at[N_BLOCKEXPR, t];
            node_set_flags[dn, F_RAW | F_QUOTE];
            node_set_toks[dn, gget_G_toks[]];
            node_set_toki[dn, gget_G_pos[] +% 1];
            skip_balanced[];
            node_set_tokn[dn, gget_G_pos[] -% 1];
            node_set_a[dn, quote_items[dn]];
            return dn;
        };
        if[cur_kind[] == T_LBRACE] {
            // @ast { items }: quoted code
            expr n = node_at[N_BLOCKEXPR, t];
            set G_ast_expr_depth += 1;
            node_set_a[n, cstr_at[parse_block[]]];
            set G_ast_expr_depth -= 1;
            node_set_flags[n, F_QUOTE];
            return n;
        };
        return node_text[N_ATNAME, t];
    };
    if[k == T_STAR] {
        // *T pointer sugar in a type argument
        advance[];
        expr n = node_at[N_UNARY, t];
        node_set_a[n, cstr_at[T_STAR]];
        node_set_b[n, cstr_at[parse_unary[]]];
        return n;
    };
    if[k >= KW_BASE && k <= KW_LAST && is_type_keyword[k] == 1] {
        // int, str, ptr, array, ... in an expression: a type name
        advance[];
        expr n = node_text[N_IDENT, t];
        node_set_c[n, k];
        return n;
    };
    if[k == T_HASH && peek_kind[1] == T_LBRACK] {
        // #[pure] as a value: an attribute for generated code (book 22.7)
        expr an = node_at[N_ATTR, t];
        advance[];
        if[peek_kind[1] != T_RBRACK && peek_kind[1] != T_EOF] {
            // the attribute's word (pure, readonly, ... are keywords)
            expr aw = gget_G_toks[] +% (gget_G_pos[] +% 1) *% TOK_SIZE;
            node_set_a[an, cstr_at[tok_txt[aw]]];
            node_set_b[an, cstr_at[as_tok[aw].len]];
        };
        skip_balanced[];
        return an;
    };
    if[k == T_DOTDOT] {
        // ..hi (open range)
        advance[];
        expr n = node_at[N_RANGE, t];
        if[starts_expr[cur_kind[]] == 1 && at_range_word[] == 0] {
            node_set_b[n, cstr_at[parse_binary[2, 0]]];
        };
        return n;
    };
    if[k >= KW_BASE && k <= KW_LAST && gget_G_pos[] != gget_G_last_err[]] {
        // a reserved word where a name was meant (sym, base, from, to)
        gset_G_last_err[gget_G_pos[]];
        expr b = buf_new[96];
        buf_cstr[b, "Reserved keyword '"];
        buf_mem[b, tok_txt[t], as_tok[t].len];
        zork_ref["B"];
        buf_cstr[b, "' cannot name a value here"];
        zork_report[
            PH_PARSE,
            "P036",
            cstr_at[buf_cstr_copy[b]],
            gget_G_psrc[],
            tok_pos[t],
        ];
    };
    parse_error["expected an expression"];
    return node_at[N_WILD, t];
}

// a bracket argument: a type when it looks like one, else an expression
export func parse_type_or_expr[] return[i64] {
    expr k = cur_kind[];
    if[k == T_STAR || k == KW_OWN || k == KW_FUNC || k == KW_ISOLATED || k == KW_EFFECT] {
        return parse_type[1];
    };
    expr e = parse_expr[0];
    if[cur_kind[] == T_BANG] {
        // T!E inside a bracket list
        expr t = advance[];
        expr b = node_at[N_BINARY, t];
        binary_set_operator[b, T_BANG];
        binary_set_lhs[b, e];
        binary_set_rhs[b, parse_type_atom[]];
        return b;
    };
    return e;
}
