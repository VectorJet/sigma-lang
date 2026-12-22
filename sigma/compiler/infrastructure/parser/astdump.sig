/*
 * compiler/infrastructure/parser/astdump.sig — the AST as S-expressions (sigc --ast),
 * for testing the parser.
 *
 *   (func add (param a (ident i64)) ... (block (return (+ (ident a) ...))))
 */

use[
    N_ADDR,
    N_APPLY,
    N_ARM,
    N_ARRAYLIT,
    N_AS,
    N_ASSIGN,
    N_ATNAME,
    N_ATTR,
    N_BASE,
    N_BINARY,
    N_BIND,
    N_BLOCK,
    N_BLOCKEXPR,
    N_BOOL,
    N_BREAK,
    N_BYTE,
    N_CATCH,
    N_CHAR,
    N_CLOSURE,
    N_COMPTIME,
    N_CONST,
    N_CONSTRAINT,
    N_CONTINUE,
    N_DEFAULTS,
    N_DEFER,
    N_DEREF,
    N_ERRSET,
    N_EXPRSTMT,
    N_FIELD,
    N_FLOAT,
    N_FOREIGN,
    N_FUNC,
    N_GUARD,
    N_HALT,
    N_HANDLE,
    N_HARM,
    N_IDENT,
    N_IF,
    N_INFTY,
    N_INT,
    N_LIMIT,
    N_MATCH,
    N_MEMBER,
    N_MODE,
    N_NAMEDARG,
    N_NULL,
    N_OPAQUE,
    N_OPDECL,
    N_OVER,
    N_PARAM,
    N_PROGRAM,
    N_RANGE,
    N_RAWBLOCK,
    N_RESUME,
    N_RETURN,
    N_SET,
    N_STORE,
    N_STR,
    N_TRY,
    N_TUPLE,
    N_TYPEDEF,
    N_TYPEFUNC,
    N_TYPEUNION,
    N_UNARY,
    N_USE,
    N_VARIANT,
    N_WILD,
    from syntax
];
use[buf_byte, buf_cstr, buf_int, buf_mem, buf_new, cstr_addr, cstr_at, out_buf from rt];
use[node_a, node_b, node_c, node_d, node_flags, node_kind, node_next from node];
use[assign_value, bind_type from sigma::compiler::features::bindings::ast];
use[closure_body, closure_captures, closure_params, closure_ret from sigma::compiler::features::closures::ast];
use[guard_condition, guard_failure, if_cond, if_else, if_then from sigma::compiler::features::controlflow::ast];
use[base_block, base_param, base_value, variant_payload from sigma::compiler::features::declarations::ast];
use[catch_handler from sigma::compiler::features::errors::ast];
use[
    as_operand,
    binary_lhs,
    binary_operator,
    binary_rhs,
    member_name,
    member_name_len,
    member_object,
    range_hi,
    range_lo,
    from sigma::compiler::features::expressions::ast
];
use[func_body, func_generics, func_params, func_ret from sigma::compiler::features::functions::ast];
use[
    limit_body,
    limit_cond,
    limit_init,
    limit_step,
    over_body,
    over_from,
    over_step,
    over_to,
    from sigma::compiler::features::loops::ast
];
use[arm_body, arm_guard, arm_pattern, match_arms, match_scrutinee from sigma::compiler::features::match::ast];
use[typefunc_ret from sigma::compiler::features::types::ast];
use[
    handle_arms,
    handle_body,
    harm_block,
    harm_op,
    harm_params,
    resume_value,
    from sigma::compiler::features::effects::ast
];

