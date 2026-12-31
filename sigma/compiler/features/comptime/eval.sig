/*
 * compiler/features/comptime/eval.sig — compile-time execution (book ch. 21, 22.1-22.2): an
 * interpreter for the pure subset of Sigma over the checked AST.
 *
 * Work arrives from sema as pending items, run once every body is checked:
 *   1  a const whose initializer calls a function (or holds a comptime
 *      block): its value is computed and the initializer becomes a literal
 *   2  a comptime { ... } expression inside a function: folded to a literal
 *   3  a comptime { ... } statement: run for its effects (none yet)
 *   4  a call to a comptime func: folded, or S060
 *
 * Values are arbitrary-precision integers (bigint.sig; bool and char as
 * integers), as the book's CTV_Int is: a result is range-checked only when
 * it materializes into a typed slot. The other CTVs of book 21.1 are boxed
 * records told apart by their first word (a bigint's is its sign, 0 or 1),
 * one store each (float_value ... type_value, below):
 *   CV_FLOAT  an f64 (exact IEEE arithmetic)
 *   CV_STR    a str
 *   CV_AGG    a store instance (or a payload tuple): its items follow
 *   CV_UNION  a variant and its payload
 *   CV_CODE   code (book 22.4), of a CODE_* category
 *   CV_TYPE   a type (book 22.15.6); its node names it where it is spliced
 */

use[tok_pos from sigma::compiler::infrastructure::lexer::scanner];
use[
    AK_CALL,
    AK_CLOG,
    AK_CODE,
    AK_CONSTREF,
    AK_FIELD,
    AK_GENCALL,
    AK_IN,
    AK_INDEX,
    AK_INSTANCE,
    AK_LEN,
    AK_MODREF,
    AK_OUT,
    AK_PRINT,
    AK_SCAN,
    AK_SIZEOF,
    AK_VARIANT,
    AK_ZORK,
    CODE_DECLS,
    CODE_EXPR,
    CODE_FIELD,
    CODE_FIELD_OF,
    CODE_INPLACE,
    CODE_PARSER,
    CODE_STMTS,
    F_COMPTIME,
    F_CONTRACT_OFF,
    F_MUT,
    F_NOSEMI,
    F_QUOTE,
    F_RAW,
    F_RAWBODY,
    F_REVERSE,
    F_UNTIL,
    OPT_CONTRACT_OFF,
    OPT_DENY_UNCHECKED,
    OPT_REPORT_CHECKS,
    PH_PARSE,
    SK_CONST,
    SK_FUNC,
    SK_LOCAL,
    SK_PARAM,
    SUB_CODE,
    SUB_NAME,
    SUB_STR,
    SUB_VALUE,
    TOK_SIZE,
    TY_ARRAY,
    TY_BOOL,
    TY_ERROR,
    TY_F32,
    TY_F64,
    TY_INT,
    TY_NULL,
    TY_PTR,
    TY_SLICE,
    TY_STORE,
    TY_TUPLE,
    TY_TYPE,
    TY_UNION,
    T_AMP,
    T_ANDAND,
    T_ASSIGN_OFS,
    T_BANG,
    T_CARET,
    T_EOF,
    T_EQ,
    T_EQEQ,
    T_GE,
    T_GT,
    T_IDENT,
    T_LBRACE,
    T_LE,
    T_LT,
    T_MINUS,
    T_MINUSW,
    T_NE,
    T_OROR,
    T_PERCENT,
    T_PIPE,
    T_PLUS,
    T_PLUSPLUS,
    T_PLUSW,
    T_SHL,
    T_SHR,
    T_SLASH,
    T_STAR,
    T_STARW,
    T_TILDE,
    T_XOR,
    from defs
];
use[
    N_APPLY,
    N_ARRAYLIT,
    N_AS,
    N_ASSIGN,
    N_ATNAME,
    N_BINARY,
    N_BIND,
    N_BLOCK,
    N_BLOCKEXPR,
    N_BOOL,
    N_BREAK,
    N_BYTE,
    N_CHAR,
    N_COMPTIME,
    N_CONST,
    N_CONTINUE,
    N_EXPRSTMT,
    N_FIELD,
    N_FLOAT,
    N_FUNC,
    N_GUARD,
    N_HALT,
    N_IDENT,
    N_IF,
    N_INT,
    N_LIMIT,
    N_MATCH,
    N_MEMBER,
    N_NAMEDARG,
    N_NULL,
    N_OPAQUE,
    N_OVER,
    N_RANGE,
    N_RETURN,
    N_SET,
    N_STORE,
    N_STR,
    N_TUPLE,
    N_TYPEDEF,
    N_TYPEFUNC,
    N_TYPEUNION,
    N_UNARY,
    N_VARIANT,
    N_WILD,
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
    byte_at,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_len,
    err_cstr,
    err_mem,
    fe_alloc,
    fe_alloc_total,
    fe_grow,
    fe_perm_begin,
    fe_perm_end,
    mem_eq,
    opt_on,
    range_is,
    from rt
];
use[
    node_a,
    node_b,
    node_binding,
    node_c,
    node_clone,
    node_con,
    node_copy,
    node_d,
    node_e,
    node_f,
    node_flags,
    node_kind,
    node_next,
    node_set_a,
    node_set_b,
    node_set_binding,
    node_set_c,
    node_set_con,
    node_set_d,
    node_set_e,
    node_set_f,
    node_set_flags,
    node_set_next,
    node_set_ty,
    node_src,
    node_symbol,
    node_toki,
    node_tokn,
    node_toks,
    node_ty,
    node_variant,
    from node
];
use[as_subst, as_sym, as_tok, as_ty, as_variant, subst_at, subst_new, sym_h, symbol, tok_txt, ty_h from records];
use[inst_store_arg from sigma::compiler::features::generics::check];
use[zork_ref from sigma::zork::context];
use[zork_error_count, zork_report from sigma::zork::zork];
use[hex_val from sigma::compiler::infrastructure::lexer::scanner];
use[
    gget_G_qclone_n,
    gset_G_qclone_lim,
    quote_clone,
    quote_clone_list,
    quote_hygiene,
    from sigma::compiler::features::comptime::quote
];
use[
    gget_G_attr_flags,
    gget_G_last_err,
    gset_G_attr_flags,
    gset_G_last_err,
    parse_stmt,
    from sigma::compiler::infrastructure::parser::program
];
use[
    advance,
    cur_kind,
    cur_load,
    cur_tok,
    gget_G_ntoks,
    gget_G_pos,
    gget_G_psrc,
    gget_G_toks,
    gset_G_psrc,
    list_append,
    node_text,
    tok_copy,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_type from sigma::compiler::features::types::parse];
use[parse_expr from sigma::compiler::features::expressions::parse];
use[parse_block from sigma::compiler::features::controlflow::parse];
use[ty_align, ty_is_float, ty_size, ty_void from sigma::compiler::infrastructure::types::database];
use[meta_family_of, meta_name from sigma::compiler::meta::types::family];
use[cur_module from sigma::compiler::infrastructure::types::scope];
use[sema_ensure_checked from sigma::compiler::infrastructure::sema::driver];
use[sema_module_name, sema_module_prog from sigma::compiler::infrastructure::sema::modules];
use[msg_name, msg_types, sem_actual, sem_err, sem_warn from sigma::compiler::infrastructure::sema::report];
use[ctx_stamp from sigma::compiler::infrastructure::context::inject];
use[mk_node from sigma::compiler::features::contracts::check];
use[attribute_flag, module_decl from sigma::compiler::features::comptime::check];
use[gen_target_module, gen_value_instance from sigma::compiler::features::comptime::generate];
use[ev_decl_counts from sigma::compiler::features::comptime::events];
use[type_kind_name from sigma::compiler::meta::ladder::reflect];
use[type_matches from sigma::compiler::meta::ladder::compare];
use[resolve_type from sigma::compiler::features::types::check];
use[zork_lang_raise_now from sigma::compiler::features::zork::check];
use[char_lit_value from sigma::compiler::features::expressions::check];
use[count_args from sigma::compiler::features::functions::check];
use[member_find, store_ensure from sigma::compiler::features::declarations::layout];
use[
    bi_add,
    bi_bits,
    bi_bitwise,
    bi_cmp,
    bi_divmod,
    bi_fits,
    bi_from,
    bi_hex,
    bi_is_zero,
    bi_mul,
    bi_neg,
    bi_parse,
    bi_pow,
    bi_rem,
    bi_shl,
    bi_shr,
    bi_sub,
    bi_text,
    bi_to_i64,
    bi_with_sign,
    bi_wrap,
    from bigint
];
use[bi_exp, bi_round from bigfloat];
use[assign_operator, assign_value, bind_init from sigma::compiler::features::bindings::ast];
use[
    block_statements,
    guard_condition,
    guard_failure,
    if_cond,
    if_else,
    if_then,
    return_value,
    from sigma::compiler::features::controlflow::ast
];
use[const_init, field_default, field_name, field_name_len from sigma::compiler::features::declarations::ast];
use[
    apply_args,
    apply_callee,
    as_operand,
    ast_float_text,
    ast_int_text,
    binary_lhs,
    binary_operator,
    binary_rhs,
    exprstmt_expr,
    float_text_len,
    int_text_len,
    member_name,
    member_name_len,
    member_object,
    namedarg_name,
    namedarg_name_len,
    namedarg_operator,
    namedarg_value,
    range_hi,
    range_lo,
    str_token,
    str_token_len,
    unary_operand,
    unary_operator,
    from sigma::compiler::features::expressions::ast
];
use[
    limit_body,
    limit_cond,
    limit_init,
    limit_step,
    over_body,
    over_from,
    over_name_len,
    over_step,
    over_to,
    from sigma::compiler::features::loops::ast
];
use[match_arms, match_scrutinee from sigma::compiler::features::match::ast];
use[typeunion_member from sigma::compiler::features::types::ast];

// IEEE double arithmetic on bit patterns (book 21.1: CTV_Float is an f64)
export func cf_add[a: i64, b: i64] return[i64] {
    @unsafe {
        return bitcast[bitcast[a, f64] + bitcast[b, f64], i64];
    };
}

export func cf_sub[a: i64, b: i64] return[i64] {
    @unsafe {
        return bitcast[bitcast[a, f64] - bitcast[b, f64], i64];
    };
}

export func cf_mul[a: i64, b: i64] return[i64] {
    @unsafe {
        return bitcast[bitcast[a, f64] * bitcast[b, f64], i64];
    };
}

export func cf_div[a: i64, b: i64] return[i64] {
    @unsafe {
        return bitcast[bitcast[a, f64] / bitcast[b, f64], i64];
    };
}

// -1 less, 0 equal, 1 greater, 2 unordered
export func cf_cmp[a: i64, b: i64] return[i64] {
    @unsafe {
        expr x = bitcast[a, f64];
        expr y = bitcast[b, f64];
        if[x < y] {
            return 0 - 1;
        };
        if[x > y] {
            return 1;
        };
        if[x == y] {
            return 0;
        };
        return 2;
    };
}

export func cf_from_int[a: i64] return[i64] {
    @unsafe {
        return bitcast[a as f64, i64];
    };
}

// the bits of the f64 past the largest
const CF_INFINITY: i64 = 0x7ff0000000000000;

// the float nearest to the integer a >= 0
func cf_from_big[a: i64] return[i64] {
    @unsafe {
        mut f: f64 = bi_round[a] as f64;
        mut k: i64 = bi_exp[];
        if[k > 1024] {
            return CF_INFINITY;
        };
        limit[k > 0][k -%= 1] {
            set f = f * 2.0;
        };
        return bitcast[f, i64];
    };
}

export func cf_to_int[a: i64] return[i64] {
    @unsafe {
        return bitcast[a, f64] as i64;
    };
}

// round to f32 and back
export func cf_round32[a: i64] return[i64] {
    @unsafe {
        expr x = bitcast[a, f64] as f32;
        return bitcast[x as f64, i64];
    };
}

/*
 * the boxed values: each starts with its CV_* kind (cv_kind tells them
 * apart from a bigint, whose first word is its sign)
 */
store float_value {
    mut kind: i64; // CV_FLOAT
    mut bits: i64; // the f64's bits
}

store str_value {
    mut kind: i64; // CV_STR
    mut data: i64;
    mut len:  i64;
}

// a store instance or a tuple: count items follow the header (cv_item)
store agg_value {
    mut kind:  i64; // CV_AGG
    mut ty:    i64; // the store type (0: a tuple)
    mut count: i64;
}

store union_value {
    mut kind:    i64; // CV_UNION
    mut ty:      i64; // the union type
    mut index:   i64; // the variant's discriminant
    mut payload: i64; // its value (0: none)
}

// code (book 22.4); a parser object (CODE_PARSER) also has its tokens
store code_value {
    mut kind:     i64; // CV_CODE
    mut node:     i64; // the node or list
    mut category: i64; // CODE_*
    mut aux:      i64; // CODE_PARSER: its token copy; CODE_FIELD_OF: the store declaration
    mut count:    i64; // CODE_PARSER: how many
    mut cursor:   i64; // CODE_PARSER: the next one to read
}

store type_value {
    mut kind: i64; // CV_TYPE
    mut ty:   i64;
    mut node: i64; // what names it where it is spliced
}

// the evaluator's state, kept across a nested evaluation (cte_save)
store cte_state {
    mut n:         i64;
    mut frame:     i64; // G_cte_base: the first binding of the running call
    mut depth:     i64;
    mut module:    i64;
    mut failed:    i64;
    mut sig:       i64;
    mut mut_count: i64;
    mut quiet:     i64;
    mut rtcode:    i64;
    mut ret:       i64;
    mut site:      i64;
    mut gen:       i64;
    mut prov:      i64;
}

func as_float_value[v: i64] return[ptr[float_value]] {
    @unsafe {
        return bitcast[v, ptr[float_value]];
    };
}

func as_str_value[v: i64] return[ptr[str_value]] {
    @unsafe {
        return bitcast[v, ptr[str_value]];
    };
}

func as_agg_value[v: i64] return[ptr[agg_value]] {
    @unsafe {
        return bitcast[v, ptr[agg_value]];
    };
}

func as_union_value[v: i64] return[ptr[union_value]] {
    @unsafe {
        return bitcast[v, ptr[union_value]];
    };
}

func as_code_value[v: i64] return[ptr[code_value]] {
    @unsafe {
        return bitcast[v, ptr[code_value]];
    };
}

func as_type_value[v: i64] return[ptr[type_value]] {
    @unsafe {
        return bitcast[v, ptr[type_value]];
    };
}

func as_cte_state[r: i64] return[ptr[cte_state]] {
    @unsafe {
        return bitcast[r, ptr[cte_state]];
    };
}

// item i of an aggregate
func cv_item[v: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[v +% sizeof[agg_value] as i64 +% i *% 8, ptr[i64]]];
    };
}

func cv_set_item[v: i64, i: i64, x: i64] {
    @unsafe {
        set deref[bitcast[v +% sizeof[agg_value] as i64 +% i *% 8, ptr[i64]]] = x;
    };
}

const CV_FLOAT: i64      = 77;
const CV_STR: i64        = 78;
const CV_AGG: i64        = 79;
const CV_UNION: i64      = 80;
const CV_CODE: i64       = 81;
const CV_TYPE: i64       = 82;
const CTE_MAX_DEPTH: i64 = 1024;     // book 21.3 (-Z cte-depth=N)
const CTE_MAX_OPS: i64   = 10000000; // book 21.3: per module (-Z cte-ops=N)
const CTE_MAX_BYTES: i64 = 25165824; // and what evaluation may allocate
mut G_cte_seen: i64      = 0;        // fe_alloc_total at the last tick
mut G_cte_bytes: i64     = 0;        // allocated by evaluation so far
const CTE_MAX_QUOTE: i64 = 500000;   // nodes one @ast copy makes at most (168 bytes each)
const CTE_ENV_CAP: i64   = 65536;

mut G_cte_env: i64      = 0; // [binding, value] entries
mut G_cte_n: i64        = 0;
mut G_cte_base: i64     = 0; // the first entry of the current call
mut G_cte_depth: i64    = 0;
mut G_cte_ops: i64      = 0; // module id -> operations charged to that module
mut G_cte_opcap: i64    = 0;
mut G_cte_mod: i64      = 0; // the module the running evaluation is charged to
mut G_cte_maxops: i64   = 0; // -Z cte-ops=N, else CTE_MAX_OPS
mut G_cte_maxdepth: i64 = 0; // -Z cte-depth=N, else CTE_MAX_DEPTH
mut G_cte_failed: i64   = 0;
mut G_cte_site: i64     = 0; // the outermost call being evaluated (where @zork raises report)
mut G_cte_v: i64        = 0; // the value of the last expression
mut G_cte_sig: i64      = 0; // control: 0 next, 1 return, 2 break, 3 continue
mut G_cte_ret: i64      = 0;
mut G_cte_mut: i64      = 0; // 1 inside comptime code: local mutation and loops
mut G_cte_rtcode: i64   = 0; // the code for "depends on a runtime value"
mut G_cte_pend: i64     = 0; // pending items: [kind, node, symbol]
mut G_cte_pendcap: i64  = 0;
mut G_cte_envcap: i64   = 0;
mut G_cte_npend: i64    = 0;

// ── pending work (from sema) ────────────────────────────────────────────

