// infrastructure/sema/report — semantic diagnostics (book Appendix A): sem_err and
// the message builders every feature checker uses. sem_err reports through Zork
// (sigma/zork) in the semantic phase, whatever the code's domain letter.

use[PH_SEMANTIC, PH_WARNING, TY_ERROR, TY_VOID from defs];
use[N_IDENT from syntax];
use[
    buf_cstr,
    buf_cstr_copy,
    buf_int,
    buf_mem,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    fe_alloc,
    range_is,
    from rt
];
use[node_binding, node_e, node_kind, node_pos, node_src from node];
use[as_sym, as_ty, sym_some, ty_h from records];
use[
    ctx_diag_because,
    ctx_diag_clear,
    ctx_diag_note,
    ctx_diag_symbol,
    ctx_diag_where,
    zork_actual,
    zork_because,
    zork_expected,
    zork_note,
    zork_origin,
    zork_symbol,
    zork_where,
    from sigma::zork::context
];
use[zork_source_line from sigma::zork::render];
use[zork_report from sigma::zork::zork];
use[ty_name from sigma::compiler::infrastructure::types::database];
use[ctx_construct from sigma::compiler::infrastructure::context::scope];
use[ctx_node_provenance, ctx_provenance_text from sigma::compiler::infrastructure::context::inject];
use[zork_lang_decl_row from sigma::compiler::core::hooks];
use[ident_name, ident_name_len from sigma::compiler::features::expressions::ast];

/*
 * ── sema context for Zork (book 23.12) ─────────────────────────────────
 * Checkers enter the construct they are checking on the shared construct
 * stack (infrastructure/context/scope, phase PH_SEMANTIC). sem_err turns the
 * innermost part and its anchor into Zork's `where` ("the condition of an if
 * in the function 'f'").
 */

// sem_types/sem_actual saw a TY_ERROR operand: the next sem_err is a
// consequence of an earlier report and says nothing new
mut G_sem_poisoned: i64 = 0;

// a binding's type came from an annotation or initializer: say so when the
// report is at a use of that binding
func because_from_symbol[n: i64] {
    if[n == 0 || node_kind[n] != N_IDENT || cstr_addr[ctx_diag_because[]] != 0] {
        return;
    };
    expr s = node_binding[n];
    if[!sym_some[s]] {
        return;
    };
    expr b = s.because;
    if[b == 0 || node_pos[b] == 0] {
        return;
    };
    expr line       = node_pos[b] >> 24;
    expr text: cstr = cstr_at[zork_source_line[node_src[b], line]];
    expr m          = buf_new[192];
    buf_mem[m, ident_name[n], ident_name_len[n]];
    buf_cstr[m, " is "];
    buf_cstr[m, ty_name[ty_h[s.ty]]];
    buf_cstr[m, " because of line "];
    buf_int[m, line];
    if[text != null] {
        buf_cstr[m, ": "];
        buf_cstr[m, text];
    };
    zork_because[buf_cstr_copy[m]];
}

// the fields a reporter left empty: where (the construct being checked)
// and symbol (the name, when the error is at an identifier)
func ctx_fill_sema[n: i64] {
    if[ctx_diag_where[] == 0] {
        expr w = ctx_construct[PH_SEMANTIC];
        if[w != 0] {
            zork_where[w];
        };
    };
    if[n != 0 && ctx_diag_symbol[] == 0 && node_kind[n] == N_IDENT] {
        zork_symbol[cstr_at[ident_name[n]], ident_name_len[n]];
    };
    because_from_symbol[n];
    // an injected node: say who put it there (infrastructure/context/inject)
    if[cstr_addr[ctx_diag_note[]] == 0] {
        expr prov = ctx_node_provenance[n];
        if[prov != 0] {
            zork_note[cstr_at[ctx_provenance_text[prov]]];
        };
    };
}

// what was reported since sem_once_begin, as [node, code, next] cells: an
// analysis that walks a body again says a thing about a node once
mut G_sem_once: i64     = 0;
mut G_sem_once_on: bool = false;

export func sem_once_begin[] {
    set G_sem_once    = 0;
    set G_sem_once_on = true;
}

export func sem_once_end[] {
    set G_sem_once_on = false;
}

// was code reported at n already? Remembers it when not.
func said_before[code: cstr, n: i64] return[bool] {
    if[!G_sem_once_on] {
        return false;
    };
    @unsafe {
        mut c: i64 = G_sem_once;
        limit[c != 0] {
            if[deref[bitcast[c, rawptr], i64] == n && cstr_eq[deref[bitcast[c +% 8, rawptr], i64], code] == 1] {
                return true;
            };
            set c = deref[bitcast[c +% 16, rawptr], i64];
        };
        expr cell                                   = fe_alloc[24];
        set deref[bitcast[cell, rawptr], i64]       = n;
        set deref[bitcast[cell +% 8, rawptr], i64]  = cstr_addr[code];
        set deref[bitcast[cell +% 16, rawptr], i64] = G_sem_once;
        set G_sem_once                              = cell;
    };
    return false;
}

