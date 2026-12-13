/*
 * features/comptime/context — @ctx[]: the toolchain context, asked from
 * compile-time code (book 22.5).
 *
 *   comptime {
 *       if[@ctx[].ptr_bytes == 4] { ... }          // 32-bit target
 *   };
 *   const TARGET = @ctx[].target;                  // "amd64" "arm64" "rv64" "arm32"
 *
 * Each field folds to a constant where it is checked, answered by the same
 * queries every phase of the compiler uses (infrastructure/context); nothing
 * is left for run time and nothing is copied out of the compiler.
 *
 *   target ptr_bytes is_32bit opt debug freestanding no_runtime
 *   where         the construct being checked ("the function 'f'"), or ""
 *   injected      whether this expression was injected by a generator
 *   injected_by   who injected it and where ("generator 'g' at a.sig:3:5 ..."), or ""
 *
 * Some answers come from parts of the toolchain that have not run yet
 * (context/ask): the backend (gprs fprs csel), the codegen (symbol: the
 * symbol the function being checked will have), and the C compiler
 * (c_int_bytes c_long_bytes c_ptr_bytes c_char_signed).
 */

use[
    CTX_NO_ANSWER,
    PH_SEMANTIC,
    Q_BACKEND_CSEL,
    Q_BACKEND_FPRS,
    Q_BACKEND_GPRS,
    Q_C_CHAR_SIGNED,
    Q_C_INT_BYTES,
    Q_C_LONG_BYTES,
    Q_C_PTR_BYTES,
    Q_LINK_IMAGE_BYTES,
    Q_LOWER_SYMBOL,
    from defs
];
use[N_BOOL from syntax];
use[buf_byte, buf_cstr_copy, buf_int, buf_new, cstr_at, cstr_len, range_is from rt];
use[node_set_a, node_set_b, node_set_c, node_set_ty, node_symbol from node];
use[as_sym, sym_some from records];
use[ty_error from sigma::compiler::infrastructure::types::database];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[
    ctx_debug,
    ctx_freestanding,
    ctx_is_32bit,
    ctx_no_runtime,
    ctx_opt_level,
    ctx_ptr_bytes,
    ctx_target_name,
    from sigma::compiler::infrastructure::context::ctx
];
use[ctx_construct from sigma::compiler::infrastructure::context::scope];
use[ctx_node_provenance, ctx_provenance_text from sigma::compiler::infrastructure::context::inject];
use[ctx_ask from sigma::compiler::infrastructure::context::ask];
use[make_str_lit from sigma::compiler::features::comptime::check];
use[check_expr, fold_int_text, set_ty from sigma::compiler::core::hooks];
use[gget_G_fn from sigma::compiler::core::hooks];
use[fe_note_nocache from sigma::compiler::driver::toml];

func fold_bool[n: i64, v: i64] return[i64] {
    @unsafe {
        set deref[bitcast[n, rawptr], i64] = N_BOOL;
        node_set_a[n, cstr_at[v]];
        node_set_b[n, cstr_at[0]];
        node_set_c[n, 0];
        node_set_ty[n, 0];
        return check_expr[n, 0];
    };
}

func fold_int[n: i64, v: i64] return[i64] {
    expr b = buf_new[24];
    buf_int[b, v];
    fold_int_text[n, cstr_at[buf_cstr_copy[b]], 0];
    return check_expr[n, 0];
}

func fold_str[n: i64, s: i64] return[i64] {
    mut t: cstr = cstr_at[s];
    if[t == null] {
        set t = "";
    };
    make_str_lit[n, t, cstr_len[t]];
    return check_expr[n, 0];
}