export func cte_defer[kind: i64, n: i64, s: ptr[symbol]] {
    @unsafe {
        if[G_cte_pend == 0] {
            fe_perm_begin[];
            set G_cte_pend = fe_alloc[4096 *% 24];
            fe_perm_end[];
            set G_cte_pendcap = 4096;
        };
        if[G_cte_npend >= G_cte_pendcap] {
            set G_cte_pend    = fe_grow[G_cte_pend, G_cte_pendcap *% 24];
            set G_cte_pendcap = G_cte_pendcap *% 2;
        };
        set deref[bitcast[G_cte_pend +% G_cte_npend *% 24, rawptr], i64]       = kind;
        set deref[bitcast[G_cte_pend +% G_cte_npend *% 24 +% 8, rawptr], i64]  = n;
        set deref[bitcast[G_cte_pend +% G_cte_npend *% 24 +% 16, rawptr], i64] = sym_h[s];
        set G_cte_npend += 1;
    };
}

// does evaluating n need the interpreter (a call or a comptime block)?
export func cte_needs[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_APPLY || k == N_COMPTIME] {
        return 1;
    };
    if[k == N_BINARY] {
        if[cte_needs[binary_lhs[n]] == 1 || cte_needs[binary_rhs[n]] == 1] {
            return 1;
        };
        return 0;
    };
    if[k == N_UNARY] {
        return cte_needs[unary_operand[n]];
    };
    if[k == N_AS] {
        return cte_needs[node_a[n]];
    };
    return 0;
}

// ── failure ─────────────────────────────────────────────────────────────

mut G_cte_quiet: i64 = 0; // 1: a failure only means "not provable here"

/*
 * a definite error on known values (a value too large, a count out of
 * range, division by zero, the budget): unlike "not computable here" it
 * must not quietly fall back to run time, so quiet evaluations keep the
 * first one for cte_const_now to report
 */
mut G_cte_hard_code: i64 = 0;
mut G_cte_hard_n: i64    = 0;
mut G_cte_hard_msg: i64  = 0;

export func cte_fail_hard[code_text: cstr, n: i64, msg_text: cstr] return[i64] {
    expr code = cstr_addr[code_text];
    expr msg  = cstr_addr[msg_text];
    if[G_cte_quiet == 1 && G_cte_hard_code == 0] {
        set G_cte_hard_code = code;
        set G_cte_hard_n    = n;
        set G_cte_hard_msg  = msg;
    };
    return cte_fail[code_text, n, msg_text];
}

export func cte_fail[code_text: cstr, n: i64, msg_text: cstr] return[i64] {
    if[G_cte_failed == 0 && G_cte_quiet == 0] {
        sem_err[code_text, n, msg_text];
    };
    set G_cte_failed = 1;
    return 0;
}

// Per-module comptime budgets follow the dynamic source/module ID range.
func cte_ensure_opcap[need: i64] {
    if[G_cte_opcap == 0] {
        set G_cte_opcap = 64;
        set G_cte_ops   = fe_alloc[G_cte_opcap *% 8];
    };
    limit[G_cte_opcap < need] {
        set G_cte_ops   = fe_grow[G_cte_ops, G_cte_opcap *% 8];
        set G_cte_opcap = G_cte_opcap *% 2;
    };
}

// the operations the running module has used
func cte_ops_used[] return[i64] {
    @unsafe {
        if[G_cte_ops == 0] {
            return 0;
        };
        cte_ensure_opcap[G_cte_mod +% 1];
        return deref[bitcast[G_cte_ops +% G_cte_mod *% 8, rawptr], i64];
    };
}

// k operations at once (copied code: cte_quote)
export func cte_charge[n: i64, k: i64] return[i64] {
    @unsafe {
        if[k <= 0] {
            return 1;
        };
        cte_ensure_opcap[G_cte_mod +% 1];
        expr slot                             = G_cte_ops +% G_cte_mod *% 8;
        set deref[bitcast[slot, rawptr], i64] = deref[bitcast[slot, rawptr], i64] +% (k -% 1);
        return cte_tick[n];
    };
}

// one operation, charged to the module that started the evaluation: the
// budget is per module (book 21.3), whatever its comptime is split into
export func cte_tick[n: i64] return[i64] {
    @unsafe {
        cte_ensure_opcap[G_cte_mod +% 1];
        expr slot                             = G_cte_ops +% G_cte_mod *% 8;
        set deref[bitcast[slot, rawptr], i64] = deref[bitcast[slot, rawptr], i64] +% 1;
        // memory: what was allocated since the last tick (an evaluation's
        // start resets the mark), 24 MB at most (book 21.3)
        expr tot       = fe_alloc_total[];
        expr dm        = tot -% G_cte_seen;
        set G_cte_seen = tot;
        if[dm > 0] {
            set G_cte_bytes +%= dm;
            if[G_cte_bytes > CTE_MAX_BYTES] {
                set G_cte_bytes = 0;
                return cte_fail_hard["S053", n, "Compile-time evaluation exceeded its memory budget (24 MB)"];
            };
        };
        if[deref[bitcast[slot, rawptr], i64] > cte_max_ops[]] {
            expr b = buf_new[96];
            buf_cstr[b, "Compile-time evaluation exceeded the operation budget of module "];
            buf_cstr[b, sema_module_name[G_cte_mod]];
            buf_cstr[b, " ("];
            buf_int[b, cte_max_ops[]];
            buf_cstr[b, "; -Z cte-ops=N)"];
            return cte_fail_hard["S053", n, cstr_at[buf_cstr_copy[b]]];
        };
        return 1;
    };
}

export func cte_max_ops[] return[i64] {
    if[G_cte_maxops > 0] {
        return G_cte_maxops;
    };
    return CTE_MAX_OPS;
}

export func cte_max_depth[] return[i64] {
    if[G_cte_maxdepth > 0] {
        return G_cte_maxdepth;
    };
    return CTE_MAX_DEPTH;
}

// -Z cte-ops=N (1) / -Z cte-depth=N (2)
export func cte_set_limit[which: i64, v: i64] {
    if[which == 1] {
        set G_cte_maxops = v;
    } else {
        set G_cte_maxdepth = v;
    };
}

// ── the environment ─────────────────────────────────────────────────────

// a binding of the running evaluation and its value
store env_entry {
    mut binding: i64; // the symbol
    mut value:   i64;
}

func as_env_entry[e: i64] return[ptr[env_entry]] {
    @unsafe {
        return bitcast[e, ptr[env_entry]];
    };
}

// entry i of the environment
func env_at[i: i64] return[i64] {
    return G_cte_env +% i *% sizeof[env_entry] as i64;
}

export func cte_bind[s: i64, v: i64] {
    if[G_cte_n >= G_cte_envcap] {
        set G_cte_env    = fe_grow[G_cte_env, G_cte_envcap *% sizeof[env_entry] as i64];
        set G_cte_envcap = G_cte_envcap *% 2;
    };
    expr e        = as_env_entry[env_at[G_cte_n]];
    set e.binding = s;
    set e.value   = v;
    set G_cte_n += 1;
}

// the entry of binding s in the current call, or 0
export func cte_slot[s: ptr[symbol]] return[i64] {
    mut i: i64 = G_cte_n -% 1;
    limit[i >= G_cte_base][i -%= 1] {
        if[as_env_entry[env_at[i]].binding == sym_h[s]] {
            return env_at[i];
        };
    };
    return 0;
}

// ── expressions ─────────────────────────────────────────────────────────

export func cte_wide[n: i64] return[i64] {
    return cte_fail_hard[
        "S053",
        n,
        "Compile-time evaluation produced an integer too large to represent (over 2^27 bits)",
    ];
}

export func cte_bool[c: bool] return[i64] {
    if[c] {
        set G_cte_v = bi_from[1];
    } else {
        set G_cte_v = bi_from[0];
    };
    return 1;
}

export func cte_true[] return[i64] {
    if[cv_kind[G_cte_v] != 0] {
        return 1;
    };
    return 1 -% bi_is_zero[G_cte_v];
}

// a small non-negative operand (a shift count or an exponent)
export func cte_small[n: i64, v: i64] return[i64] {
    @unsafe {
        if[deref[bitcast[v, rawptr], i64] == 1 || bi_bits[v] > 31] {
            cte_fail_hard[
                "P031",
                n,
                "A shift count or exponent must be between 0 and 2^31 at compile time",
            ];
            return 0 -% 1;
        };
        return bi_to_i64[v];
    };
}

// a wrapping operator's result, reduced to its type's width
export func cte_wrap[v: i64, t: i64, n: i64] return[i64] {
    if[t == 0 || as_ty[t].kind != TY_INT] {
        return v;
    };
    expr r = bi_wrap[v, as_ty[t].a, as_ty[t].b];
    if[r == 0] {
        // -|v| in an unsigned type of astronomical width
        cte_wide[n];
        return v;
    };
    return r;
}

export func cte_binary[n: i64] return[i64] {
    expr o = binary_operator[n];
    if[o == T_ANDAND || o == T_OROR] {
        if[cte_expr[binary_lhs[n]] == 0] {
            return 0;
        };
        if[(o == T_ANDAND && cte_true[] == 0) || (o == T_OROR && cte_true[] == 1)] {
            return 1;
        };
        if[cte_expr[binary_rhs[n]] == 0] {
            return 0;
        };
        return cte_bool[cte_true[] == 1];
    };
    if[cte_expr[binary_lhs[n]] == 0] {
        return 0;
    };
    expr l = G_cte_v;
    if[cte_expr[binary_rhs[n]] == 0] {
        return 0;
    };
    expr r = G_cte_v;
    return cte_apply_op[n, o, l, r];
}

// l o r, exact
export func cte_apply_op[n: i64, o: i64, l: i64, r: i64] return[i64] {
    expr lk = cv_kind[l];
    expr rk = cv_kind[r];
    if[lk == CV_TYPE && rk == CV_TYPE && (o == T_EQEQ || o == T_NE)] {
        expr ta   = as_type_value[l].ty;
        expr tb   = as_type_value[r].ty;
        expr same = type_matches[ta, ta, tb] == 1 || type_matches[tb, tb, ta] == 1;
        if[o == T_EQEQ] {
            return cte_bool[same];
        };
        return cte_bool[!same];
    };
    if[lk == CV_AGG && rk == CV_AGG && o == T_PLUSPLUS && cte_is_seq[l] == 1 && cte_is_seq[r] == 1] {
        // list ++ list (book 22.15.7)
        expr ln0    = as_agg_value[l].count;
        expr rn0    = as_agg_value[r].count;
        expr av     = cv_agg[node_ty[n], ln0 +% rn0];
        mut ai: i64 = 0;
        limit[ai < ln0][ai +%= 1] {
            cv_set_item[av, ai, cv_item[l, ai]];
        };
        set ai = 0;
        limit[ai < rn0][ai +%= 1] {
            cv_set_item[av, ln0 +% ai, cv_item[r, ai]];
        };
        set G_cte_v = av;
        return 1;
    };
    if[lk == CV_STR && rk == CV_STR && o == T_PLUSPLUS] {
        expr sb = buf_new[64];
        buf_mem[sb, as_str_value[l].data, as_str_value[l].len];
        buf_mem[sb, as_str_value[r].data, as_str_value[r].len];
        set G_cte_v = cv_str[cstr_at[buf_cstr_copy[sb]], buf_len[sb]];
        return 1;
    };
    if[lk == CV_CODE && rk == CV_CODE && o == T_PLUSPLUS] {
        return cte_code_concat[l, r];
    };
    if[lk == CV_FLOAT || rk == CV_FLOAT] {
        return cte_float_op[n, o, l, r];
    };
    if[lk == CV_STR && rk == CV_STR] {
        expr same = mem_eq[
            as_str_value[l].data,
            as_str_value[l].len,
            cstr_at[as_str_value[r].data],
            as_str_value[r].len,
        ];
        if[o == T_EQEQ] { return cte_bool[same == 1]; };
        if[o == T_NE] { return cte_bool[same == 0]; };
        return cte_fail["P031", n, "Strings compare with == and != at compile time"];
    };
    if[lk != 0 || rk != 0] {
        return cte_fail["P031", n, "This operator does not apply to these compile-time values"];
    };
    if[o == T_PLUS || o == T_PLUSW] {
        set G_cte_v = bi_add[l, r];
        if[o == T_PLUSW] {
            set G_cte_v = cte_wrap[G_cte_v, node_ty[n], n];
        };
        return 1;
    };
    if[o == T_MINUS || o == T_MINUSW] {
        set G_cte_v = bi_sub[l, r];
        if[o == T_MINUSW] {
            set G_cte_v = cte_wrap[G_cte_v, node_ty[n], n];
        };
        return 1;
    };
    if[o == T_STAR || o == T_STARW] {
        set G_cte_v = bi_mul[l, r];
        if[o == T_STARW] {
            set G_cte_v = cte_wrap[G_cte_v, node_ty[n], n];
        };
        return 1;
    };
    if[o == T_SLASH || o == T_PERCENT] {
        if[bi_is_zero[r] == 1] {
            return cte_fail_hard["P031", n, "Compile-time evaluation failed: division by zero"];
        };
        expr q = bi_divmod[l, r];
        if[o == T_SLASH] {
            set G_cte_v = q;
        } else {
            set G_cte_v = bi_rem[];
        };
        return 1;
    };
    if[o == T_CARET] {
        expr e = cte_small[n, r];
        if[e < 0] {
            return 0;
        };
        expr pw = bi_pow[l, e];
        if[pw == 0] {
            return cte_wide[n];
        };
        set G_cte_v = pw;
        return 1;
    };
    if[o == T_AMP] { set G_cte_v = bi_bitwise[l, r, 1]; return 1; };
    if[o == T_PIPE] { set G_cte_v = bi_bitwise[l, r, 2]; return 1; };
    if[o == T_XOR] { set G_cte_v = bi_bitwise[l, r, 3]; return 1; };
    if[o == T_SHL || o == T_SHR] {
        expr k = cte_small[n, r];
        if[k < 0] {
            return 0;
        };
        if[o == T_SHL] {
            set G_cte_v = bi_shl[l, k];
            if[G_cte_v == 0] {
                return cte_wide[n];
            };
        } else {
            set G_cte_v = bi_shr[l, k];
        };
        return 1;
    };
    expr c = bi_cmp[l, r];
    if[o == T_EQEQ] { return cte_bool[c == 0]; };
    if[o == T_NE] { return cte_bool[c != 0]; };
    if[o == T_LT] { return cte_bool[c < 0]; };
    if[o == T_GT] { return cte_bool[c > 0]; };
    if[o == T_LE] { return cte_bool[c <= 0]; };
    if[o == T_GE] { return cte_bool[c >= 0]; };
    return cte_fail["P031", n, "This operator is not supported in compile-time evaluation yet"];
}

export func cte_unary[n: i64] return[i64] {
    if[cte_expr[unary_operand[n]] == 0] {
        return 0;
    };
    expr o = unary_operator[n];
    if[cv_kind[G_cte_v] == CV_FLOAT && o == T_MINUS] {
        set G_cte_v = cv_float[as_float_value[G_cte_v].bits ^^ (0 -% 9223372036854775807 -% 1)];
        return 1;
    };
    if[cv_kind[G_cte_v] != 0] {
        return cte_fail["P031", n, "This operator does not apply to this compile-time value"];
    };
    if[o == T_MINUS || o == T_MINUSW] {
        set G_cte_v = bi_neg[G_cte_v];
        return 1;
    };
    if[o == T_TILDE] {
        set G_cte_v = bi_sub[bi_neg[G_cte_v], bi_from[1]];
        return 1;
    };
    if[o == T_BANG] {
        return cte_bool[cte_true[] == 0];
    };
    return cte_fail["P031", n, "This operator is not supported in compile-time evaluation yet"];
}

// SKNOWN of a constant whose value is being computed (cycle detection)
const CONST_EVALUATING: i64 = 2;

// a const symbol's value, computing it on first use
export func cte_const[s: i64, n: i64] return[i64] {
    if[as_sym[s].known == 1] {
        set G_cte_v = bi_from[as_sym[s].value];
        return 1;
    };
    expr d = as_sym[s].decl;
    if[d == 0 || node_d[d] == 0] {
        return cte_fail[cstr_at[G_cte_rtcode], n, "This constant has no compile-time value"];
    };
    if[as_sym[s].known == CONST_EVALUATING] {
        // this constant's own value needs it: a dependency cycle (book 21.1)
        return cte_fail[
            "S102",
            n,
            msg_name[
                "Constant '",
                as_sym[s].name,
                as_sym[s].len,
                "' depends on its own value",
            ],
        ];
    };
    if[G_cte_depth >= cte_max_depth[]] {
        return cte_fail[
            "S053",
            n,
            "Compile-time evaluation exceeded its recursion limit (1024; -Z cte-depth=N)",
        ];
    };
    set G_cte_depth += 1;
    expr save_base      = G_cte_base;
    set G_cte_base      = G_cte_n;
    set as_sym[s].known = CONST_EVALUATING;
    expr ok             = cte_expr[node_d[d]];
    set as_sym[s].known = 0;
    set G_cte_base      = save_base;
    set G_cte_depth -= 1;
    if[ok == 1 && cv_kind[G_cte_v] == 0 && bi_fits[G_cte_v, 64, 1] == 1] {
        set as_sym[s].value = bi_to_i64[G_cte_v];
        set as_sym[s].known = 1;
    };
    return ok;
}