export func ast_kind_name[k: i64] return[cstr] {
    // AST tags are dense (1..82), so this exact-key match lowers to a
    // sigIL switch instead of a linear chain of comparisons.
    return cstr_at[match k {
        N_PROGRAM => cstr_addr["program"],
        N_FUNC => cstr_addr["func"],
        N_OPDECL => cstr_addr["op"],
        N_PARAM => cstr_addr["param"],
        N_STORE => cstr_addr["store"],
        N_CONSTRAINT => cstr_addr["constraint"],
        N_DEFAULTS => cstr_addr["defaults"],
        N_FIELD => cstr_addr["field"],
        N_VARIANT => cstr_addr["variant"],
        N_CONST => cstr_addr["const"],
        N_BIND => cstr_addr["bind"],
        N_TYPEDEF => cstr_addr["type"],
        N_USE => cstr_addr["use"],
        N_MODE => cstr_addr["mode"],
        N_ERRSET => cstr_addr["errset"],
        N_FOREIGN => cstr_addr["foreign"],
        N_OPAQUE => cstr_addr["opaque"],
        N_ATTR => cstr_addr["attr"],
        N_BLOCK => cstr_addr["block"],
        N_SET => cstr_addr["set"],
        N_RETURN => cstr_addr["return"],
        N_BREAK => cstr_addr["break"],
        N_CONTINUE => cstr_addr["continue"],
        N_GUARD => cstr_addr["guard"],
        N_HALT => cstr_addr["halt"],
        N_IF => cstr_addr["if"],
        N_LIMIT => cstr_addr["limit"],
        N_OVER => cstr_addr["over"],
        N_MATCH => cstr_addr["match"],
        N_ARM => cstr_addr["arm"],
        N_EXPRSTMT => cstr_addr["exprstmt"],
        N_DEFER => cstr_addr["defer"],
        N_COMPTIME => cstr_addr["comptime"],
        N_BASE => cstr_addr["base"],
        N_ASSIGN => cstr_addr["assign"],
        N_INT => cstr_addr["int"],
        N_FLOAT => cstr_addr["float"],
        N_STR => cstr_addr["str"],
        N_CHAR => cstr_addr["char"],
        N_BYTE => cstr_addr["byte"],
        N_BOOL => cstr_addr["bool"],
        N_NULL => cstr_addr["null"],
        N_INFTY => cstr_addr["infty"],
        N_IDENT => cstr_addr["ident"],
        N_MEMBER => cstr_addr["member"],
        N_APPLY => cstr_addr["apply"],
        N_UNARY => cstr_addr["unary"],
        N_BINARY => cstr_addr["binary"],
        N_ADDR => cstr_addr["addr"],
        N_DEREF => cstr_addr["deref"],
        N_AS => cstr_addr["as"],
        N_NAMEDARG => cstr_addr["named"],
        N_TUPLE => cstr_addr["tuple"],
        N_RANGE => cstr_addr["range"],
        N_TRY => cstr_addr["try"],
        N_CATCH => cstr_addr["catch"],
        N_HANDLE => cstr_addr["handle"],
        N_HARM => cstr_addr["handler-arm"],
        N_RESUME => cstr_addr["resume"],
        N_ARRAYLIT => cstr_addr["array"],
        N_WILD => cstr_addr["_"],
        N_ATNAME => cstr_addr["at"],
        N_RAWBLOCK => cstr_addr["raw"],
        N_TYPEFUNC => cstr_addr["functype"],
        N_TYPEUNION => cstr_addr["union"],
        N_BLOCKEXPR => cstr_addr["blockexpr"],
        N_CLOSURE => cstr_addr["closure"],
        _ => cstr_addr["?"],
    }];
}

// node kinds whose (a, b) is text
export func ast_has_text[k: i64] return[i64] {
    if[k == N_FUNC || k == N_OPDECL || k == N_PARAM || k == N_STORE || k == N_FIELD || k == N_VARIANT || k == N_CONST || k == N_BIND || k == N_TYPEDEF || k == N_MODE || k == N_ERRSET || k == N_OVER] {
        return 1;
    };
    if[k == N_INT || k == N_FLOAT || k == N_STR || k == N_CHAR || k == N_BYTE || k == N_IDENT || k == N_NAMEDARG || k == N_ATNAME || k == N_OPAQUE] {
        return 1;
    };
    return 0;
}

export func ast_dump[n: i64] {
    expr b = buf_new[65536];
    ast_dump_node[b, n, 0];
    buf_byte[b, 10];
    out_buf[1, b];
}

export func ast_dump_list[b: i64, n: i64, depth: i64] {
    mut x: i64 = n;
    limit[x != 0] {
        ast_dump_node[b, x, depth];
        set x = node_next[x];
    };
}

export func ast_indent[b: i64, depth: i64] {
    buf_byte[b, 10];
    mut k: i64 = 0;
    limit[k < depth][k +%= 1] {
        buf_cstr[b, "  "];
    };
}

func ast_dump_bind_children[b: i64, n: i64, depth: i64, k: i64] {
    ast_dump_node[b, bind_type[n], depth +% 1];
    if[k != N_PARAM && k != N_TYPEDEF] {
        ast_dump_node[b, node_d[n], depth +% 1];
    };
}

func ast_dump_store_children[b: i64, n: i64, depth: i64] {
    ast_dump_node[b, node_d[n], depth +% 1];
    ast_dump_list[b, node_c[n], depth +% 1];
}