// the question a field asks another part of the toolchain, or 0
func ask_field[name: i64, nlen: i64] return[i64] {
    if[range_is[name, nlen, "gprs"] == 1] { return Q_BACKEND_GPRS; };
    if[range_is[name, nlen, "fprs"] == 1] { return Q_BACKEND_FPRS; };
    if[range_is[name, nlen, "csel"] == 1] { return Q_BACKEND_CSEL; };
    if[range_is[name, nlen, "c_int_bytes"] == 1] { return Q_C_INT_BYTES; };
    if[range_is[name, nlen, "c_long_bytes"] == 1] { return Q_C_LONG_BYTES; };
    if[range_is[name, nlen, "c_ptr_bytes"] == 1] { return Q_C_PTR_BYTES; };
    if[range_is[name, nlen, "c_char_signed"] == 1] { return Q_C_CHAR_SIGNED; };
    if[range_is[name, nlen, "link_image_bytes"] == 1] { return Q_LINK_IMAGE_BYTES; };
    return 0;
}

// @ctx[].<name> at member node n
export func check_ctx_query[n: i64, name: i64, nlen: i64] return[i64] {
    if[range_is[name, nlen, "target"] == 1] {
        return fold_str[n, ctx_target_name[]];
    };
    if[range_is[name, nlen, "ptr_bytes"] == 1] {
        return fold_int[n, ctx_ptr_bytes[]];
    };
    if[range_is[name, nlen, "is_32bit"] == 1] {
        return fold_bool[n, ctx_is_32bit[]];
    };
    if[range_is[name, nlen, "opt"] == 1] {
        expr o = ctx_opt_level[];
        expr b = buf_new[4];
        if[o != 0] {
            buf_byte[b, o];
        };
        return fold_str[n, buf_cstr_copy[b]];
    };
    if[range_is[name, nlen, "debug"] == 1] {
        return fold_bool[n, ctx_debug[]];
    };
    if[range_is[name, nlen, "freestanding"] == 1] {
        return fold_bool[n, ctx_freestanding[]];
    };
    if[range_is[name, nlen, "no_runtime"] == 1] {
        return fold_bool[n, ctx_no_runtime[]];
    };
    expr asked = ask_field[name, nlen];
    if[asked != 0] {
        if[asked == Q_LINK_IMAGE_BYTES] {
            // the answer comes from the last link, which the module
            // cache does not see: a module that asks is always compiled
            fe_note_nocache[];
        };
        expr v = ctx_ask[asked, 0, 0, 0];
        if[v == CTX_NO_ANSWER && asked == Q_LINK_IMAGE_BYTES] {
            return fold_int[n, 0]; // no previous link of this output yet
        };
        if[v == CTX_NO_ANSWER] {
            sem_err[
                "D051",
                n,
                msg_name["@ctx[].", name, nlen, ": the tool that answers it could not be asked"],
            ];
            return set_ty[n, ty_error[]];
        };
        if[asked == Q_BACKEND_CSEL || asked == Q_C_CHAR_SIGNED] {
            return fold_bool[n, v];
        };
        return fold_int[n, v];
    };
    if[range_is[name, nlen, "symbol"] == 1] {
        expr fn = gget_G_fn[];
        if[fn == 0 || !sym_some[node_symbol[fn]]] {
            return fold_str[n, 0];
        };
        expr owner = node_symbol[fn].owner;
        return fold_str[n, ctx_ask[Q_LOWER_SYMBOL, fn, owner, 0]];
    };
    if[range_is[name, nlen, "where"] == 1] {
        return fold_str[n, ctx_construct[PH_SEMANTIC]];
    };
    if[range_is[name, nlen, "injected"] == 1] {
        mut v: i64 = 0;
        if[ctx_node_provenance[n] != 0] {
            set v = 1;
        };
        return fold_bool[n, v];
    };
    if[range_is[name, nlen, "injected_by"] == 1] {
        expr r = ctx_node_provenance[n];
        if[r == 0] {
            return fold_str[n, 0];
        };
        // the text without its leading "injected by "
        return fold_str[n, ctx_provenance_text[r] +% 12];
    };
    sem_err[
        "C029",
        n,
        msg_name[
            "@ctx[] has target, ptr_bytes, is_32bit, opt, debug, freestanding, no_runtime, where, injected, injected_by, symbol, gprs, fprs, csel, c_int_bytes, c_long_bytes, c_ptr_bytes, c_char_signed and link_image_bytes, not '",
            name,
            nlen,
            "'",
        ],
    ];
    return set_ty[n, ty_error[]];
}