export func cte_ident[n: i64, s: i64] return[i64] {
    if[s == 0] {
        return cte_fail[cstr_at[G_cte_rtcode], n, "This name has no compile-time value"];
    };
    if[as_sym[s].kind == SK_CONST] {
        expr cs = cte_slot[as_sym[s]];
        if[cs != 0] {
            set G_cte_v = as_env_entry[cs].value;
            return 1;
        };
        return cte_const[s, n];
    };
    if[as_sym[s].kind == SK_LOCAL || as_sym[s].kind == SK_PARAM] {
        expr en = cte_slot[as_sym[s]];
        if[en != 0] {
            set G_cte_v = as_env_entry[en].value;
            return 1;
        };
    };
    return cte_fail[
        cstr_at[G_cte_rtcode],
        n,
        msg_name[
            "Compile-time evaluation depends on the run-time value of '",
            as_sym[s].name,
            as_sym[s].len,
            "'",
        ],
    ];
}

// a numeric conversion: the value must fit the target (book 7.x)
export func cte_as[n: i64] return[i64] {
    if[cte_expr[as_operand[n]] == 0] {
        return 0;
    };
    expr t  = node_ty[n];
    expr vk = cv_kind[G_cte_v];
    if[t != 0 && (as_ty[t].kind == TY_F64 || as_ty[t].kind == TY_F32)] {
        // to a float: exact from an int that fits 64 bits, rounded to f32
        mut fb: i64 = 0;
        if[vk == CV_FLOAT] {
            set fb = as_float_value[G_cte_v].bits;
        } elif[vk == 0 && bi_fits[G_cte_v, 64, 1] == 1] {
            set fb = cf_from_int[bi_to_i64[G_cte_v]];
        } else {
            return cte_fail["P031", n, "This value cannot become a float at compile time"];
        };
        if[as_ty[t].kind == TY_F32] {
            set fb = cf_round32[fb];
        };
        set G_cte_v = cv_float[fb];
        return 1;
    };
    if[vk == CV_FLOAT && t != 0 && as_ty[t].kind == TY_INT] {
        // a float to an integer: truncated toward zero, and it must fit
        expr fbits = as_float_value[G_cte_v].bits;
        expr big   = cf_from_int[4611686018427387904];
        expr c1    = cf_cmp[fbits, cf_mul[big, cf_from_int[2]]];
        expr c2    = cf_cmp[fbits, cf_sub[0, cf_mul[big, cf_from_int[2]]]];
        if[c1 == 2 || c1 >= 0 || c2 < 0] {
            return cte_fail[
                "P031",
                n,
                msg_types["The value does not fit ", t, "", ty_void[], ""],
            ];
        };
        set G_cte_v = bi_from[cf_to_int[fbits]];
    } elif[vk != 0] {
        return 1;
    };
    if[t != 0 && as_ty[t].kind == TY_INT && bi_fits[G_cte_v, as_ty[t].a, as_ty[t].b] == 0] {
        return cte_fail["P031", n, msg_types["The value does not fit ", t, "", ty_void[], ""]];
    };
    if[t != 0 && as_ty[t].kind == TY_BOOL] {
        return cte_bool[cte_true[] == 1];
    };
    return 1;
}