func ast_dump_set_children[b: i64, n: i64, depth: i64] {
    ast_dump_node[b, node_a[n], depth +% 1];
    ast_dump_node[b, assign_value[n], depth +% 1];
}

func ast_dump_call_children[b: i64, n: i64, depth: i64] {
    ast_dump_node[b, node_a[n], depth +% 1];
    ast_dump_list[b, node_b[n], depth +% 1];
    if[node_kind[n] == N_CATCH && node_c[n] != 0] {
        ast_dump_node[b, catch_handler[n], depth +% 1];
    };
}

func ast_dump_use_items[b: i64, items: i64, depth: i64] {
    mut it: i64 = items;
    limit[it != 0] {
        ast_indent[b, depth];
        buf_cstr[b, "(item "];
        buf_mem[b, node_a[it], node_b[it]];
        if[node_c[it] != 0] {
            buf_cstr[b, " as "];
            buf_mem[b, node_a[node_c[it]], node_b[node_c[it]]];
        };
        buf_byte[b, 41];
        set it = node_next[it];
    };
}

func ast_dump_as_children[b: i64, n: i64, depth: i64] {
    ast_dump_node[b, as_operand[n], depth +% 1];
    if[node_b[n] != 0] {
        ast_dump_node[b, node_b[n], depth +% 1];
    };
}