// a warning at node n, with the same context as an error (book 23.12)
export func sem_warn[code_text: cstr, n: i64, msg_text: cstr] {
    expr msg: cstr     = msg_text;
    set G_sem_poisoned = 0;
    if[said_before[code_text, n]] {
        ctx_diag_clear[];
        return;
    };
    ctx_fill_sema[n];
    mut pos: i64 = 0;
    mut src: i64 = 0;
    if[n != 0] {
        set pos = node_pos[n];
        set src = node_src[n];
    };
    zork_report[PH_WARNING, code_text, msg, src, pos];
}

func sem_err_report[code: i64, n: i64, msg: i64] {
    ctx_fill_sema[n];
    mut pos: i64 = 0;
    mut src: i64 = 0;
    if[n != 0] {
        set pos = node_pos[n];
        set src = node_src[n];
    };
    // the checker reports in the semantic phase, whatever its code letter
    zork_origin[PH_SEMANTIC];
    // what the named declaration is, in English (features/zork/check)
    zork_lang_decl_row[code];
    zork_report[PH_SEMANTIC, cstr_at[code], cstr_at[msg], src, pos];
}

export func sem_err[code_text: cstr, n: i64, msg_text: cstr] {
    expr msg           = cstr_addr[msg_text];
    expr code          = cstr_addr[code_text];
    mut poisoned       = G_sem_poisoned;
    set G_sem_poisoned = 0;
    if[poisoned != 0 || said_before[code_text, n]] {
        ctx_diag_clear[];
        return;
    };
    sem_err_report[code, n, msg];
}

// the opt-out for the few reports that must fire even when an operand is
// already an error (for example, a rule about the erroneous form itself)
export func sem_err_any[code: i64, n: i64, msg: i64] {
    set G_sem_poisoned = 0;
    sem_err_report[code, n, msg];
}

// "<a><name><b>" with name a byte range
export func msg_name[a_text: cstr, name: i64, nlen: i64, b_text: cstr] return[cstr] {
    expr m = buf_new[96];
    buf_cstr[m, a_text];
    buf_mem[m, name, nlen];
    buf_cstr[m, b_text];
    return cstr_at[buf_cstr_copy[m]];
}

// "<a><type1><b><type2><c>"
export func msg_types[a_text: cstr, t1: i64, b_text: cstr, t2: i64, c_text: cstr] return[cstr] {
    expr c = cstr_addr[c_text];
    expr m = buf_new[96];
    buf_cstr[m, a_text];
    buf_cstr[m, ty_name[t1]];
    buf_cstr[m, b_text];
    // single-type messages pass ("", void) as the second part
    if[as_ty[t2].kind != TY_VOID || byte_of[c] != 0] {
        buf_cstr[m, ty_name[t2]];
    };
    buf_cstr[m, c_text];
    return cstr_at[buf_cstr_copy[m]];
}

// the name of an identifier node (address and length), or 0 and 0 for any
// other node: str_of[ident_text[n], ident_text_len[n]] is what to match on
export func ident_text[n: i64] return[i64] {
    if[n == 0 || node_kind[n] != N_IDENT] {
        return 0;
    };
    return ident_name[n];
}

export func ident_text_len[n: i64] return[i64] {
    if[n == 0 || node_kind[n] != N_IDENT] {
        return 0;
    };
    return ident_name_len[n];
}

export func node_name_is[n: i64, s_text: cstr] return[i64] {
    if[n == 0] {
        return 0;
    };
    if[node_kind[n] != N_IDENT] {
        return 0;
    };
    return range_is[ident_name[n], ident_name_len[n], s_text];
}

// an operand that is already poison (an earlier report produced it)
func sem_poison[t: i64] return[i64] {
    if[as_ty[t].kind == TY_ERROR] {
        return 1;
    };
    return 0;
}

// the expected and actual types of the next diagnostic, for Zork's explanation
export func sem_types[expected: i64, actual: i64] {
    if[sem_poison[expected] == 1 || sem_poison[actual] == 1] {
        set G_sem_poisoned = 1;
    } else {
        set G_sem_poisoned = 0;
    };
    zork_expected[ty_name[expected]];
    zork_actual[ty_name[actual]];
}

// only the type that was found (the message says what was needed)
export func sem_actual[actual: i64] {
    if[sem_poison[actual] == 1] {
        set G_sem_poisoned = 1;
    } else {
        set G_sem_poisoned = 0;
    };
    zork_actual[ty_name[actual]];
}