export func cte_expr[n: i64] return[i64] {
    if[n == 0 || G_cte_failed == 1] {
        return 0;
    };
    expr k = node_kind[n];
    if[k == N_INT] {
        set G_cte_v = bi_parse[ast_int_text[n], int_text_len[n]];
        if[node_ty[n] != 0 && ty_is_float[node_ty[n]] == 1] {
            // 5 where a float is wanted is 5.0
            expr bits = cf_from_big[G_cte_v];
            if[bits == CF_INFINITY] {
                return cte_fail["P031", n, "This integer is too large for a float"];
            };
            set G_cte_v = cv_float[bits];
        };
        return 1;
    };
    if[k == N_BOOL] {
        set G_cte_v = bi_from[node_a[n]];
        return 1;
    };
    if[k == N_FLOAT] {
        if[cte_parse_float[ast_float_text[n], float_text_len[n]] == 0] {
            return cte_fail["P031", n, "This float literal cannot be read at compile time"];
        };
        set G_cte_v = cv_float[G_cte_fbits];
        return 1;
    };
    if[k == N_STR] {
        return cte_string[n];
    };
    if[k == N_TUPLE && node_ty[n] != 0 && as_ty[node_ty[n]].kind == TY_TUPLE] {
        // (a, b, ...): an aggregate of its members (book 2.2.2)
        mut cnt: i64 = 0;
        mut x: i64   = node_a[n];
        limit[x != 0] {
            set cnt += 1;
            set x = node_next[x];
        };
        expr tv    = cv_agg[node_ty[n], cnt];
        mut i: i64 = 0;
        set x      = node_a[n];
        limit[x != 0] {
            if[cte_expr[x] == 0] {
                return 0;
            };
            cv_set_item[tv, i, G_cte_v];
            set i += 1;
            set x = node_next[x];
        };
        set G_cte_v = tv;
        return 1;
    };
    if[k == N_NULL] {
        set G_cte_v = bi_from[0];
        return 1;
    };
    if[k == N_ARRAYLIT && node_ty[n] != 0 && as_ty[node_ty[n]].kind == TY_ARRAY] {
        // [a, b, ...]: an aggregate of its elements, as a tuple is
        mut acnt: i64 = 0;
        mut ax: i64   = node_a[n];
        limit[ax != 0] {
            set acnt += 1;
            set ax = node_next[ax];
        };
        expr av     = cv_agg[node_ty[n], acnt];
        mut ai: i64 = 0;
        set ax      = node_a[n];
        limit[ax != 0] {
            if[cte_expr[ax] == 0] {
                return 0;
            };
            cv_set_item[av, ai, G_cte_v];
            set ai += 1;
            set ax = node_next[ax];
        };
        set G_cte_v = av;
        return 1;
    };
    if[k == N_MATCH] {
        return cte_match[n, 1];
    };
    if[k == N_MEMBER && node_f[n] == AK_FIELD] {
        return cte_field[n];
    };
    if[k == N_MEMBER && node_f[n] == AK_LEN] {
        if[cte_expr[member_object[n]] == 0] {
            return 0;
        };
        if[cv_kind[G_cte_v] == CV_AGG && cte_is_seq[G_cte_v] == 1] {
            set G_cte_v = bi_from[as_union_value[G_cte_v].index];
            return 1;
        };
        if[cv_kind[G_cte_v] != CV_STR] {
            return cte_fail["P031", n, "len at compile time needs a str or an array"];
        };
        set G_cte_v = bi_from[as_union_value[G_cte_v].index];
        return 1;
    };
    if[k == N_MEMBER && node_f[n] == AK_VARIANT] {
        set G_cte_v = cv_union[node_ty[n], as_variant[node_e[n]].discriminant, 0];
        return 1;
    };
    if[k == N_CHAR || k == N_BYTE] {
        set G_cte_v = bi_from[char_lit_value[n]];
        return 1;
    };
    if[node_f[n] == AK_CODE && node_ty[n] != 0 && as_ty[node_ty[n]].kind == TY_TYPE && (k == N_IDENT || k == N_APPLY || k == N_TYPEFUNC || k == N_TYPEUNION)] {
        return cte_type_value[n];
    };
    if[k == N_IDENT] {
        return cte_ident[n, node_e[n]];
    };
    if[k == N_MEMBER && (node_f[n] == AK_CONSTREF || node_f[n] == AK_MODREF)] {
        return cte_ident[n, node_e[n]];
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
    if[k == N_COMPTIME] {
        return cte_comptime[n];
    };
    if[k == N_BLOCKEXPR && (node_flags[n] & F_QUOTE) != 0] {
        return cte_quote[n];
    };
    if[k == N_APPLY && node_f[n] == AK_CODE] {
        if[node_kind[apply_callee[n]] == N_ATNAME] {
            expr an = apply_callee[n];
            if[range_is[node_a[an], node_b[an], "@fields"] == 1] {
                return cte_fields[n];
            };
            if[range_is[node_a[an], node_b[an], "@decls"] == 1] {
                return cte_decls[n];
            };
            if[range_is[node_a[an], node_b[an], "@make_store"] == 1 || range_is[node_a[an], node_b[an], "@make_enum"] == 1] {
                return cte_make[n];
            };
            if[range_is[node_a[an], node_b[an], "@list"] == 1] {
                set G_cte_v = cv_agg[node_ty[n], 0];
                return 1;
            };
            if[range_is[node_a[an], node_b[an], "@field"] == 1] {
                return cte_field_code[n];
            };
            return cte_syntax[n];
        };

        return cte_code_method[n];
    };
    if[k == N_MEMBER && node_f[n] == AK_CODE && node_ty[n] != 0 && node_ty[member_object[n]] != 0 && as_ty[node_ty[member_object[n]]].kind == TY_TYPE] {
        return cte_type_field[n];
    };
    if[k == N_MEMBER && node_f[n] == AK_CODE] {
        return cte_code_field[n];
    };
    if[k == N_APPLY] {
        expr ak = node_f[n];
        if[ak == AK_CALL] {
            return cte_call_node[n];
        };
        if[ak == AK_GENCALL] {
            return cte_gen_call[n];
        };
        if[ak == AK_OUT || ak == AK_PRINT || ak == AK_IN || ak == AK_SCAN] {
            return cte_fail["S054", n, "I/O cannot run at compile time"];
        };
        if[ak == AK_CLOG] {
            return cte_compile_log[n];
        };
        if[ak == AK_ZORK] {
            // @zork[...] reached by the evaluation (features/zork/check)
            set G_cte_v = bi_from[0];
            return zork_lang_raise_now[n, G_cte_site];
        };
        if[ak == AK_SIZEOF] {
            // a store sized by it can come before the measured one
            store_ensure[node_e[n], n];
            set G_cte_v = bi_from[ty_size[node_e[n]]];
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

export func cte_call_node[n: i64] return[i64] {
    @unsafe {
        if[cte_tick[n] == 0] {
            return 0;
        };
        expr callee = apply_callee[n];
        mut s: i64  = 0;
        if[node_kind[callee] == N_IDENT || node_kind[callee] == N_MEMBER] {
            set s = node_e[callee];
        };
        if[s == 0 || as_sym[s].kind != SK_FUNC] {
            return cte_fail["P031", n, "Only direct calls of functions run at compile time"];
        };
        expr fn = as_sym[s].decl;
        if[fn != 0 && node_kind[fn] == N_FUNC] {
            sema_ensure_checked[fn];
        };
        if[fn == 0 || node_kind[fn] != N_FUNC || node_e[fn] == 0] {
            return cte_fail["P031", n, "This function has no body to run at compile time"];
        };
        if[(node_flags[fn] & F_RAWBODY) != 0] {
            return cte_fail[
                "S054",
                n,
                msg_name[
                    "'",
                    node_a[fn],
                    node_b[fn],
                    "' has a @sigil / @asm body and cannot run at compile time",
                ],
            ];
        };
        // the arguments, in the caller's environment
        expr vals    = fe_alloc[(count_args[apply_args[n]] +% 1) *% 8];
        mut cnt: i64 = 0;
        mut a: i64   = apply_args[n];
        limit[a != 0] {
            if[cte_expr[a] == 0] {
                return 0;
            };
            set deref[bitcast[vals +% cnt *% 8, rawptr], i64] = G_cte_v;
            set cnt += 1;
            set a = node_next[a];
        };
        if[G_cte_depth >= cte_max_depth[]] {
            return cte_fail[
                "S053",
                n,
                "Compile-time evaluation exceeded its recursion limit (1024; -Z cte-depth=N)",
            ];
        };
        if[G_cte_depth == 0] {
            set G_cte_site = n;
        };
        // a new frame: the parameters
        expr save_base = G_cte_base;
        expr save_n    = G_cte_n;
        expr save_mut  = G_cte_mut;
        set G_cte_base = G_cte_n;
        set G_cte_depth += 1;
        if[(node_flags[fn] & F_COMPTIME) == 0] {
            set G_cte_mut = 0;
        } else {
            set G_cte_mut = 1;
        };
        mut i: i64 = 0;
        mut p: i64 = node_c[fn];
        limit[p != 0] {
            mut pv: i64 = bi_from[0];
            if[i < cnt] {
                set pv = deref[bitcast[vals +% i *% 8, rawptr], i64];
            };
            cte_bind[node_e[p], pv];
            set i += 1;
            set p = node_next[p];
        };
        set G_cte_sig = 0;
        cte_stmts[node_a[node_e[fn]]];
        mut ok: i64 = 1;
        if[G_cte_failed == 1] {
            set ok = 0;
        } elif[G_cte_sig == 1] {
            set G_cte_v = G_cte_ret;
        } else {
            set G_cte_v = bi_from[0];
        };
        set G_cte_sig = 0;
        set G_cte_depth -= 1;
        set G_cte_n    = save_n;
        set G_cte_base = save_base;
        set G_cte_mut  = save_mut;
        return ok;
    };
}

// a generator called inside a running generator (book 22.15.4): an
// instance for the values it is given, run in its own frame. 1 and
// G_cte_v = its code
func cte_gen_call[n: i64] return[i64] {
    @unsafe {
        if[cte_tick[n] == 0] {
            return 0;
        };
        expr cnt   = count_args[apply_args[n]];
        expr vals  = fe_alloc[(cnt +% 1) *% 8];
        expr tys   = fe_alloc[(cnt +% 1) *% 8];
        mut i: i64 = 0;
        mut a: i64 = apply_args[n];
        limit[a != 0] {
            if[cte_expr[a] == 0] {
                return 0;
            };
            mut ty: i64 = 0;
            if[cv_kind[G_cte_v] == CV_TYPE] {
                set ty = as_type_value[G_cte_v].ty;
            };
            set deref[bitcast[vals +% i *% 8, rawptr], i64] = G_cte_v;
            set deref[bitcast[tys +% i *% 8, rawptr], i64]  = ty;
            set i += 1;
            set a = node_next[a];
        };
        if[G_cte_depth >= cte_max_depth[]] {
            return cte_fail[
                "S053",
                n,
                "Compile-time evaluation exceeded its recursion limit (1024; -Z cte-depth=N)",
            ];
        };
        expr g  = node_e[n];
        expr fn = gen_value_instance[g, vals, tys];
        if[fn == 0] {
            set G_cte_failed = 1;
            return 0;
        };
        expr save_base = G_cte_base;
        expr save_n    = G_cte_n;
        expr save_mut  = G_cte_mut;
        expr save_gen  = G_cte_gen;
        set G_cte_base = G_cte_n;
        set G_cte_depth += 1;
        set G_cte_mut = 1;
        set G_cte_gen = fn;
        set i         = 0;
        mut p: i64    = node_c[fn];
        limit[p != 0] {
            cte_bind[node_e[p], deref[bitcast[vals +% i *% 8, rawptr], i64]];
            set i += 1;
            set p = node_next[p];
        };
        set G_cte_sig = 0;
        cte_stmts[node_a[node_e[fn]]];
        mut ok: i64 = 1;
        if[G_cte_failed == 1] {
            set ok = 0;
        } elif[G_cte_sig == 1] {
            set G_cte_v = G_cte_ret;
        } else {
            set G_cte_v = cv_code[0, CODE_DECLS];
        };
        set G_cte_sig = 0;
        set G_cte_depth -= 1;
        set G_cte_n    = save_n;
        set G_cte_base = save_base;
        set G_cte_mut  = save_mut;
        set G_cte_gen  = save_gen;
        if[ok == 1 && cv_code_cat[G_cte_v] == 0] {
            return cte_fail[
                "S062",
                n,
                msg_name["Generator '", node_a[g], node_b[g], "' returned a value that is not code"],
            ];
        };
        return ok;
    };
}

// comptime { ... } as a value (book 22.1): its return, or its last
// expression
export func cte_comptime[n: i64] return[i64] {
    expr save_n   = G_cte_n;
    expr save_mut = G_cte_mut;
    set G_cte_mut = 1;
    set G_cte_sig = 0;
    cte_stmts[node_a[node_a[n]]];
    mut ok: i64 = 1;
    if[G_cte_failed == 1] {
        set ok = 0;
    } elif[G_cte_sig == 1] {
        set G_cte_v = G_cte_ret;
    } else {
        set G_cte_v = bi_from[0];
    };
    set G_cte_sig = 0;
    set G_cte_n   = save_n;
    set G_cte_mut = save_mut;
    return ok;
}

// ── statements ──────────────────────────────────────────────────────────

export func cte_stmts[first: i64] {
    mut s: i64 = first;
    limit[s != 0 && G_cte_sig == 0 && G_cte_failed == 0] {
        if[cte_tick[s] == 0] {
            return;
        };
        cte_stmt[s];
        set s = node_next[s];
    };
}

// a nested block: its bindings end with it
export func cte_block[b: i64] {
    if[b == 0] {
        return;
    };
    expr save_n = G_cte_n;
    if[node_kind[b] == N_BLOCK] {
        cte_stmts[block_statements[b]];
    } else {
        cte_stmt[b];
    };
    set G_cte_n = save_n;
}

export func cte_impure[s: i64, what_text: cstr] {
    cte_fail["S054", s, what_text];
}

// set x = v / x op= v on a binding of the current call
export func cte_assign[s: i64] {
    if[G_cte_mut == 0] {
        cte_impure[s, "A function that mutates state (set) cannot run at compile time"];
        return;
    };
    expr place = node_a[s];
    if[node_kind[place] != N_IDENT] {
        cte_fail["P031", s, "Compile-time code can assign only local bindings"];
        return;
    };
    if[cte_expr[assign_value[s]] == 0] {
        return;
    };
    mut v: i64  = G_cte_v;
    expr bsym   = node_binding[place];
    mut en: i64 = cte_slot[bsym];
    if[(node_flags[s] & F_RAW) != 0 && node_kind[s] == N_ASSIGN] {
        // a limit init slot declares its variable
        cte_bind[sym_h[bsym], v];
        return;
    };
    if[en == 0] {
        cte_fail[
            cstr_at[G_cte_rtcode],
            s,
            msg_name[
                "Compile-time code cannot assign '",
                bsym.name,
                bsym.len,
                "', which is not one of its bindings",
            ],
        ];
        return;
    };
    expr o = assign_operator[s];
    if[o != T_EQ && o != 0] {
        if[cte_apply_op[s, o -% T_ASSIGN_OFS, as_env_entry[en].value, v] == 0] {
            return;
        };
        set v = G_cte_v;
    };
    set as_env_entry[en].value = v;
}

export func cte_stmt[s: i64] {
    expr k = node_kind[s];
    if[k == N_BIND] {
        mut v: i64 = bi_from[0];
        if[bind_init[s] != 0] {
            if[cte_expr[bind_init[s]] == 0] {
                return;
            };
            set v = G_cte_v;
        };
        cte_bind[node_e[s], v];
        return;
    };
    if[k == N_CONST] {
        if[cte_expr[const_init[s]] == 0] {
            return;
        };
        cte_bind[node_e[s], G_cte_v];
        return;
    };
    if[k == N_SET || k == N_ASSIGN] {
        cte_assign[s];
        return;
    };
    if[k == N_RETURN] {
        mut rv: i64 = bi_from[0];
        if[return_value[s] != 0] {
            if[cte_expr[return_value[s]] == 0] {
                return;
            };
            set rv = G_cte_v;
        };
        set G_cte_ret = rv;
        set G_cte_sig = 1;
        return;
    };
    if[k == N_EXPRSTMT && (node_flags[s] & F_RAW) != 0] {
        // an implicit return
        if[cte_expr[exprstmt_expr[s]] == 0] {
            return;
        };
        set G_cte_ret = G_cte_v;
        set G_cte_sig = 1;
        return;
    };
    if[k == N_IF] {
        if[cte_expr[if_cond[s]] == 0] {
            return;
        };
        if[cte_true[] == 1] {
            cte_block[if_then[s]];
        } else {
            cte_block[if_else[s]];
        };
        return;
    };
    if[k == N_GUARD] {
        if[cte_expr[guard_condition[s]] == 0] {
            return;
        };
        if[cte_true[] == 0] {
            cte_block[guard_failure[s]];
        };
        return;
    };
    if[k == N_BLOCK] {
        cte_block[s];
        return;
    };
    if[k == N_BREAK] {
        set G_cte_sig = 2;
        return;
    };
    if[k == N_CONTINUE] {
        set G_cte_sig = 3;
        return;
    };
    if[k == N_LIMIT] {
        cte_limit[s];
        return;
    };
    if[k == N_MATCH] {
        cte_match[s, 0];
        return;
    };
    if[k == N_EXPRSTMT && node_a[s] != 0 && node_kind[node_a[s]] == N_MATCH] {
        cte_match[exprstmt_expr[s], 0];
        return;
    };
    if[k == N_OVER] {
        cte_over[s];
        return;
    };
    if[k == N_EXPRSTMT] {
        cte_expr[exprstmt_expr[s]];
        return;
    };
    if[k == N_HALT] {
        cte_impure[s, "halt cannot run at compile time"];
        return;
    };
    cte_fail["P031", s, "This statement is not supported in compile-time evaluation yet"];
}

export func cte_loop_ok[s: i64] return[i64] {
    if[G_cte_mut == 0] {
        cte_impure[
            s,
            "A loop mutates its variables and cannot run in a pure compile-time call (use a comptime block or recursion)",
        ];
        return 0;
    };
    return 1;
}

export func cte_limit[s: i64] {
    if[cte_loop_ok[s] == 0] {
        return;
    };
    expr save_n = G_cte_n;
    if[limit_init[s] != 0] {
        cte_stmt[limit_init[s]];
    };
    limit[G_cte_failed == 0] {
        if[cte_tick[s] == 0] {
            break;
        };
        if[limit_cond[s] != 0] {
            if[cte_expr[limit_cond[s]] == 0] {
                break;
            };
            if[cte_true[] == 0] {
                break;
            };
        };
        cte_block[limit_body[s]];
        if[G_cte_sig == 2] {
            set G_cte_sig = 0;
            break;
        };
        if[G_cte_sig == 1 || G_cte_failed == 1] {
            break;
        };
        if[G_cte_sig == 3] {
            set G_cte_sig = 0;
        };
        if[limit_step[s] != 0] {
            cte_stmt[limit_step[s]];
        };
    };
    set G_cte_n = save_n;
}

// over[i = a to b step k reverse]: inclusive (book 10.8.1)
export func cte_over[s: i64] {
    if[cte_loop_ok[s] == 0] {
        return;
    };
    if[cte_expr[over_from[s]] == 0] {
        return;
    };
    if[bi_fits[G_cte_v, 64, 1] == 0] {
        cte_fail["P031", s, "Compile-time loop bounds must fit 64 bits"];
        return;
    };
    mut cur: i64 = bi_to_i64[G_cte_v];
    if[cte_expr[over_to[s]] == 0] {
        return;
    };
    if[bi_fits[G_cte_v, 64, 1] == 0] {
        cte_fail["P031", s, "Compile-time loop bounds must fit 64 bits"];
        return;
    };
    expr last      = bi_to_i64[G_cte_v];
    mut stepv: i64 = 1;
    if[over_step[s] != 0] {
        if[cte_expr[over_step[s]] == 0] {
            return;
        };
        set stepv = bi_to_i64[G_cte_v];
    };
    expr rev    = node_flags[s] & F_REVERSE;
    expr save_n = G_cte_n;
    cte_bind[over_name_len[s], bi_from[cur]];
    expr slot0 = env_at[G_cte_n -% 1];
    limit[G_cte_failed == 0] {
        if[(rev == 0 && cur > last) || (rev != 0 && cur < last)] {
            break;
        };
        if[(node_flags[s] & F_UNTIL) != 0 && cur == last] {
            break;
        };
        if[cte_tick[s] == 0] {
            break;
        };
        set as_env_entry[slot0].value = bi_from[cur];
        cte_block[over_body[s]];
        if[G_cte_sig == 2] {
            set G_cte_sig = 0;
            break;
        };
        if[G_cte_sig == 1] {
            break;
        };
        if[G_cte_sig == 3] {
            set G_cte_sig = 0;
        };
        if[rev == 0] {
            set cur += stepv;
        } else {
            set cur -= stepv;
        };
    };
    set G_cte_n = save_n;
}

// ── folding ─────────────────────────────────────────────────────────────

// replace node n by the literal v (its type is kept)
export func cte_fold[n: i64, v: i64] {
    @unsafe {
        expr t   = node_ty[n];
        expr nxt = node_next[n];
        if[cv_kind[v] != 0] {
            expr lit = cte_literal[v, t, n];
            if[lit != 0] {
                node_copy[n, lit];
                node_set_next[n, nxt];
            };
            return;
        };
        if[t != 0 && as_ty[t].kind == TY_BOOL] {
            set deref[bitcast[n, rawptr], i64] = N_BOOL;
            node_set_a[n, cstr_at[1 -% bi_is_zero[v]]];
            node_set_e[n, 0];
            node_set_f[n, 0];
            return;
        };
        expr neg = deref[bitcast[v, rawptr], i64];
        expr mag = bi_with_sign[bi_add[v, bi_from[0]], 0];
        if[neg == 1 && (t == 0 || as_ty[t].kind != TY_INT || as_ty[t].a <= 64) && bi_fits[mag, 64, 1] == 0] {
            // i64's minimum has no literal of its own: keep the expression
            return;
        };
        // wide values as hex: printing and reading it back are linear
        mut txt: cstr = null;
        if[bi_bits[mag] > 64] {
            set txt = cstr_at[bi_hex[mag]];
        } else {
            set txt = bi_text[mag];
        };
        expr lit                             = node_clone[n];
        set deref[bitcast[lit, rawptr], i64] = N_INT;
        node_set_a[lit, txt];
        node_set_b[lit, cstr_at[cstr_len[txt]]];
        node_set_c[lit, 0];
        node_set_d[lit, 0];
        node_set_e[lit, 0];
        node_set_f[lit, 0];
        node_set_next[lit, 0];
        if[neg == 1] {
            set deref[bitcast[n, rawptr], i64] = N_UNARY;
            node_set_a[n, cstr_at[T_MINUS]];
            node_set_b[n, cstr_at[lit]];
        } else {
            node_copy[n, lit];
        };
        node_set_next[n, nxt];
        node_set_c[n, 0];
        node_set_d[n, 0];
        node_set_e[n, 0];
        node_set_f[n, 0];
    };
}

// run one pending item from a clean state
export func cte_run[kind: i64, n: i64, s: i64] {
    set G_cte_n      = 0;
    set G_cte_base   = 0;
    set G_cte_depth  = 0;
    set G_cte_mod    = cur_module[];
    set G_cte_seen   = fe_alloc_total[];
    set G_cte_failed = 0;
    set G_cte_sig    = 0;
    set G_cte_mut    = 0;
    set G_cte_rtcode = cstr_addr["S052"];
    if[kind == 1] {
        if[as_sym[s].known == 0] {
            cte_const_value[n, s];
        };
        return;
    };
    if[kind == 5] {
        cte_check_pre[n];
        return;
    };
    if[kind == 4] {
        set G_cte_rtcode = cstr_addr["S060"];
    };
    if[kind == 3] {
        set G_cte_mut = 1;
        cte_stmts[node_a[node_a[n]]];
        return;
    };
    if[cte_expr[n] == 1] {
        cte_fold[n, G_cte_v];
    } elif[kind == 4 && G_cte_failed == 1] {
        // the cause was reported; a comptime func must fold (book 22.2)
    };
}

export func cte_run_pending[] {
    @unsafe {
        if[G_cte_env == 0] {
            fe_perm_begin[];
            set G_cte_env = fe_alloc[CTE_ENV_CAP *% sizeof[env_entry] as i64];
            fe_perm_end[];
            set G_cte_envcap = CTE_ENV_CAP;
        };
        mut i: i64 = 0;
        limit[i < G_cte_npend][i +%= 1] {
            expr it = G_cte_pend +% i *% 24;
            cte_run[
                deref[bitcast[it, rawptr], i64],
                deref[bitcast[it +% 8, rawptr], i64],
                deref[bitcast[it +% 16, rawptr], i64],
            ];
        };
        set G_cte_npend = 0;
    };
}

// S081 (book 17.12): with constant arguments, a precondition that
// evaluates to false can never hold at this call
export func cte_check_pre[n: i64] {
    @unsafe {
        set G_cte_quiet = 1;
        expr callee     = node_a[n];
        expr fn         = node_binding[callee].decl;
        expr vals       = fe_alloc[(count_args[node_b[n]] +% 1) *% 8];
        mut cnt: i64    = 0;
        mut a: i64      = node_b[n];
        limit[a != 0] {
            if[cte_expr[a] == 0] {
                set G_cte_quiet = 0;
                pre_runtime[n, fn];
                return;
            };
            set deref[bitcast[vals +% cnt *% 8, rawptr], i64] = G_cte_v;
            set cnt += 1;
            set a = node_next[a];
        };
        set G_cte_base = G_cte_n;
        mut i: i64     = 0;
        mut p: i64     = node_c[fn];
        limit[p != 0] {
            if[i < cnt] {
                cte_bind[node_e[p], deref[bitcast[vals +% i *% 8, rawptr], i64]];
            };
            set i += 1;
            set p = node_next[p];
        };
        mut c: i64         = node_con[fn];
        mut undecided: i64 = 0;
        limit[c != 0] {
            if[range_is[node_a[c], node_b[c], "pre"] == 1] {
                set G_cte_failed = 0;
                expr ok          = cte_expr[node_c[c]];
                if[ok == 1 && cte_true[] == 0] {
                    set G_cte_quiet = 0;
                    sem_err[
                        "S081",
                        n,
                        msg_name[
                            "Contract violation: a precondition of '",
                            node_a[fn],
                            node_b[fn],
                            "' cannot be satisfied with these arguments",
                        ],
                    ];
                    return;
                };
                if[ok == 0] {
                    set undecided = 1;
                };
            };
            set c = node_next[c];
        };
        set G_cte_quiet = 0;
        if[undecided == 1] {
            pre_runtime[n, fn];
        };
    };
}

// a call whose precondition stays a runtime check (book 17.4, 17.13):
// S084 under -Z deny-unchecked, W031 under -Z report-checks
export func pre_runtime[n: i64, fn: i64] {
    if[opt_on[OPT_CONTRACT_OFF] == 1 || (node_flags[fn] & F_CONTRACT_OFF) != 0] {
        return;
    };
    mut has: i64 = 0;
    mut c: i64   = node_con[fn];
    limit[c != 0] {
        if[range_is[node_a[c], node_b[c], "pre"] == 1] {
            set has = 1;
        };
        set c = node_next[c];
    };
    if[has == 0] {
        return;
    };
    if[opt_on[OPT_DENY_UNCHECKED] == 1] {
        sem_err[
            "S084",
            n,
            msg_name[
                "A precondition of '",
                node_a[fn],
                node_b[fn],
                "' cannot be verified here, and -Z deny-unchecked forbids a runtime check",
            ],
        ];
    } elif[opt_on[OPT_REPORT_CHECKS] == 1] {
        expr b = buf_new[96];
        buf_cstr[b, "Runtime contract check inserted: precondition of '"];
        buf_mem[b, node_a[fn], node_b[fn]];
        buf_cstr[b, "'"];
        sem_warn["W031", n, cstr_at[buf_cstr_copy[b]]];
    };
}

// evaluate n now (an array dimension during checking); 1 on success
export func cte_eval_now[n: i64] return[i64] {
    expr st          = cte_save[];
    set G_cte_mod    = cur_module[];
    set G_cte_seen   = fe_alloc_total[];
    set G_cte_sig    = 0;
    set G_cte_mut    = 0;
    set G_cte_quiet  = 0;
    set G_cte_rtcode = cstr_addr["P031"];
    expr ok          = cte_expr[n];
    cte_restore[st];
    return ok;
}

// the last evaluation's value as a bigint (0 when it is no integer)
export func cte_value_big[] return[i64] {
    if[cv_kind[G_cte_v] != 0] {
        return 0;
    };
    return G_cte_v;
}

export func cte_value[] return[i64] {
    if[cv_kind[G_cte_v] != 0 || bi_fits[G_cte_v, 63, 1] == 0] {
        return 0 -% 1;
    };
    return bi_to_i64[G_cte_v];
}

// a const's value (book 21.2): exact, range-checked against its type, the
// initializer folded to the literal; 0 when it cannot be computed
export func cte_const_value[n: i64, s: i64] return[i64] {
    expr init = const_init[n];
    if[cte_expr[init] == 0] {
        return 0;
    };
    expr t = ty_h[as_sym[s].ty];
    if[cv_kind[G_cte_v] != 0] {
        cte_fold[init, G_cte_v];
        return 1;
    };
    if[t != 0 && as_ty[t].kind == TY_INT && bi_fits[G_cte_v, as_ty[t].a, as_ty[t].b] == 0] {
        sem_actual[t];
        sem_err["S005", init, msg_types["Value out of range for ", t, "", ty_void[], ""]];
        return 1;
    };
    if[bi_fits[G_cte_v, 64, 1] == 1] {
        set as_sym[s].value = bi_to_i64[G_cte_v];
        set as_sym[s].known = 1;
    };
    cte_fold[init, G_cte_v];
    return 1;
}

// evaluate a const of literals and operators now, exactly; quietly 0 when
// it cannot be computed here
export func cte_const_now[n: i64, s: ptr[symbol]] return[i64] {
    expr st = cte_save[];
    expr r  = cte_const_now_in[n, sym_h[s]];
    cte_restore[st];
    return r;
}

func cte_const_now_in[n: i64, s: i64] return[i64] {
    set G_cte_mod       = cur_module[];
    set G_cte_seen      = fe_alloc_total[];
    set G_cte_failed    = 0;
    set G_cte_sig       = 0;
    set G_cte_mut       = 0;
    set G_cte_rtcode    = cstr_addr["S052"];
    set G_cte_quiet     = 1;
    set G_cte_hard_code = 0;
    expr ok             = cte_expr[const_init[n]];
    set G_cte_quiet     = 0;
    if[ok == 0] {
        if[G_cte_hard_code != 0] {
            // known values, a definite error: report it, no run-time fallback
            sem_err[cstr_at[G_cte_hard_code], G_cte_hard_n, cstr_at[G_cte_hard_msg]];
            set G_cte_hard_code = 0;
            return 1;
        };
        return 0;
    };
    set G_cte_failed = 0;
    return cte_const_value[n, s];
}

// the truth of a checked boolean expression at compile time: 1, 0, or -1
// when it cannot be computed (quietly)
export func cte_try_bool[n: i64] return[i64] {
    if[G_cte_env == 0] {
        fe_perm_begin[];
        set G_cte_env = fe_alloc[CTE_ENV_CAP *% sizeof[env_entry] as i64];
        fe_perm_end[];
        set G_cte_envcap = CTE_ENV_CAP;
    };
    set G_cte_n      = 0;
    set G_cte_base   = 0;
    set G_cte_depth  = 0;
    set G_cte_mod    = cur_module[];
    set G_cte_seen   = fe_alloc_total[];
    set G_cte_failed = 0;
    set G_cte_sig    = 0;
    set G_cte_mut    = 0;
    set G_cte_rtcode = cstr_addr["S052"];
    set G_cte_quiet  = 1;
    expr ok          = cte_expr[n];
    set G_cte_quiet  = 0;
    set G_cte_failed = 0;
    if[ok == 0] {
        return 0 -% 1;
    };
    return cte_true[];
}

// ── boxed compile-time values (book 21.1) ───────────────────────────────

export func cv_kind[v: i64] return[i64] {
    @unsafe {
        if[v == 0] {
            return 0;
        };
        expr w = deref[bitcast[v, rawptr], i64];
        if[w == CV_FLOAT || w == CV_STR || w == CV_AGG || w == CV_UNION || w == CV_CODE || w == CV_TYPE] {
            return w;
        };
        return 0;
    };
}

export func cv_float[bits: i64] return[i64] {
    expr v                     = fe_alloc[sizeof[float_value] as i64];
    set as_float_value[v].kind = CV_FLOAT;
    set as_float_value[v].bits = bits;
    return v;
}

export func cv_str[p_text: cstr, n: i64] return[i64] {
    expr p                   = cstr_addr[p_text];
    expr v                   = fe_alloc[sizeof[str_value] as i64];
    set as_str_value[v].kind = CV_STR;
    set as_str_value[v].data = p;
    set as_str_value[v].len  = n;
    return v;
}

export func cv_agg[t: i64, n: i64] return[i64] {
    expr v                    = fe_alloc[sizeof[agg_value] as i64 +% n *% 8];
    set as_agg_value[v].kind  = CV_AGG;
    set as_agg_value[v].ty    = t;
    set as_agg_value[v].count = n;
    return v;
}

export func cv_union[t: i64, idx: i64, payload: i64] return[i64] {
    expr v                        = fe_alloc[sizeof[union_value] as i64];
    set as_union_value[v].kind    = CV_UNION;
    set as_union_value[v].ty      = t;
    set as_union_value[v].index   = idx;
    set as_union_value[v].payload = payload;
    return v;
}

// ── floats ──────────────────────────────────────────────────────────────

mut G_cte_fbits: i64 = 0;

// 2^k as an f64 bit pattern (k in the normal range)
export func cf_pow2[k: i64] return[i64] {
    return (k +% 1023) << 52;
}

// 10^k, exact for k <= 22
export func cf_pow10[k: i64] return[i64] {
    mut r: i64 = cf_from_int[1];
    expr ten   = cf_from_int[10];
    mut i: i64 = 0;
    limit[i < k][i +%= 1] {
        set r = cf_mul[r, ten];
    };
    return r;
}

// a float literal's text -> G_cte_fbits: decimal (d.d, d.de+x) and the hex
// form compile-time folding writes (0x1.8p+1)
export func cte_parse_float[p: i64, n: i64] return[i64] {
    mut i: i64   = 0;
    mut neg: i64 = 0;
    if[i < n && byte_of[p] == '-' as i64] {
        set neg = 1;
        set i   = 1;
    };
    if[i +% 1 < n && byte_at[p, i] == '0' as i64 && (byte_of[p +% i +% 1] == 'x' as i64 || byte_of[p +% i +% 1] == 'X' as i64)] {
        set i += 2;
        mut mant: i64     = 0;
        mut fd: i64       = 0;
        mut seen_dot: i64 = 0;
        limit[i < n && byte_at[p, i] != 'p' as i64 && byte_at[p, i] != 'P' as i64][i +%= 1] {
            expr c = byte_at[p, i];
            if[c == 46] {
                set seen_dot = 1;
            } elif[c != 95] {
                expr d = hex_val[c];
                if[d < 0] {
                    return 0;
                };
                set mant = mant *% 16 +% d;
                if[seen_dot == 1] {
                    set fd += 1;
                };
            };
        };
        mut ex: i64   = 0;
        mut eneg: i64 = 0;
        if[i < n] {
            set i += 1;
            if[i < n && byte_at[p, i] == '-' as i64] {
                set eneg = 1;
                set i += 1;
            } elif[i < n && byte_at[p, i] == '+' as i64] {
                set i += 1;
            };
            limit[i < n][i +%= 1] {
                set ex = ex *% 10 +% byte_at[p, i] -% 48;
            };
        };
        if[eneg == 1] {
            set ex = 0 -% ex;
        };
        set ex -= fd *% 4;
        mut f: i64 = cf_from_int[mant];
        // scale by 2^ex in steps that stay normal
        limit[ex > 0] {
            mut st: i64 = ex;
            if[st > 1000] { set st = 1000; };
            set f = cf_mul[f, cf_pow2[st]];
            set ex -= st;
        };
        limit[ex < 0] {
            mut st2: i64 = 0 -% ex;
            if[st2 > 1000] { set st2 = 1000; };
            set f = cf_mul[f, cf_pow2[0 -% st2]];
            set ex += st2;
        };
        if[neg == 1] {
            set f = f ^^ (0 -% 9223372036854775807 -% 1);
        };
        set G_cte_fbits = f;
        return 1;
    };
    // decimal: up to 18 significant digits exactly, then a power of ten
    mut m: i64      = 0;
    mut digits: i64 = 0;
    mut scale: i64  = 0;
    mut dot: i64    = 0;
    limit[i < n && byte_at[p, i] != 'e' as i64 && byte_at[p, i] != 'E' as i64][i +%= 1] {
        expr c = byte_at[p, i];
        if[c == 46] {
            set dot = 1;
        } elif[c >= 48 && c <= 57] {
            if[digits < 18] {
                set m = m *% 10 +% c -% 48;
                if[m > 0] {
                    set digits += 1;
                };
                if[dot == 1] {
                    set scale -= 1;
                };
            } elif[dot == 0] {
                set scale += 1;
            };
        } elif[c != 95] {
            return 0;
        };
    };
    if[i < n] {
        set i += 1;
        mut ex: i64   = 0;
        mut eneg: i64 = 0;
        if[i < n && byte_at[p, i] == '-' as i64] {
            set eneg = 1;
            set i += 1;
        } elif[i < n && byte_at[p, i] == '+' as i64] {
            set i += 1;
        };
        limit[i < n][i +%= 1] {
            set ex = ex *% 10 +% byte_at[p, i] -% 48;
        };
        if[eneg == 1] {
            set ex = 0 -% ex;
        };
        set scale += ex;
    };
    mut f: i64 = cf_from_int[m];
    limit[scale > 0] {
        mut st: i64 = scale;
        if[st > 22] { set st = 22; };
        set f = cf_mul[f, cf_pow10[st]];
        set scale -= st;
    };
    limit[scale < 0] {
        mut st2: i64 = 0 -% scale;
        if[st2 > 22] { set st2 = 22; };
        set f = cf_div[f, cf_pow10[st2]];
        set scale += st2;
    };
    if[neg == 1] {
        set f = f ^^ (0 -% 9223372036854775807 -% 1);
    };
    set G_cte_fbits = f;
    return 1;
}

// the f64 bits of a value (a float, or an int that fits 64 bits); -1 flag
// in G_cte_failed when it has none
export func cte_as_fbits[n: i64, v: i64] return[i64] {
    if[cv_kind[v] == CV_FLOAT] {
        return as_float_value[v].bits;
    };
    if[cv_kind[v] == 0 && bi_fits[v, 64, 1] == 1] {
        return cf_from_int[bi_to_i64[v]];
    };
    cte_fail["P031", n, "This value is not a number at compile time"];
    return 0;
}

export func cte_float_op[n: i64, o: i64, l: i64, r: i64] return[i64] {
    if[o == T_CARET && cv_kind[r] == 0 && bi_fits[r, 64, 1] == 1] {
        // float ^ integer: the steps of the runtime's __sigma_powi_f64
        mut acc: i64 = cf_from_int[1];
        mut fb: i64  = cte_as_fbits[n, l];
        if[G_cte_failed == 1] {
            return 0;
        };
        expr e0    = bi_to_i64[r];
        mut k: i64 = e0;
        if[e0 < 0] {
            set k = 0 -% e0;
        };
        limit[k != 0] {
            if[(k & 1) == 1] {
                set acc = cf_mul[acc, fb];
            };
            set fb = cf_mul[fb, fb];
            set k  = (k >> 1) & 9223372036854775807;
        };
        if[e0 < 0] {
            set acc = cf_div[cf_from_int[1], acc];
        };
        set G_cte_v = cv_float[acc];
        return 1;
    };
    expr a = cte_as_fbits[n, l];
    expr b = cte_as_fbits[n, r];
    if[G_cte_failed == 1] {
        return 0;
    };
    if[o == T_PLUS] { set G_cte_v = cv_float[cf_add[a, b]]; return 1; };
    if[o == T_MINUS] { set G_cte_v = cv_float[cf_sub[a, b]]; return 1; };
    if[o == T_STAR] { set G_cte_v = cv_float[cf_mul[a, b]]; return 1; };
    if[o == T_SLASH] { set G_cte_v = cv_float[cf_div[a, b]]; return 1; };
    expr c = cf_cmp[a, b];
    if[o == T_EQEQ] { return cte_bool[c == 0]; };
    if[o == T_NE] { return cte_bool[c != 0]; };
    if[o == T_LT] { return cte_bool[c == 0 -% 1]; };
    if[o == T_GT] { return cte_bool[c == 1]; };
    if[o == T_LE] { return cte_bool[c == 0 -% 1 || c == 0]; };
    if[o == T_GE] { return cte_bool[c == 1 || c == 0]; };
    return cte_fail["P031", n, "This operator does not apply to floats at compile time"];
}

// an f64 as exact hex-float text: [-]0x1.<13 hex>p<exp>
export func float_text[bits: i64] return[i64] {
    expr b = buf_new[32];
    if[bits < 0] {
        buf_byte[b, 45];
    };
    expr ex   = (bits >> 52) & 2047;
    expr frac = bits & 4503599627370495;
    if[ex == 2047] {
        return 0;
    };
    if[ex == 0 && frac == 0] {
        buf_cstr[b, "0x0p+0"];
        return buf_cstr_copy[b];
    };
    if[ex == 0] {
        buf_cstr[b, "0x0."];
    } else {
        buf_cstr[b, "0x1."];
    };
    mut sh: i64 = 48;
    limit[sh >= 0][sh -%= 4] {
        expr d = (frac >> sh) & 15;
        if[d < 10] {
            buf_byte[b, 48 +% d];
        } else {
            buf_byte[b, 87 +% d];
        };
    };
    buf_byte[b, 112];
    mut e2: i64 = ex -% 1023;
    if[ex == 0] {
        set e2 = 0 -% 1022;
    };
    if[e2 < 0] {
        buf_byte[b, 45];
        buf_int[b, 0 -% e2];
    } else {
        buf_byte[b, 43];
        buf_int[b, e2];
    };
    return buf_cstr_copy[b];
}

// ── strings ─────────────────────────────────────────────────────────────

// a string literal's bytes (escapes decoded)
export func cte_string[n: i64] return[i64] {
    expr p   = str_token[n];
    expr len = str_token_len[n];
    if[len < 2 || byte_of[p] != '"' as i64] {
        return cte_fail["P031", n, "This string literal form is not supported at compile time"];
    };
    expr b       = buf_new[len];
    mut i: i64   = 1;
    mut end: i64 = len -% 1;
    // """...""": the text between the triple quotes
    if[len >= 6 && byte_of[p +% 1] == '"' as i64 && byte_of[p +% 2] == '"' as i64] {
        set i   = 3;
        set end = len -% 3;
    };
    limit[i < end][i +%= 1] {
        expr c = byte_at[p, i];
        if[c == 92 && i +% 1 < end] {
            set i += 1;
            expr x = byte_at[p, i];
            if[x == 110] {
                buf_byte[b, 10];
            } elif[x == 116] {
                buf_byte[b, 9];
            } elif[x == 114] {
                buf_byte[b, 13];
            } elif[x == 48] {
                buf_byte[b, 0];
            } elif[x == 120 && i +% 2 < end] {
                buf_byte[
                    b,
                    hex_val[byte_of[p +% i +% 1]] *% 16 +% hex_val[byte_of[p +% i +% 2]],
                ];
                set i += 2;
            } elif[x == 92 || x == 34 || x == 39] {
                buf_byte[b, x];
            } else {
                return cte_fail["P031", n, "This escape is not supported at compile time"];
            };
        } else {
            buf_byte[b, c];
        };
    };
    set G_cte_v = cv_str[cstr_at[buf_data[b]], buf_len[b]];
    return 1;
}

// a str's bytes as literal text, quoted and escaped
export func str_text[p: i64, n: i64] return[i64] {
    expr b = buf_new[n +% 8];
    buf_byte[b, 34];
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr c = byte_at[p, i];
        if[c == 34 || c == 92] {
            buf_byte[b, 92];
            buf_byte[b, c];
        } elif[c == 10] {
            buf_cstr[b, "\\n"];
        } elif[c == 9] {
            buf_cstr[b, "\\t"];
        } elif[c < 32 || c >= 127] {
            buf_cstr[b, "\\x"];
            buf_byte[b, hex_char[c / 16]];
            buf_byte[b, hex_char[c % 16]];
        } else {
            buf_byte[b, c];
        };
    };
    buf_byte[b, 34];
    return buf_cstr_copy[b];
}

// s[i] on a compile-time str: the byte
export func cte_index[n: i64] return[i64] {
    if[cte_expr[apply_callee[n]] == 0] {
        return 0;
    };
    expr sv = G_cte_v;
    if[cte_expr[apply_args[n]] == 0] {
        return 0;
    };
    if[cv_kind[sv] == CV_AGG && cte_is_seq[sv] == 1 && cv_kind[G_cte_v] == 0] {
        // t[i] on a tuple or an array
        expr ti = bi_to_i64[G_cte_v];
        if[bi_fits[G_cte_v, 63, 1] == 0 || ti < 0 || ti >= as_agg_value[sv].count] {
            return cte_fail["P031", n, "Index out of bounds at compile time"];
        };
        set G_cte_v = cv_item[sv, ti];
        return 1;
    };
    if[cv_kind[sv] != CV_STR || cv_kind[G_cte_v] != 0] {
        return cte_fail["P031", n, "Only a str, a tuple or an array can be indexed at compile time"];
    };
    if[bi_fits[G_cte_v, 63, 1] == 0 || bi_to_i64[G_cte_v] < 0 || bi_to_i64[G_cte_v] >= as_str_value[sv].len] {
        return cte_fail["P031", n, "Index out of bounds at compile time"];
    };
    set G_cte_v = bi_from[byte_at[as_str_value[sv].data, bi_to_i64[G_cte_v]]];
    return 1;
}

// ── stores and unions ───────────────────────────────────────────────────

// the field position of (p, n) in store declaration sd, or -1
export func field_pos[sd: i64, p: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    mut m: i64 = node_c[sd];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD] {
            if[mem_eq[field_name[m], field_name_len[m], cstr_at[p], n] == 1] {
                return i;
            };
            set i += 1;
        };
        set m = node_next[m];
    };
    return 0 -% 1;
}

export func field_count[sd: i64] return[i64] {
    mut i: i64 = 0;
    mut m: i64 = node_c[sd];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD] {
            set i += 1;
        };
        set m = node_next[m];
    };
    return i;
}

