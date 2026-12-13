/*
 * features/io/library — the compiler's small adapter to the IO library.
 *
 * The IO intrinsic is recognized by the module's real exports, but its
 * diagnostics are sourced from #zork metadata on the library declaration.
 */

use[N_APPLY, N_ATTR, N_IDENT, N_STR from syntax];
use[buf_byte, buf_cstr, buf_cstr_copy, buf_mem, buf_new, cstr_addr, cstr_at, cstr_eq, cstr_len, range_is from rt];
use[node_a, node_b, node_c, node_con, node_kind, node_next from node];
use[as_sym, sym_some from records];
use[zork_fix, zork_reason, zork_ref, zork_try, zork_why from sigma::zork::context];
use[module_export from sigma::compiler::infrastructure::types::scope];
use[sema_module_count from sigma::compiler::infrastructure::sema::modules];
use[decode_string from sigma::compiler::features::expressions::lower];
use[str_token_len from sigma::compiler::features::expressions::ast];

// std/io under any local name (`use[std::io as console]`, a re-export):
// the module that exports println and readln.
export func is_io_module[m: i64] return[i64] {
    if[sym_some[module_export[m, "println", 7]] && sym_some[module_export[m, "readln", 6]]] {
        return 1;
    };
    return 0;
}

// the name to show in a suggestion: the variable's own, or `buf`
func io_hint_name[n: i64] return[i64] {
    expr b = buf_new[32];
    if[node_kind[n] == N_IDENT] {
        buf_mem[b, node_a[n], node_b[n]];
    } else {
        buf_cstr[b, "buf"];
    };
    return buf_cstr_copy[b];
}

// A string argument in a #zork directive, decoded like a Sigma literal.
func io_hint_text[n: i64] return[i64] {
    if[n == 0 || node_kind[n] != N_STR] {
        return 0;
    };
    expr b = buf_new[str_token_len[n] +% 8];
    decode_string[n, b];
    return buf_cstr_copy[b];
}

// Expand the one supported template slot. Wording and examples remain in
// the library; the compiler only substitutes the name of the destination.
func io_hint_expand[text: i64, nm: i64] return[i64] {
    @unsafe {
        if[text == 0] {
            return 0;
        };
        expr n     = cstr_len[cstr_at[text]];
        expr b     = buf_new[n +% cstr_len[cstr_at[nm]] +% 8];
        mut i: i64 = 0;
        limit[i < n] {
            if[i +% 5 <= n && range_is[text +% i, 5, "$name"] == 1] {
                buf_cstr[b, cstr_at[nm]];
                set i += 5;
            } else {
                buf_byte[b, deref[bitcast[text +% i, rawptr], u8] as i64];
                set i += 1;
            };
        };
        return buf_cstr_copy[b];
    };
}

// Read and apply one #[zork misuse[...]] attribute. Guard clauses keep the
// serialized shape checks flat; malformed or unrelated attributes are skipped.
func io_hint_attr[at: i64, wanted: i64, nm: i64] return[i64] {
    guard[node_kind[at] == N_ATTR && range_is[node_a[at], node_b[at], "zork"] == 1] else {
        return 0;
    };
    expr rule = node_c[at];
    guard[rule != 0 && node_kind[rule] == N_APPLY] else { return 0; };
    expr callee = node_a[rule];
    guard[callee != 0 && node_kind[callee] == N_IDENT && range_is[node_a[callee], node_b[callee], "misuse"] == 1] else {
        return 0;
    };
    expr args = node_b[rule];
    guard[args != 0] else { return 0; };
    expr key = io_hint_text[args];
    guard[key != 0 && cstr_eq[key, cstr_at[wanted]] == 1] else { return 0; };

    expr why = node_next[args];
    guard[why != 0] else { return 0; };
    expr fix = node_next[why];
    guard[fix != 0] else { return 0; };
    expr example = node_next[fix];
    guard[example != 0] else { return 0; };
    expr section = node_next[example];
    guard[section != 0] else { return 0; };

    expr why_text: cstr = cstr_at[io_hint_text[why]];
    expr fix_text: cstr = cstr_at[io_hint_text[fix]];
    expr ex             = io_hint_text[example];
    expr ref: cstr      = cstr_at[io_hint_text[section]];
    guard[why_text != null && fix_text != null && ex != 0 && ref != null] else { return 0; };

    zork_reason[cstr_at[key]];
    zork_why[why_text];
    zork_fix[fix_text];
    if[cstr_len[cstr_at[ex]] > 0] {
        zork_try[io_hint_expand[ex, nm]];
    };
    if[cstr_len[ref] > 0] {
        zork_ref[ref];
    };
    return 1;
}

// #[zork misuse[case, why, fix, try, section]] on readln is serialized in
// the module's .sigi, so callers get exactly the library's own advice.
export func io_library_hint[case_text: cstr, n: i64] return[i64] {
    expr case  = cstr_addr[case_text];
    expr nm    = io_hint_name[n];
    mut m: i64 = 0;
    limit[m < sema_module_count[]][m +%= 1] {
        guard[is_io_module[m] == 1] else { continue; };
        expr rs = module_export[m, "readln", 6];
        guard[sym_some[rs]] else { continue; };
        expr fn = rs.decl;
        guard[fn != 0] else { continue; };

        mut at: i64 = node_con[fn];
        limit[at != 0] {
            if[io_hint_attr[at, case, nm] == 1] {
                return 1;
            };
            set at = node_next[at];
        };
    };
    return 0;
}
