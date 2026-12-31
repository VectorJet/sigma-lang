// features/controlflow/parse — blocks and conditionals (book ch. 10).
//
//   { statements }      if[c] { } elif[c] { } else { }

use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[PH_PARSE, T_EOF, T_LBRACE, T_LBRACK, T_RBRACE, T_RBRACK, T_RPAREN, T_SEMI from defs];
use[KW_ELIF, KW_ELSE, KW_IF, N_BLOCK, N_GUARD, N_IF from syntax];
use[fe_alloc from rt];
use[zork_insert from sigma::zork::context];
use[zork_report from sigma::zork::zork];
use[parse_stmt from sigma::compiler::core::hooks];
use[
    accept,
    advance,
    ctx_fill_parse,
    cur_kind,
    cur_tok,
    expect,
    fix_replace,
    gget_G_pos,
    gget_G_psrc,
    inside,
    list_first,
    list_push,
    node_at,
    parse_error,
    skip_balanced,
    tok_quote,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_expr, parse_expr_nobrace from sigma::compiler::features::expressions::parse];
use[ctx_enter, ctx_enter_part, ctx_leave from sigma::compiler::infrastructure::context::scope];
use[
    block_set_statements,
    guard_set_condition,
    guard_set_failure,
    if_set_cond,
    if_set_else,
    if_set_then,
    from sigma::compiler::features::controlflow::ast
];

/*
 * { statements }
 * parse_block: the construct is on the parser context stack while it is parsed
 * blocks nest this deep at most: deeper input is reported, not recursed into,
 * so an adversarial file cannot exhaust sigc's stack (fuzzed: 100k levels
 * overflowed it before the limit)
 */
const MAX_BLOCK_NESTING: i64 = 4096;
mut G_block_nesting: i64     = 0;

export func parse_block[] return[i64] {
    if[G_block_nesting >= MAX_BLOCK_NESTING && cur_kind[] == T_LBRACE] {
        expr t = cur_tok[];
        parse_error["block nesting exceeds the maximum supported depth (4096)"];
        skip_balanced[];
        return node_at[N_BLOCK, t];
    };
    set G_block_nesting += 1;
    expr pd = ctx_enter_part[PH_PARSE, "the body"];
    expr r  = parse_block_in[];
    ctx_leave[pd];
    set G_block_nesting -= 1;
    return r;
}

func parse_block_in[] return[i64] {
    expr t = cur_tok[];
    expr n = node_at[N_BLOCK, t];
    if[expect[T_LBRACE, "'{'"] == 0] {
        return n;
    };
    expr head     = fe_alloc[8];
    mut tail: i64 = 0;
    limit[inside[T_RBRACE] == 1] {
        if[cur_kind[] == T_RPAREN || cur_kind[] == T_RBRACK] {
            // a closer of the wrong kind where the block's '}' belongs:
            // diagnose it and take it as the '}'
            fix_replace[tok_quote[cur_tok[]], "'}'"];
            parse_error["mismatched closing delimiter: expected '}' to close the block"];
            advance[];
            block_set_statements[n, list_first[head]];
            return n;
        };
        expr before = gget_G_pos[];
        expr s      = parse_stmt[];
        set tail    = list_push[head, tail, s];
        if[gget_G_pos[] == before] {
            parse_error["expected a statement"];
            advance[];
        };
    };
    if[cur_kind[] == T_EOF] {
        zork_insert["the '}' that closes it"];
        ctx_fill_parse["", cur_tok[]];
        zork_report[
            PH_PARSE,
            "P003",
            "Unclosed delimiter: this '{' is never closed",
            gget_G_psrc[],
            tok_pos[t],
        ];
    } else {
        advance[];
    };
    block_set_statements[n, list_first[head]];
    return n;
}

// if[c] { } elif[c] { } else { }
// parse_if: the construct is on the parser context stack while it is parsed
export func parse_if[] return[i64] {
    expr pd = ctx_enter[PH_PARSE, "the if statement"];
    expr r  = parse_if_in[];
    ctx_leave[pd];
    return r;
}

func parse_if_in[] return[i64] {
    expr t = advance[];
    expr n = node_at[N_IF, t];
    if[accept[T_LBRACK] == 1] {
        if_set_cond[n, parse_expr[0]];
        // `if[c) {`: take the ')' for the ']' so the body still parses
        if[expect[T_RBRACK, "']' after the condition"] == 0 && cur_kind[] == T_RPAREN] {
            advance[];
        };
    } else {
        // if cond { ... }: accepted, the bracketed form is canonical
        if_set_cond[n, parse_expr_nobrace[]];
    };
    if_set_then[n, parse_block[]];
    if[cur_kind[] == KW_ELIF] {
        if_set_else[n, parse_if[]];
    } elif[accept[KW_ELSE] == 1] {
        if[cur_kind[] == KW_IF] {
            if_set_else[n, parse_if[]];
        } else {
            if_set_else[n, parse_block[]];
        };
    };
    return n;
}

// guard[condition] else { failure } — failure must not fall through.
export func parse_guard[] return[i64] {
    expr t = advance[];
    expr n = node_at[N_GUARD, t];
    if[expect[T_LBRACK, "'[' after guard"] != 0] {
        guard_set_condition[n, parse_expr[0]];
        if[expect[T_RBRACK, "']' after the guard condition"] == 0 && cur_kind[] == T_RPAREN] {
            advance[];
        };
    };
    expect[KW_ELSE, "'else' after the guard condition"];
    guard_set_failure[n, parse_block[]];
    accept[T_SEMI];
    return n;
}