// Fill an omitted store field from its declaration, or from its zero value.
func cte_instance_default[v: i64, set_mask: i64, field: i64, i: i64] return[i64] {
    @unsafe {
        if[deref[bitcast[set_mask +% i *% 8, rawptr], i64] != 0] {
            return 1;
        };
        expr d = field_default[field];
        if[d != 0] {
            if[cte_expr[d] == 0] {
                return 0;
            };
            cv_set_item[v, i, G_cte_v];
            return 1;
        };
        expr ft = deref[bitcast[node_ty[field], rawptr], i64];
        if[ft == TY_F64 || ft == TY_F32] {
            cv_set_item[v, i, cv_float[0]];
        } else {
            cv_set_item[v, i, bi_from[0]];
        };
        return 1;
    };
}

// store[f = v, ...]: an instance; omitted fields take their initializer
// or zero (book 5.14)
export func cte_instance[n: i64] return[i64] {
    @unsafe {
        expr t = node_ty[n];
        if[t == 0 || as_ty[t].kind != TY_STORE] {
            return cte_fail["P031", n, "Only store instances are built at compile time"];
        };
        expr sd       = as_ty[t].c;
        expr nf       = field_count[sd];
        expr v        = cv_agg[t, nf];
        expr set_mask = fe_alloc[nf *% 8 +% 8];
        mut pos: i64  = 0;
        mut a: i64    = apply_args[n];
        limit[a != 0] {
            mut fi: i64 = pos;
            mut av: i64 = a;
            if[node_kind[a] == N_NAMEDARG] {
                set fi = field_pos[sd, namedarg_name[a], namedarg_name_len[a]];
                set av = namedarg_value[a];
                if[namedarg_operator[a] != T_EQ && namedarg_operator[a] != 0] {
                    return cte_fail[
                        "P031",
                        n,
                        "Compound field initializers are not supported at compile time",
                    ];
                };
            };
            if[fi < 0 || fi >= nf] {
                return cte_fail["P031", a, "No such field at compile time"];
            };
            if[cte_expr[av] == 0] {
                return 0;
            };
            cv_set_item[v, fi, G_cte_v];
            set deref[bitcast[set_mask +% fi *% 8, rawptr], i64] = 1;
            set pos += 1;
            set a = node_next[a];
        };
        mut i: i64 = 0;
        mut m: i64 = node_c[sd];
        limit[m != 0] {
            if[node_kind[m] == N_FIELD] {
                if[cte_instance_default[v, set_mask, m, i] == 0] {
                    return 0;
                };
                set i += 1;
            };
            set m = node_next[m];
        };
        set G_cte_v = v;
        return 1;
    };
}