export func ast_dump_node[b: i64, n: i64, depth: i64] {
    ast_indent[b, depth];
    if[n == 0] {
        buf_cstr[b, "()"];
        return;
    };
    expr k = node_kind[n];
    buf_byte[b, 40];
    buf_cstr[b, ast_kind_name[k]];
    if[ast_has_text[k] == 1 && node_a[n] != 0] {
        buf_byte[b, 32];
        buf_mem[b, node_a[n], node_b[n]];
    };
    if[k == N_BOOL] {
        buf_byte[b, 32];
        buf_int[b, node_a[n]];
    };
    if[k == N_UNARY || k == N_BINARY || k == N_SET || k == N_ASSIGN] {
        buf_cstr[b, " op="];
        if[k == N_UNARY || k == N_BINARY] {
            buf_int[b, binary_operator[n]];
        } else {
            buf_int[b, node_c[n]];
        };
    };
    if[k == N_MEMBER] {
        buf_byte[b, 32];
        buf_mem[b, member_name[n], member_name_len[n]];
    };
    if[k == N_USE && node_c[n] != 0] {
        buf_cstr[b, " as="];
        buf_mem[b, node_a[node_c[n]], node_b[node_c[n]]];
    };
    if[node_flags[n] != 0] {
        buf_cstr[b, " flags="];
        buf_int[b, node_flags[n]];
    };
    // children
    match k {
        N_PROGRAM => { ast_dump_list[b, node_a[n], depth +% 1]; },
        N_BLOCK => { ast_dump_list[b, node_a[n], depth +% 1]; },
        N_TUPLE => { ast_dump_list[b, node_a[n], depth +% 1]; },
        N_ARRAYLIT => { ast_dump_list[b, node_a[n], depth +% 1]; },
        N_TYPEUNION => { ast_dump_list[b, node_a[n], depth +% 1]; },
        N_USE => {
            ast_dump_list[b, node_a[n], depth +% 1];
            ast_dump_use_items[b, node_d[n], depth +% 1];
        },
        N_FUNC => {
            ast_dump_list[b, func_generics[n], depth +% 1];
            ast_dump_list[b, func_params[n], depth +% 1];
            ast_dump_node[b, func_ret[n], depth +% 1];
            ast_dump_node[b, func_body[n], depth +% 1];
        },
        N_OPDECL => {
            ast_dump_list[b, func_generics[n], depth +% 1];
            ast_dump_list[b, func_params[n], depth +% 1];
            ast_dump_node[b, func_ret[n], depth +% 1];
            ast_dump_node[b, func_body[n], depth +% 1];
        },
        N_PARAM => { ast_dump_bind_children[b, n, depth, k]; },
        N_FIELD => { ast_dump_bind_children[b, n, depth, k]; },
        N_CONST => { ast_dump_bind_children[b, n, depth, k]; },
        N_BIND => { ast_dump_bind_children[b, n, depth, k]; },
        N_TYPEDEF => { ast_dump_bind_children[b, n, depth, k]; },
        N_STORE => { ast_dump_store_children[b, n, depth]; },
        N_ERRSET => { ast_dump_store_children[b, n, depth]; },
        N_FOREIGN => { ast_dump_store_children[b, n, depth]; },
        N_VARIANT => { ast_dump_list[b, variant_payload[n], depth +% 1]; },
        N_SET => { ast_dump_set_children[b, n, depth]; },
        N_ASSIGN => { ast_dump_set_children[b, n, depth]; },
        N_RETURN => { ast_dump_node[b, node_a[n], depth +% 1]; },
        N_EXPRSTMT => { ast_dump_node[b, node_a[n], depth +% 1]; },
        N_DEFER => { ast_dump_node[b, node_a[n], depth +% 1]; },
        N_COMPTIME => { ast_dump_node[b, node_a[n], depth +% 1]; },
        N_ADDR => { ast_dump_node[b, node_a[n], depth +% 1]; },
        N_TRY => { ast_dump_node[b, node_a[n], depth +% 1]; },
        N_BLOCKEXPR => { ast_dump_node[b, node_a[n], depth +% 1]; },
        N_IF => {
            ast_dump_node[b, if_cond[n], depth +% 1];
            ast_dump_node[b, if_then[n], depth +% 1];
            if[if_else[n] != 0] {
                ast_dump_node[b, if_else[n], depth +% 1];
            };
        },
        N_GUARD => {
            ast_dump_node[b, guard_condition[n], depth +% 1];
            ast_dump_node[b, guard_failure[n], depth +% 1];
        },
        N_LIMIT => {
            ast_dump_node[b, limit_init[n], depth +% 1];
            ast_dump_node[b, limit_cond[n], depth +% 1];
            ast_dump_node[b, limit_step[n], depth +% 1];
            ast_dump_node[b, limit_body[n], depth +% 1];
        },
        N_OVER => {
            ast_dump_node[b, over_from[n], depth +% 1];
            ast_dump_node[b, over_to[n], depth +% 1];
            ast_dump_node[b, over_step[n], depth +% 1];
            ast_dump_node[b, over_body[n], depth +% 1];
        },
        N_MATCH => {
            ast_dump_node[b, match_scrutinee[n], depth +% 1];
            ast_dump_list[b, match_arms[n], depth +% 1];
        },
        N_ARM => {
            ast_dump_node[b, arm_pattern[n], depth +% 1];
            if[arm_guard[n] != 0] {
                ast_dump_node[b, arm_guard[n], depth +% 1];
            };
            ast_dump_node[b, arm_body[n], depth +% 1];
        },
        N_BASE => {
            ast_dump_node[b, base_param[n], depth +% 1];
            ast_dump_node[b, base_value[n], depth +% 1];
            ast_dump_node[b, base_block[n], depth +% 1];
        },
        N_MEMBER => { ast_dump_node[b, member_object[n], depth +% 1]; },
        N_UNARY => { ast_dump_node[b, node_b[n], depth +% 1]; },
        N_APPLY => { ast_dump_call_children[b, n, depth]; },
        N_CATCH => { ast_dump_call_children[b, n, depth]; },
        N_BINARY => {
            ast_dump_node[b, binary_lhs[n], depth +% 1];
            ast_dump_node[b, binary_rhs[n], depth +% 1];
        },
        N_DEREF => { ast_dump_as_children[b, n, depth]; },
        N_AS => { ast_dump_as_children[b, n, depth]; },
        N_NAMEDARG => { ast_dump_node[b, node_c[n], depth +% 1]; },
        N_RANGE => {
            ast_dump_node[b, range_lo[n], depth +% 1];
            ast_dump_node[b, range_hi[n], depth +% 1];
        },
        N_TYPEFUNC => {
            ast_dump_list[b, node_a[n], depth +% 1];
            ast_dump_node[b, typefunc_ret[n], depth +% 1];
        },
        N_HANDLE => {
            ast_dump_node[b, handle_body[n], depth +% 1];
            ast_dump_list[b, handle_arms[n], depth +% 1];
        },
        N_HARM => {
            ast_dump_node[b, harm_op[n], depth +% 1];
            ast_dump_list[b, harm_params[n], depth +% 1];
            ast_dump_node[b, harm_block[n], depth +% 1];
        },
        N_RESUME => { ast_dump_node[b, resume_value[n], depth +% 1]; },
        N_CLOSURE => {
            ast_dump_list[b, closure_captures[n], depth +% 1];
            ast_dump_list[b, closure_params[n], depth +% 1];
            ast_dump_node[b, closure_ret[n], depth +% 1];
            ast_dump_node[b, closure_body[n], depth +% 1];
        },
        _ => {},
    };
    buf_byte[b, 41];
}