export func cte_field[n: i64] return[i64] {
    if[cte_expr[member_object[n]] == 0] {
        return 0;
    };
    expr v = G_cte_v;
    if[cv_kind[v] != CV_AGG || as_agg_value[v].ty == 0] {
        return cte_fail["P031", n, "A field is read at compile time only from a store instance"];
    };
    expr fi = field_pos[
        as_ty[as_agg_value[v].ty].c,
        member_name[n],
        member_name_len[n],
    ];
    if[fi < 0] {
        return cte_fail["P031", n, "No such field at compile time"];
    };
    set G_cte_v = cv_item[v, fi];
    return 1;
}

// Name.Variant[payload] / Ok[v]: a union value
export func cte_variant[n: i64] return[i64] {
    expr vrt  = node_e[n];
    expr args = apply_args[n];
    if[args == 0] {
        set G_cte_v = cv_union[node_ty[n], as_variant[vrt].discriminant, 0];
        return 1;
    };
    if[node_next[args] == 0] {
        mut a1: i64 = args;
        if[node_kind[args] == N_NAMEDARG] {
            set a1 = namedarg_value[args];
        };
        if[cte_expr[a1] == 0] {
            return 0;
        };
        set G_cte_v = cv_union[node_ty[n], as_variant[vrt].discriminant, G_cte_v];
        return 1;
    };
    // a payload tuple: an anonymous aggregate
    mut cnt: i64 = 0;
    mut a: i64   = args;
    limit[a != 0] {
        set cnt += 1;
        set a = node_next[a];
    };
    expr tup   = cv_agg[0, cnt];
    set a      = args;
    mut i: i64 = 0;
    limit[a != 0] {
        mut av: i64 = a;
        if[node_kind[a] == N_NAMEDARG] {
            set av = namedarg_value[a];
        };
        if[cte_expr[av] == 0] {
            return 0;
        };
        cv_set_item[tup, i, G_cte_v];
        set i += 1;
        set a = node_next[a];
    };
    set G_cte_v = cv_union[node_ty[n], as_variant[vrt].discriminant, tup];
    return 1;
}

// ── match (book 21.3: match on constants) ───────────────────────────────

export func cte_equal[a: i64, b: i64] return[i64] {
    @unsafe {
        expr ka = cv_kind[a];
        expr kb = cv_kind[b];
        if[ka == 0 && kb == 0] {
            if[bi_cmp[a, b] == 0] {
                return 1;
            };
            return 0;
        };
        if[ka == CV_STR && kb == CV_STR] {
            return mem_eq[
                as_str_value[a].data,
                as_str_value[a].len,
                cstr_at[as_str_value[b].data],
                as_str_value[b].len,
            ];
        };
        if[ka == CV_FLOAT || kb == CV_FLOAT] {
            if[ka == 0 && bi_fits[a, 64, 1] == 0] {
                return 0;
            };
            if[kb == 0 && bi_fits[b, 64, 1] == 0] {
                return 0;
            };
            mut fa: i64 = 0;
            mut fb: i64 = 0;
            if[ka == CV_FLOAT] { set fa = deref[
                bitcast[a +% 8, rawptr],
                i64,
            ]; } else { set fa = cf_from_int[bi_to_i64[a]]; };
            if[kb == CV_FLOAT] { set fb = deref[
                bitcast[b +% 8, rawptr],
                i64,
            ]; } else { set fb = cf_from_int[bi_to_i64[b]]; };
            if[cf_cmp[fa, fb] == 0] {
                return 1;
            };
            return 0;
        };
        return 0;
    };
}

// does pattern pat match value sv? binds its names; -1 on a failure
export func cte_pat[pat: i64, sv: i64] return[i64] {
    expr pk = node_kind[pat];
    if[pk == N_WILD] {
        return 1;
    };
    if[cv_kind[sv] == CV_UNION] {
        if[(node_flags[pat] & F_RAW) != 0 && node_e[pat] != 0 && node_variant[pat] == 0] {
            // a catch-all binding of the whole union
            cte_bind[node_e[pat], sv];
            return 1;
        };
        expr vrt = node_variant[pat];
        if[vrt == 0] {
            return 0;
        };
        if[as_variant[vrt].discriminant != as_union_value[sv].index] {
            return 0;
        };
        expr pay = as_union_value[sv].payload;
        if[pk == N_APPLY] {
            mut a: i64 = apply_args[pat];
            if[cv_kind[pay] == CV_AGG && as_agg_value[pay].ty == 0] {
                mut i: i64 = 0;
                limit[a != 0 && i < as_agg_value[pay].count][i +%= 1] {
                    if[node_kind[a] == N_IDENT && node_e[a] != 0] {
                        cte_bind[node_e[a], cv_item[pay, i]];
                    };
                    set a = node_next[a];
                };
            } elif[a != 0 && node_kind[a] == N_IDENT && node_e[a] != 0] {
                cte_bind[node_e[a], pay];
            };
        } elif[node_e[pat] != 0 && pay != 0] {
            // i64 => : the scrutinee's name is the payload
            cte_bind[node_e[pat], pay];
        };
        return 1;
    };
    if[pk == N_IDENT && (node_flags[pat] & F_RAW) != 0 && node_e[pat] != 0] {
        cte_bind[node_e[pat], sv];
        return 1;
    };
    if[pk == N_RANGE] {
        if[range_lo[pat] != 0] {
            if[cte_expr[range_lo[pat]] == 0] {
                return 0 -% 1;
            };
            if[cv_kind[G_cte_v] != 0 || cv_kind[sv] != 0 || bi_cmp[sv, G_cte_v] < 0] {
                return 0;
            };
        };
        if[range_hi[pat] != 0] {
            if[cte_expr[range_hi[pat]] == 0] {
                return 0 -% 1;
            };
            if[cv_kind[G_cte_v] != 0 || cv_kind[sv] != 0 || bi_cmp[sv, G_cte_v] > 0] {
                return 0;
            };
        };
        return 1;
    };
    if[pk == N_TYPEUNION] {
        mut alt: i64 = typeunion_member[pat];
        limit[alt != 0] {
            if[cte_expr[alt] == 0] {
                return 0 -% 1;
            };
            if[cte_equal[sv, G_cte_v] == 1] {
                return 1;
            };
            set alt = node_next[alt];
        };
        return 0;
    };
    if[cte_expr[pat] == 0] {
        return 0 -% 1;
    };
    return cte_equal[sv, G_cte_v];
}

// match as a value (is_value 1) or a statement
export func cte_match[n: i64, is_value: i64] return[i64] {
    if[cte_expr[match_scrutinee[n]] == 0] {
        return 0;
    };
    expr sv      = G_cte_v;
    mut arm: i64 = match_arms[n];
    limit[arm != 0] {
        expr save_n = G_cte_n;
        mut m: i64  = cte_pat[node_a[arm], sv];
        if[m < 0] {
            return 0;
        };
        if[m == 1 && node_b[arm] != 0] {
            if[cte_expr[node_b[arm]] == 0] {
                return 0;
            };
            if[cte_true[] == 0] {
                set m = 0;
            };
        };
        if[m == 1] {
            expr body   = node_c[arm];
            expr bk     = node_kind[body];
            mut ok: i64 = 1;
            if[bk == N_BLOCK] {
                cte_block[body];
            } elif[bk == N_SET || bk == N_RETURN || bk == N_BREAK || bk == N_CONTINUE || bk == N_HALT || bk == N_GUARD || bk == N_ASSIGN] {
                cte_stmt[body];
            } else {
                set ok = cte_expr[body];
            };
            if[G_cte_failed == 1] {
                set ok = 0;
            };
            set G_cte_n = save_n;
            return ok;
        };
        set G_cte_n = save_n;
        set arm     = node_next[arm];
    };
    if[is_value == 1] {
        return cte_fail["P031", n, "No arm of this match applies at compile time"];
    };
    return 1;
}

// ── materialization (book 21.5) ─────────────────────────────────────────

// a checked literal node of type t for a boxed value, or 0
export func cte_literal[v: i64, t: i64, like: i64] return[i64] {
    @unsafe {
        expr k   = cv_kind[v];
        expr lit = node_clone[like];
        node_set_next[lit, 0];
        node_set_c[lit, 0];
        node_set_d[lit, 0];
        node_set_e[lit, 0];
        node_set_f[lit, 0];
        node_set_flags[lit, 0];
        node_set_ty[lit, t];
        if[k == 0] {
            cte_fold[lit, v];
            node_set_ty[lit, t];
            return lit;
        };
        if[k == CV_FLOAT] {
            mut bits: i64  = as_float_value[v].bits;
            expr txt: cstr = cstr_at[float_text[bits]];
            if[txt == null] {
                return 0;
            };
            set deref[bitcast[lit, rawptr], i64] = N_FLOAT;
            node_set_a[lit, txt];
            node_set_b[lit, cstr_at[cstr_len[txt]]];
            return lit;
        };
        if[k == CV_STR] {
            expr stxt: cstr                      = cstr_at[str_text[as_str_value[v].data, as_str_value[v].len]];
            set deref[bitcast[lit, rawptr], i64] = N_STR;
            node_set_a[lit, stxt];
            node_set_b[lit, cstr_at[cstr_len[stxt]]];
            return lit;
        };
        if[k == CV_AGG && t != 0 && as_ty[t].kind == TY_TUPLE] {
            // (literal, literal, ...)
            expr head  = fe_alloc[8];
            mut i: i64 = 0;
            mut m: i64 = as_ty[t].a;
            limit[m != 0 && i < as_agg_value[v].count] {
                expr fv = cte_literal[
                    cv_item[v, i],
                    as_ty[m].a,
                    like,
                ];
                if[fv == 0] {
                    return 0;
                };
                node_set_next[fv, 0];
                list_append[head, fv];
                set i += 1;
                set m = as_ty[m].b;
            };
            set deref[bitcast[lit, rawptr], i64] = N_TUPLE;
            node_set_a[lit, cstr_at[deref[bitcast[head, rawptr], i64]]];
            node_set_ty[lit, t];
            return lit;
        };
        if[k == CV_AGG && t != 0 && as_ty[t].kind == TY_STORE && as_agg_value[v].ty != 0] {
            // store[f = literal, ...]
            expr sd    = as_ty[t].c;
            expr head  = fe_alloc[8];
            mut i: i64 = 0;
            mut m: i64 = node_c[sd];
            limit[m != 0] {
                if[node_kind[m] == N_FIELD] {
                    expr fv = cte_literal[cv_item[v, i], node_ty[m], like];
                    if[fv == 0] {
                        return 0;
                    };
                    expr na                             = node_clone[like];
                    set deref[bitcast[na, rawptr], i64] = N_NAMEDARG;
                    node_set_a[na, cstr_at[node_a[m]]];
                    node_set_b[na, cstr_at[node_b[m]]];
                    node_set_c[na, fv];
                    node_set_d[na, T_EQ];
                    node_set_binding[na, node_symbol[m]];
                    node_set_f[na, 0];
                    node_set_next[na, 0];
                    node_set_ty[na, node_ty[m]];
                    list_append[head, na];
                    set i += 1;
                };
                set m = node_next[m];
            };
            set deref[bitcast[lit, rawptr], i64] = N_APPLY;
            node_set_a[lit, cstr_at[0]];
            node_set_b[lit, cstr_at[deref[bitcast[head, rawptr], i64]]];
            node_set_f[lit, AK_INSTANCE];
            return lit;
        };
        return 0;
    };
}

export func hex_char[d: i64] return[i64] {
    if[d < 10] {
        return 48 +% d;
    };
    return 87 +% d;
}

// ── code values (book 22.4) ─────────────────────────────────────────────

export func cv_code[node: i64, cat: i64] return[i64] {
    expr v                        = fe_alloc[sizeof[code_value] as i64];
    set as_code_value[v].kind     = CV_CODE;
    set as_code_value[v].node     = node;
    set as_code_value[v].category = cat;
    return v;
}

// the code a value holds: its node (list), or 0 when v is not code
export func cv_code_node[v: i64] return[i64] {
    if[cv_kind[v] != CV_CODE] {
        return 0;
    };
    return as_code_value[v].node;
}

export func cv_code_cat[v: i64] return[i64] {
    if[cv_kind[v] != CV_CODE] {
        return 0;
    };
    return as_code_value[v].category;
}

mut G_cte_gen: i64  = 0; // the generator instance running (its type parameters fill holes)
mut G_cte_prov: i64 = 0; // the provenance of the code it makes

/*
 * @ast { ... } run (book 22.4, 22.8): an instance of the quoted tree in
 * which every name bound in the running call stands for its value: code
 * is copied in, a str fills name holes and is a string literal elsewhere,
 * other values become literals; the generator's type parameters are
 * their types' names
 */
export func cte_quote[n: i64] return[i64] {
    expr before = gget_G_qclone_n[];
    // at most the budget left, and never more than CTE_MAX_QUOTE nodes
    // in one copy
    mut room: i64 = cte_max_ops[] -% cte_ops_used[];
    if[room > CTE_MAX_QUOTE] {
        set room = CTE_MAX_QUOTE;
    };
    if[room < 1] {
        set room = 1;
    };
    gset_G_qclone_lim[before +% room +% 1];
    expr qok = cte_quote_in[n];
    gset_G_qclone_lim[0];
    if[gget_G_qclone_n[] -% before > room] {
        expr b = buf_new[96];
        buf_cstr[b, "Compile-time code grew past the limit of "];
        buf_int[b, room];
        buf_cstr[b, " nodes in one @ast (the operation budget; -Z cte-ops=N)"];
        return cte_fail_hard["S053", n, cstr_at[buf_cstr_copy[b]]];
    };
    if[qok == 0] {
        return 0;
    };
    // every node copied is an operation (book 21.3)
    expr ok = cte_charge[n, gget_G_qclone_n[] -% before];
    return ok;
}

func cte_quote_in[n: i64] return[i64] {
    expr sub    = cte_frame_sub[];
    mut ns: i64 = G_cte_nsub;
    expr cap    = G_cte_capsub;
    if[(node_flags[n] & F_RAW) != 0] {
        set G_cte_v = cv_code[quote_clone_list[node_a[n], sub, ns, G_cte_prov], 2];
        return 1;
    };
    expr first = block_statements[node_a[n]];
    // hygiene: the code's own bindings are fresh in each instance
    set ns = quote_hygiene[first, sub, ns, cap];
    if[first != 0 && node_next[first] == 0 && node_kind[first] == N_EXPRSTMT && (node_flags[first] & F_NOSEMI) != 0] {
        // @ast { e }: one expression, no ';' (with one, a statement)
        set G_cte_v = cv_code[quote_clone[node_a[first], sub, ns, G_cte_prov], 1];
        return 1;
    };
    set G_cte_v = cv_code[quote_clone_list[first, sub, ns, G_cte_prov], CODE_STMTS];
    return 1;
}

mut G_cte_nsub: i64   = 0;
mut G_cte_capsub: i64 = 0;

/*
 * the running call's names as a substitution (comptime/quote): code is
 * copied in, a str fills name holes and is a string literal elsewhere, a
 * type is a node naming it, other values become literals; the
 * generator's type parameters are their types' names. G_cte_nsub gets
 * the count, G_cte_capsub the room
 */
export func cte_frame_sub[] return[i64] {
    expr cap    = G_cte_n -% G_cte_base +% count_args[node_f[G_cte_gen]] +% 65;
    expr sub    = subst_new[cap];
    mut ns: i64 = 0;
    mut i: i64  = G_cte_n -% 1;
    limit[i >= G_cte_base][i -%= 1] {
        expr s               = as_env_entry[env_at[i]].binding;
        expr v               = as_env_entry[env_at[i]].value;
        expr e               = subst_at[sub, ns];
        expr vk              = cv_kind[v];
        set as_subst[e].name = as_sym[s].name;
        set as_subst[e].len  = as_sym[s].len;
        if[vk == CV_TYPE] {
            set as_subst[e].kind  = SUB_CODE;
            set as_subst[e].value = as_type_value[v].node;
            set as_subst[e].extra = CODE_EXPR;
        } elif[vk == CV_CODE && as_code_value[v].category == CODE_INPLACE && as_code_value[v].node != 0] {
            // code referring to a declaration (@syntax, @decls): in a
            // hole it is the declaration's name
            expr dref             = as_code_value[v].node;
            set as_subst[e].kind  = SUB_NAME;
            set as_subst[e].value = node_a[dref];
            set as_subst[e].extra = node_b[dref];
        } elif[vk == CV_CODE] {
            set as_subst[e].kind  = SUB_CODE;
            set as_subst[e].value = as_code_value[v].node;
            set as_subst[e].extra = as_code_value[v].category;
        } elif[vk == CV_STR] {
            set as_subst[e].kind  = SUB_STR;
            set as_subst[e].value = as_str_value[v].data;
            set as_subst[e].extra = as_str_value[v].len;
        } else {
            set as_subst[e].kind  = SUB_VALUE;
            set as_subst[e].value = v;
        };
        set ns += 1;
    };
    if[G_cte_gen != 0] {
        mut g: i64 = node_f[G_cte_gen];
        limit[g != 0] {
            if[node_ty[g] != 0] {
                expr e2                = subst_at[sub, ns];
                expr tn: cstr          = cstr_at[as_ty[node_ty[g]].name];
                set as_subst[e2].name  = node_a[g];
                set as_subst[e2].len   = node_b[g];
                set as_subst[e2].kind  = SUB_NAME;
                set as_subst[e2].value = cstr_addr[tn];
                set as_subst[e2].extra = cstr_len[tn];
                set ns += 1;
            };
            set g = node_next[g];
        };
    };
    set G_cte_nsub   = ns;
    set G_cte_capsub = cap;
    return sub;
}

/*
 * run generator fn (checked; an instance when it is generic) on the
 * arguments of a call (book 22.8): an argument that is a literal is its
 * value, any other is its code. 1 and G_cte_v = the code it returns
 */
export func cte_generate[fn: i64, vargs: i64, prov: i64, site: i64] return[i64] {
    expr save_gen  = G_cte_gen;
    expr save_prov = G_cte_prov;
    expr save_base = G_cte_base;
    expr save_n    = G_cte_n;
    expr save_mut  = G_cte_mut;
    if[G_cte_env == 0] {
        fe_perm_begin[];
        set G_cte_env = fe_alloc[CTE_ENV_CAP *% sizeof[env_entry] as i64];
        fe_perm_end[];
        set G_cte_envcap = CTE_ENV_CAP;
    };
    if[G_cte_depth == 0] {
        set G_cte_mod    = cur_module[];
        set G_cte_seen   = fe_alloc_total[];
        set G_cte_rtcode = cstr_addr["S060"];
    };
    set G_cte_gen    = fn;
    set G_cte_prov   = prov;
    set G_cte_failed = 0;
    if[G_cte_depth == 0] {
        // a @zork raise reports at the call (or syntax form) that ran
        // the generator, not at the generator's own declaration
        set G_cte_site = fn;
        if[site != 0] {
            set G_cte_site = site;
        };
    };
    set G_cte_base = G_cte_n;
    set G_cte_depth += 1;
    set G_cte_mut = 1;
    mut p: i64    = node_c[fn];
    mut a: i64    = vargs;
    limit[p != 0] {
        mut pv: i64 = bi_from[0];
        if[a != 0] {
            expr ak = node_kind[a];
            if[ak == N_OPAQUE] {
                // a procedural form's tokens: a parser cursor (22.17.1)
                set pv = cv_parser[a];
            } elif[ak == N_BLOCK] {
                // a block: one statement, itself (its scope kept)
                set pv = cv_code[a, CODE_STMTS];
            } elif[ak == N_ARRAYLIT && (node_flags[a] & F_QUOTE) != 0] {
                // a repetition (22.17): one code value per capture
                expr rn     = count_args[node_a[a]];
                expr rv     = cv_agg[node_ty[p], rn];
                mut ri: i64 = 0;
                mut rx: i64 = node_a[a];
                limit[rx != 0] {
                    cv_set_item[rv, ri, cv_code[rx, CODE_EXPR]];
                    set ri += 1;
                    set rx = node_next[rx];
                };
                set pv = rv;
            } elif[ak == N_INT || ak == N_STR || ak == N_BOOL || ak == N_CHAR || ak == N_FLOAT] {
                if[cte_expr[a] == 0] {
                    set pv = cv_code[a, CODE_EXPR];
                } else {
                    set pv = G_cte_v;
                };
            } else {
                set pv = cv_code[a, CODE_EXPR];
            };
            set a = node_next[a];
        };
        cte_bind[node_e[p], pv];
        set p = node_next[p];
    };
    set G_cte_sig = 0;
    cte_stmts[node_a[node_e[fn]]];
    mut ok: i64 = 1;
    if[G_cte_failed == 1] {
        set ok = 0;
    } elif[G_cte_sig == 1] {
        set G_cte_v = G_cte_ret;
    } else {
        set G_cte_v = cv_code[0, CODE_DECLS];
    };
    if[ok == 1 && vargs != 0 && node_kind[vargs] == N_OPAQUE] {
        // a procedural form: its parse function read all of it
        expr res = G_cte_v;
        if[cte_parser_finished[as_env_entry[env_at[G_cte_base]].value] == 0] {
            set ok = 0;
        };
        set G_cte_v = res;
    };
    set G_cte_sig = 0;
    set G_cte_depth -= 1;
    set G_cte_n    = save_n;
    set G_cte_base = save_base;
    set G_cte_mut  = save_mut;
    set G_cte_gen  = save_gen;
    set G_cte_prov = save_prov;
    return ok;
}

// the value of the last evaluation
export func cte_result[] return[i64] {
    return G_cte_v;
}

// code ++ code (book 22.8): the left's nodes, then the right's, as a list
// of the right's category (an empty side takes the other's)
export func cte_code_concat[l: i64, r: i64] return[i64] {
    expr ln = cv_code_node[l];
    expr rn = cv_code_node[r];
    if[ln == 0] {
        set G_cte_v = r;
        return 1;
    };
    if[rn == 0] {
        set G_cte_v = l;
        return 1;
    };
    mut cat: i64 = cv_code_cat[r];
    if[cat == CODE_EXPR] {
        set cat = CODE_STMTS;
    };
    expr head  = cte_code_stmts[quote_clone_list[ln, 0, 0, 0], cv_code_cat[l]];
    expr rn2   = cte_code_stmts[rn, cv_code_cat[r]];
    mut t: i64 = head;
    limit[node_next[t] != 0] {
        set t = node_next[t];
    };
    node_set_next[t, rn2];
    set G_cte_v = cv_code[head, cat];
    return 1;
}

// code of category cat as statements: an expression becomes its statement
export func cte_code_stmts[x: i64, cat: i64] return[i64] {
    @unsafe {
        if[cat != CODE_EXPR || x == 0] {
            return x;
        };
        expr st                             = node_clone[x];
        set deref[bitcast[st, rawptr], i64] = N_EXPRSTMT;
        node_set_a[st, cstr_at[x]];
        node_set_b[st, cstr_at[0]];
        node_set_c[st, 0];
        node_set_d[st, 0];
        node_set_e[st, 0];
        node_set_f[st, 0];
        node_set_flags[st, 0];
        node_set_next[st, 0];
        node_set_con[st, 0];
        return st;
    };
}

// is aggregate v a tuple or an array (indexed, with a len)?
export func cte_is_seq[v: i64] return[i64] {
    @unsafe {
        expr t = as_agg_value[v].ty;
        if[t == 0] {
            return 0;
        };
        expr tk = deref[bitcast[t, rawptr], i64];
        if[tk == TY_TUPLE || tk == TY_ARRAY] {
            return 1;
        };
        return 0;
    };
}

// @syntax[x] (book 22.7): the module's declaration x names, as code that
// refers to it (category 4: returning it splices nothing new)
export func cte_syntax[n: i64] return[i64] {
    mut x: i64 = apply_args[n];
    if[node_kind[x] == N_IDENT && node_e[x] != 0 && node_binding[x].kind == SK_PARAM] {
        if[cte_expr[x] == 0] {
            return 0;
        };
        set x = cv_code_node[G_cte_v];
    };
    if[x == 0 || node_kind[x] != N_IDENT] {
        return cte_fail["S062", n, "@syntax takes the name of a declaration"];
    };
    expr d = module_decl[node_a[x], node_b[x]];
    if[d == 0] {
        return cte_fail[
            "S062",
            n,
            msg_name["@syntax: '", node_a[x], node_b[x], "' names no function or store of this module"],
        ];
    };
    set G_cte_v = cv_code[d, CODE_INPLACE];
    return 1;
}

// c.add_attribute[#[a]] (book 22.7): the declaration gets the attribute
export func cte_code_method[n: i64] return[i64] {
    if[cte_expr[member_object[apply_callee[n]]] == 0] {
        return 0;
    };
    if[cv_code_cat[G_cte_v] == CODE_PARSER] {
        return cte_parser_method[n, G_cte_v];
    };
    if[cv_code_cat[G_cte_v] != CODE_INPLACE] {
        return cte_fail["S062", n, "add_attribute needs code from @syntax[...] (a declaration)"];
    };
    expr d  = cv_code_node[G_cte_v];
    expr at = apply_args[n];
    node_set_flags[d, node_flags[d] | attribute_flag[node_a[at], node_b[at]]];
    set G_cte_v = bi_from[0];
    return 1;
}

// c.kind / c.name (book 22.7)
export func cte_code_field[n: i64] return[i64] {
    if[cte_expr[member_object[n]] == 0] {
        return 0;
    };
    expr c  = cv_code_node[G_cte_v];
    expr ct = cv_code_cat[G_cte_v];
    if[ct == CODE_FIELD_OF] {
        return cte_field_info[n, c, as_code_value[G_cte_v].aux];
    };
    if[range_is[member_name[n], member_name_len[n], "name"] == 1] {
        if[c != 0 && ct == CODE_EXPR && node_kind[c] == N_IDENT] {
            // code that is a name
            set G_cte_v = cv_str[cstr_at[node_a[c]], node_b[c]];
            return 1;
        };
        if[c == 0 || (ct != CODE_DECLS && ct != CODE_INPLACE)] {
            set G_cte_v = cv_str["", 0];
            return 1;
        };
        set G_cte_v = cv_str[cstr_at[node_a[c]], node_b[c]];
        return 1;
    };
    mut kn: i64 = cstr_addr["expression"];
    if[c == 0] {
        set kn = cstr_addr["empty"];
    } elif[ct == CODE_STMTS] {
        set kn = cstr_addr["statements"];
    } elif[ct == CODE_DECLS || ct == CODE_INPLACE] {
        expr dk = node_kind[c];
        if[dk == N_FUNC] {
            set kn = cstr_addr["function"];
        } elif[dk == N_STORE] {
            set kn = cstr_addr["store"];
        } elif[dk == N_CONST] {
            set kn = cstr_addr["const"];
        } elif[dk == N_TYPEDEF] {
            set kn = cstr_addr["type"];
        } else {
            set kn = cstr_addr["declaration"];
        };
    };
    set G_cte_v = cv_str[cstr_at[kn], cstr_len[cstr_at[kn]]];
    return 1;
}

// @fields[T]: one code value per field (CODE_FIELD_OF: a field of store
// declaration d, its aux)
export func cte_fields[n: i64] return[i64] {
    expr d       = node_e[n];
    mut cnt: i64 = 0;
    mut m: i64   = node_c[d];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD] {
            set cnt += 1;
        };
        set m = node_next[m];
    };
    expr av    = cv_agg[node_ty[n], cnt];
    mut i: i64 = 0;
    set m      = node_c[d];
    limit[m != 0] {
        if[node_kind[m] == N_FIELD] {
            expr fv                        = fe_alloc[sizeof[code_value] as i64];
            set as_code_value[fv].kind     = CV_CODE;
            set as_code_value[fv].node     = m;
            set as_code_value[fv].category = CODE_FIELD_OF;
            set as_code_value[fv].aux      = d;
            cv_set_item[av, i, fv];
            set i += 1;
        };
        set m = node_next[m];
    };
    set G_cte_v = av;
    return 1;
}

// f.name / .kind / .type / .offset / .size of field m of store d
export func cte_field_info[n: i64, m: i64, d: i64] return[i64] {
    expr fname = member_name[n];
    expr flen  = member_name_len[n];
    if[range_is[fname, flen, "name"] == 1] {
        set G_cte_v = cv_str[cstr_at[field_name[m]], field_name_len[m]];
        return 1;
    };
    if[range_is[fname, flen, "kind"] == 1] {
        set G_cte_v = cv_str["field", 5];
        return 1;
    };
    expr fs = member_find[d, field_name[m], field_name_len[m]];
    if[range_is[fname, flen, "type"] == 1] {
        // a type value (22.15.6), so t == num and t.family work on it
        expr node  = quote_clone[node_c[m], 0, 0, G_cte_prov];
        mut t: i64 = 0;
        if[fs != 0] {
            set t = ty_h[as_sym[fs].ty];
        };
        if[t == 0] {
            set t = resolve_type[node];
        };
        if[t == 0 || as_ty[t].kind == TY_ERROR] {
            return cte_fail["P031", n, "This field's type does not resolve yet"];
        };
        expr v                    = fe_alloc[sizeof[type_value] as i64];
        set as_type_value[v].kind = CV_TYPE;
        set as_type_value[v].ty   = t;
        set as_type_value[v].node = node;
        set G_cte_v               = v;
        return 1;
    };
    if[fs == 0] {
        return cte_fail["P031", n, "This field has no layout yet"];
    };
    if[range_is[fname, flen, "size"] == 1] {
        set G_cte_v = bi_from[ty_size[ty_h[as_sym[fs].ty]]];
        return 1;
    };
    set G_cte_v = bi_from[as_sym[fs].id];
    return 1;
}

// @decls[]: the module's functions and stores, each as code referring to
// it (as many as the type counted when the call was checked)
export func cte_decls[n: i64] return[i64] {
    expr cnt    = as_ty[node_ty[n]].b;
    expr av     = cv_agg[node_ty[n], cnt];
    mut i: i64  = 0;
    mut it: i64 = node_a[sema_module_prog[gen_target_module[]]];
    limit[it != 0 && i < cnt] {
        if[ev_decl_counts[it] == 1] {
            cv_set_item[av, i, cv_code[it, CODE_INPLACE]];
            set i += 1;
        };
        set it = node_next[it];
    };
    limit[i < cnt][i += 1] {
        cv_set_item[av, i, cv_code[0, CODE_DECLS]];
    };
    set G_cte_v = av;
    return 1;
}

// ── parser cursors (book 22.17.1) ───────────────────────────────────────

/*
 * a cursor over a procedural form's tokens (N_OPAQUE o: the word, then
 * its extent): [CV_CODE, o, 6, tokens, count, position]. The tokens are
 * a copy ending in T_EOF, so the real parser never reads past the form;
 * the position starts after the word
 */
export func cv_parser[o: i64] return[i64] {
    expr toks  = node_toks[o];
    expr i0    = node_toki[o];
    expr i1    = node_tokn[o];
    expr cnt   = i1 -% i0;
    expr out   = fe_alloc[(cnt +% 1) *% TOK_SIZE];
    mut i: i64 = 0;
    limit[i < cnt][i +%= 1] {
        tok_copy[out +% i *% TOK_SIZE, toks +% (i0 +% i) *% TOK_SIZE];
    };
    tok_copy[out +% cnt *% TOK_SIZE, toks +% i1 *% TOK_SIZE];
    set as_tok[out +% cnt *% TOK_SIZE].kind = T_EOF as i16;
    expr v                                  = fe_alloc[sizeof[code_value] as i64];
    set as_code_value[v].kind               = CV_CODE;
    set as_code_value[v].node               = o;
    set as_code_value[v].category           = 6;
    set as_code_value[v].aux                = out;
    set as_code_value[v].count              = cnt;
    set as_code_value[v].cursor             = 0;
    return v;
}

mut G_pc_toks: i64 = 0; // the parser's place, kept while a cursor drives it
mut G_pc_ntok: i64 = 0;
mut G_pc_pos: i64  = 0;
mut G_pc_src: i64  = 0;
mut G_pc_err: i64  = 0;
mut G_pc_attr: i64 = 0;

// point the real parser at cursor c
func pc_enter[c: i64, o: i64] {
    set G_pc_toks = gget_G_toks[];
    set G_pc_ntok = gget_G_ntoks[];
    set G_pc_pos  = gget_G_pos[];
    set G_pc_src  = gget_G_psrc[];
    set G_pc_err  = gget_G_last_err[];
    set G_pc_attr = gget_G_attr_flags[];
    cur_load[as_code_value[c].aux, as_code_value[c].count +% 1, as_code_value[c].cursor];
    gset_G_psrc[node_src[o]];
    gset_G_last_err[0 -% 1];
    gset_G_attr_flags[0];
}

// the cursor keeps where the parser stopped; the parser goes back
func pc_leave[c: i64] {
    set as_code_value[c].cursor = gget_G_pos[];
    cur_load[G_pc_toks, G_pc_ntok, G_pc_pos];
    gset_G_psrc[G_pc_src];
    gset_G_last_err[G_pc_err];
    gset_G_attr_flags[G_pc_attr];
}

// the str argument of a cursor method, as (p, n) in G_pc_sp / G_pc_sn
mut G_pc_sp: i64 = 0;
mut G_pc_sn: i64 = 0;

func pc_str_arg[n: i64] return[i64] {
    expr a = apply_args[n];
    if[a == 0 || cte_expr[a] == 0 || cv_kind[G_cte_v] != CV_STR] {
        return cte_fail["P037", n, "This parser method takes the token's text, a str"];
    };
    set G_pc_sp = as_str_value[G_cte_v].data;
    set G_pc_sn = as_str_value[G_cte_v].len;
    return 1;
}

// does the current token spell (p, n)?
func pc_at[p: i64, n: i64] return[i64] {
    expr t = cur_tok[];
    if[cur_kind[] == T_EOF] {
        return 0;
    };
    return mem_eq[tok_txt[t], as_tok[t].len, cstr_at[p], n];
}

// P037 at the current token of the form
func pc_mismatch[o: i64, what_text: cstr, wl: i64] return[i64] {
    expr what = cstr_addr[what_text];
    expr t    = cur_tok[];
    expr b    = buf_new[96];
    buf_cstr[b, "The '"];
    buf_mem[b, node_a[o], node_b[o]];
    buf_cstr[b, "' form expects "];
    buf_mem[b, what, wl];
    buf_cstr[b, " here"];
    zork_ref["22.17"];
    zork_report[PH_PARSE, "P037", cstr_at[buf_cstr_copy[b]], node_src[o], tok_pos[t]];
    set G_cte_failed = 1;
    return 0;
}

// c.ident[] / .expr[] / .block[] / .type[] / .stmt[] / .expect["t"] /
// .expect_word["w"] / .at["t"] / .at_id[W_W] / .done[]
export func cte_parser_method[n: i64, c: i64] return[i64] {
    expr mb       = apply_callee[n];
    expr mp       = member_name[mb];
    expr ml       = member_name_len[mb];
    expr o        = as_code_value[c].node;
    mut sarg: i64 = 0;
    if[range_is[mp, ml, "expect"] == 1 || range_is[mp, ml, "expect_word"] == 1 || range_is[mp, ml, "at"] == 1 || range_is[mp, ml, "at_word"] == 1] {
        if[pc_str_arg[n] == 0] {
            return 0;
        };
        set sarg = 1;
    };
    expr before = zork_error_count[];
    pc_enter[c, o];
    mut ok: i64 = 1;
    if[range_is[mp, ml, "done"] == 1] {
        cte_bool[cur_kind[] == T_EOF];
    } elif[sarg == 1 && (range_is[mp, ml, "at"] == 1 || range_is[mp, ml, "at_word"] == 1)] {
        cte_bool[pc_at[G_pc_sp, G_pc_sn] == 1];
    } elif[sarg == 1] {
        if[pc_at[G_pc_sp, G_pc_sn] == 0] {
            expr q = buf_new[32];
            buf_byte[q, 39];
            buf_mem[q, G_pc_sp, G_pc_sn];
            buf_byte[q, 39];
            set ok = pc_mismatch[o, cstr_at[buf_cstr_copy[q]], buf_len[q]];
        } else {
            advance[];
            set G_cte_v = bi_from[0];
        };
    } elif[range_is[mp, ml, "ident"] == 1] {
        if[cur_kind[] != T_IDENT] {
            set ok = pc_mismatch[o, "a name", 6];
        } else {
            set G_cte_v = cv_code[node_text[N_IDENT, advance[]], 1];
        };
    } elif[range_is[mp, ml, "block"] == 1] {
        if[cur_kind[] != T_LBRACE] {
            set ok = pc_mismatch[o, "a block { ... }", 15];
        } else {
            set G_cte_v = cv_code[parse_block[], CODE_STMTS];
        };
    } elif[range_is[mp, ml, "type"] == 1] {
        set G_cte_v = cv_code[parse_type[0], CODE_EXPR];
    } elif[range_is[mp, ml, "stmt"] == 1] {
        set G_cte_v = cv_code[parse_stmt[], CODE_STMTS];
    } else {
        set G_cte_v = cv_code[parse_expr[0], CODE_EXPR];
    };
    pc_leave[c];
    if[ok == 1 && zork_error_count[] != before] {
        // the real parser reported it, at the form's own token
        set G_cte_failed = 1;
        return 0;
    };
    return ok;
}

// after a procedural form's parse function: every token read? (P037)
export func cte_parser_finished[c: i64] return[i64] {
    if[as_code_value[c].cursor >= as_code_value[c].count] {
        return 1;
    };
    expr o = as_code_value[c].node;
    pc_enter[c, o];
    pc_mismatch[o, "nothing more (its parse function stopped)", 41];
    pc_leave[c];
    return 0;
}

// ── type values (book 22.15.6) ──────────────────────────────────────────

// a type node naming type t, like node n: its name for a named type
func type_name_node[t: i64, like: i64] return[i64] {
    @unsafe {
        expr id                             = node_clone[like];
        set deref[bitcast[id, rawptr], i64] = N_IDENT;
        expr tn: cstr                       = cstr_at[as_ty[t].name];
        node_set_a[id, tn];
        node_set_b[id, cstr_at[cstr_len[tn]]];
        node_set_c[id, 0];
        node_set_d[id, 0];
        node_set_e[id, 0];
        node_set_f[id, 0];
        node_set_next[id, 0];
        node_set_ty[id, 0];
        return id;
    };
}

/*
 * a type as a value: a name was resolved when checked; a constructed type
 * is resolved now, a copy of it with the generator's values in place of
 * its names (so int[signed=0, width=w] takes w's value)
 */
export func cte_type_value[n: i64] return[i64] {
    mut t: i64    = node_d[n];
    mut node: i64 = 0;
    if[t != 0] {
        set node = type_name_node[t, n];
    } else {
        expr sub = cte_frame_sub[];
        set node = quote_clone[n, sub, G_cte_nsub, G_cte_prov];
        set t    = resolve_type[node];
        if[t == 0 || as_ty[t].kind == TY_ERROR] {
            set G_cte_failed = 1;
            return 0;
        };
    };
    expr v                    = fe_alloc[sizeof[type_value] as i64];
    set as_type_value[v].kind = CV_TYPE;
    set as_type_value[v].ty   = t;
    set as_type_value[v].node = node;
    set G_cte_v               = v;
    return 1;
}

// T for the union ?T (T | null), else 0
func optional_inner[t: i64] return[i64] {
    expr a = as_ty[t].a;
    if[a == 0] {
        return 0;
    };
    expr b = as_variant[a].next;
    if[b == 0 || as_variant[b].next != 0] {
        return 0;
    };
    expr x = as_variant[a].payload;
    expr y = as_variant[b].payload;
    if[x != 0 && as_ty[x].kind == TY_NULL] {
        return y;
    };
    if[y != 0 && as_ty[y].kind == TY_NULL] {
        return x;
    };
    return 0;
}

// t.name / .kind / .family / .size / .align / .bits / .signed, and for an
// array, slice or pointer .elem (a generic store: its first argument), and
// an array's .len
export func cte_type_field[n: i64] return[i64] {
    @unsafe {
        if[cte_expr[member_object[n]] == 0] {
            return 0;
        };
        expr t  = as_type_value[G_cte_v].ty;
        expr fp = member_name[n];
        expr fl = member_name_len[n];
        expr tk = deref[bitcast[t, rawptr], i64];
        if[range_is[fp, fl, "name"] == 1] {
            expr tn: cstr = cstr_at[as_ty[t].name];
            set G_cte_v   = cv_str[tn, cstr_len[tn]];
            return 1;
        };
        if[range_is[fp, fl, "kind"] == 1] {
            expr kn: cstr = cstr_at[type_kind_name[t]];
            set G_cte_v   = cv_str[kn, cstr_len[kn]];
            return 1;
        };
        if[range_is[fp, fl, "family"] == 1] {
            expr fam      = meta_family_of[t];
            mut fn0: cstr = "none";
            if[fam != 0] {
                set fn0 = cstr_at[meta_name[fam]];
            };
            set G_cte_v = cv_str[fn0, cstr_len[fn0]];
            return 1;
        };
        if[range_is[fp, fl, "size"] == 1] {
            set G_cte_v = bi_from[ty_size[t]];
            return 1;
        };
        if[range_is[fp, fl, "align"] == 1] {
            set G_cte_v = bi_from[ty_align[t]];
            return 1;
        };
        if[range_is[fp, fl, "len"] == 1] {
            if[tk != TY_ARRAY] {
                return cte_fail["S062", n, "Only an array type has a .len"];
            };
            set G_cte_v = bi_from[as_ty[t].b];
            return 1;
        };
        if[range_is[fp, fl, "elem"] == 1] {
            mut e: i64 = 0;
            if[tk == TY_ARRAY || tk == TY_SLICE || tk == TY_PTR] {
                set e = as_ty[t].a;
            } elif[tk == TY_STORE] {
                set e = inst_store_arg[t];
            } elif[tk == TY_UNION && as_ty[t].c == 0] {
                set e = optional_inner[t];
            };
            if[e == 0] {
                return cte_fail["S062", n, "This type has no element type"];
            };
            expr v                    = fe_alloc[sizeof[type_value] as i64];
            set as_type_value[v].kind = CV_TYPE;
            set as_type_value[v].ty   = e;
            set as_type_value[v].node = type_name_node[e, n];
            set G_cte_v               = v;
            return 1;
        };
        if[range_is[fp, fl, "bits"] == 1] {
            if[tk == TY_INT] {
                set G_cte_v = bi_from[as_ty[t].a];
            } else {
                set G_cte_v = bi_from[ty_size[t] *% 8];
            };
            return 1;
        };
        return cte_bool[tk == TY_INT && as_ty[t].b != 0];
    };
}

// the text of a name argument: a str, or a name's code -> (G_cte_np, G_cte_nn)
mut G_cte_np: i64 = 0;
mut G_cte_nn: i64 = 0;

func cte_name_arg[a: i64, at: i64] return[i64] {
    if[cte_expr[a] == 0] {
        return 0;
    };
    if[cv_kind[G_cte_v] == CV_STR] {
        set G_cte_np = as_str_value[G_cte_v].data;
        set G_cte_nn = as_str_value[G_cte_v].len;
        return 1;
    };
    expr c = cv_code_node[G_cte_v];
    if[c != 0 && node_kind[c] == N_IDENT] {
        set G_cte_np = node_a[c];
        set G_cte_nn = node_b[c];
        return 1;
    };
    return cte_fail["S062", at, "A name here is a str or a name's code"];
}

// the type node a type argument gives: a type value's node, or code
func cte_type_arg[a: i64, at: i64] return[i64] {
    if[cte_expr[a] == 0] {
        return 0;
    };
    if[cv_kind[G_cte_v] == CV_TYPE] {
        return quote_clone[as_type_value[G_cte_v].node, 0, 0, 0];
    };
    expr c = cv_code_node[G_cte_v];
    if[c == 0] {
        return cte_fail["S062", at, "A type here is a type value or a type's code"];
    };
    return quote_clone[c, 0, 0, 0];
}

// @field[name, T]: code that is one store field (category 7)
export func cte_field_code[n: i64] return[i64] {
    expr a = apply_args[n];
    if[cte_name_arg[a, n] == 0] {
        return 0;
    };
    expr np: cstr = cstr_at[G_cte_np];
    expr nn: cstr = cstr_at[G_cte_nn];
    expr tn       = cte_type_arg[node_next[a], n];
    if[tn == 0] {
        return 0;
    };
    expr f = mk_node[N_FIELD, n];
    node_set_a[f, np];
    node_set_b[f, nn];
    node_set_c[f, tn];
    node_set_flags[f, F_MUT];
    if[G_cte_prov != 0] {
        ctx_stamp[f, G_cte_prov];
    };
    set G_cte_v = cv_code[f, CODE_FIELD];
    return 1;
}

/*
 * make_store[name, fields] / make_enum[name, names] in a generator (book
 * 22.15.6): a store declaration as code. Fields are @field code joined
 * with ++; names are an array of str or of names' code
 */
export func cte_make[n: i64] return[i64] {
    @unsafe {
        expr a = apply_args[n];
        if[cte_name_arg[a, n] == 0] {
            return 0;
        };
        expr st = mk_node[N_STORE, n];
        node_set_a[st, cstr_at[G_cte_np]];
        node_set_b[st, cstr_at[G_cte_nn]];
        if[G_cte_prov != 0] {
            ctx_stamp[st, G_cte_prov];
        };
        if[cte_expr[node_next[a]] == 0] {
            return 0;
        };
        expr mv = G_cte_v;
        if[range_is[node_a[apply_callee[n]], node_b[apply_callee[n]], "@make_store"] == 1] {
            if[cv_code_cat[mv] != CODE_FIELD && cv_code_node[mv] != 0] {
                return cte_fail["S062", n, "@make_store takes fields: @field[name, T] joined with ++"];
            };
            node_set_c[st, quote_clone_list[cv_code_node[mv], 0, 0, 0]];
        } else {
            if[cv_kind[mv] != CV_AGG || cte_is_seq[mv] == 0] {
                return cte_fail["S062", n, "@make_enum takes an array or list of variant names"];
            };
            expr head  = fe_alloc[8];
            expr cnt   = as_agg_value[mv].count;
            mut i: i64 = 0;
            limit[i < cnt][i +%= 1] {
                expr ev     = cv_item[mv, i];
                mut vp: i64 = 0;
                mut vn: i64 = 0;
                if[cv_kind[ev] == CV_STR] {
                    set vp = as_str_value[ev].data;
                    set vn = as_str_value[ev].len;
                } elif[cv_code_node[ev] != 0 && node_kind[cv_code_node[ev]] == N_IDENT] {
                    set vp = node_a[cv_code_node[ev]];
                    set vn = node_b[cv_code_node[ev]];
                };
                if[vp == 0] {
                    return cte_fail["S062", n, "@make_enum variants are names: str or names' code"];
                };
                expr vv = mk_node[N_VARIANT, n];
                node_set_a[vv, cstr_at[vp]];
                node_set_b[vv, cstr_at[vn]];
                list_append[head, vv];
            };
            node_set_c[st, deref[bitcast[head, rawptr], i64]];
        };
        set G_cte_v = cv_code[st, CODE_DECLS];
        return 1;
    };
}

/*
 * the evaluator's state, kept while sema starts another evaluation inside
 * a running one (a generator resolving int[width = w] asks for w's value
 * through cte_eval_now): the new evaluation gets a fresh frame above the
 * running one's, and everything but its result is put back after
 */
export func cte_save[] return[i64] {
    if[G_cte_env == 0] {
        fe_perm_begin[];
        set G_cte_env = fe_alloc[CTE_ENV_CAP *% sizeof[env_entry] as i64];
        fe_perm_end[];
        set G_cte_envcap = CTE_ENV_CAP;
    };
    expr r                        = fe_alloc[sizeof[cte_state] as i64];
    set as_cte_state[r].n         = G_cte_n;
    set as_cte_state[r].frame     = G_cte_base;
    set as_cte_state[r].depth     = G_cte_depth;
    set as_cte_state[r].module    = G_cte_mod;
    set as_cte_state[r].failed    = G_cte_failed;
    set as_cte_state[r].sig       = G_cte_sig;
    set as_cte_state[r].mut_count = G_cte_mut;
    set as_cte_state[r].quiet     = G_cte_quiet;
    set as_cte_state[r].rtcode    = G_cte_rtcode;
    set as_cte_state[r].ret       = G_cte_ret;
    set as_cte_state[r].site      = G_cte_site;
    set as_cte_state[r].gen       = G_cte_gen;
    set as_cte_state[r].prov      = G_cte_prov;
    // a fresh frame on top: the running one's bindings are kept
    set G_cte_base   = G_cte_n;
    set G_cte_failed = 0;
    set G_cte_gen    = 0;
    return r;
}

export func cte_restore[r: i64] {
    set G_cte_n      = as_cte_state[r].n;
    set G_cte_base   = as_cte_state[r].frame;
    set G_cte_depth  = as_cte_state[r].depth;
    set G_cte_mod    = as_cte_state[r].module;
    set G_cte_seen   = fe_alloc_total[];
    set G_cte_failed = as_cte_state[r].failed;
    set G_cte_sig    = as_cte_state[r].sig;
    set G_cte_mut    = as_cte_state[r].mut_count;
    set G_cte_quiet  = as_cte_state[r].quiet;
    set G_cte_rtcode = as_cte_state[r].rtcode;
    set G_cte_ret    = as_cte_state[r].ret;
    set G_cte_site   = as_cte_state[r].site;
    set G_cte_gen    = as_cte_state[r].gen;
    set G_cte_prov   = as_cte_state[r].prov;
}

// @compileLog[...] reached by the evaluation (book 22.10): each argument's
// value, a str as its text, a type by name
func cte_compile_log[n: i64] return[i64] {
    @unsafe {
        expr b     = buf_new[64];
        mut a: i64 = node_b[n];
        limit[a != 0][a = node_next[a]] {
            if[cte_expr[a] == 0] {
                return 0;
            };
            expr v = G_cte_v;
            expr k = cv_kind[v];
            if[k == CV_STR] {
                buf_mem[b, deref[bitcast[v +% 8, rawptr], i64], deref[bitcast[v +% 16, rawptr], i64]];
            } elif[k == CV_TYPE] {
                buf_cstr[b, cstr_at[as_ty[deref[bitcast[v +% 8, rawptr], i64]].name]];
            } elif[k == CV_FLOAT] {
                expr ft: cstr = cstr_at[float_text[deref[bitcast[v +% 8, rawptr], i64]]];
                if[ft != null] {
                    buf_cstr[b, ft];
                };
            } elif[k == CV_CODE] {
                buf_cstr[b, "<code>"];
            } elif[k == 0] {
                buf_cstr[b, bi_text[v]];
            } else {
                buf_cstr[b, "<value>"];
            };
            if[node_next[a] != 0] {
                buf_byte[b, 32];
            };
        };
        err_cstr["[Zork][CompileLog] "];
        err_mem[buf_data[b], buf_len[b]];
        err_cstr["\n"];
        set G_cte_v = bi_from[0];
        return 1;
    };
}
