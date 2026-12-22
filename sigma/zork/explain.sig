/*
 * zork/explain — the why and fix rows of a report (book 23.14).
 *
 * zork_explain[b, code, kind] appends the `kind` sentence ("why" or "fix")
 * explaining code to b: 1 when one was written. In order:
 *
 *   fix   the code's `step` templates as a chain of steps (TADS 3's implied
 *         actions): every fillable step, in order, "First A, then B." This is
 *         the plan relation R_SEQ (zork/nlg/plan).
 *   why   the code's `fact` templates as aggregated clauses (SimpleNLG's
 *         aggregation): clauses that open with the same quoted name share it,
 *         "'n' is a signed 64-bit integer, was declared without mut at line 8,
 *         and cannot change"; clauses about different names are joined with
 *         "; ". This is R_AND, with the row style (oxford comma, "; ").
 *   then  the code's `why`/`fix` templates (zork/grammar zg_rows: the fillable
 *         one with the most context slots wins), and when none can be filled
 *         and the report named no reason, the frame defaults ("*").
 *
 * Reason selection is the same everywhere: with a reason key, only that
 * key's templates; without one, only templates without a key.
 */

use[buf_data, buf_len, buf_new, cstr_addr, cstr_at, cstr_eq, cstr_len from rt];
use[ctx_diag_reason from sigma::zork::context];
use[zork_tpl_code, zork_tpl_count, zork_tpl_kind, zork_tpl_reason, zork_tpl_text from sigma::zork::tables];
use[zg_realize, zg_rows, zork_sentence from sigma::zork::grammar];
use[zp_add, zp_realise, zp_rel, zp_style, zp_text from sigma::zork::nlg::plan];

const R_SEQ: i64 = 10;
const R_AND: i64 = 11;

// at most this many steps or facts in one row
const ZE_MAX: i64 = 8;

// add to relation h a text leaf for every fillable `kind` template of code
// under the reason; returns how many
func leaves[h: i64, code: i64, kind_text: cstr, reason: i64] return[i64] {
    mut k: i64 = 0;
    mut i: i64 = 0;
    limit[i < zork_tpl_count[]][i +%= 1] {
        if[cstr_eq[zork_tpl_code[i], cstr_at[code]] == 1 && cstr_eq[zork_tpl_kind[i], kind_text] == 1] {
            expr tr = zork_tpl_reason[i];
            if[(reason == 0 && tr == 0) || (reason != 0 && tr != 0 && cstr_eq[tr, cstr_at[reason]] == 1)] {
                expr text = zork_tpl_text[i];
                expr one  = buf_new[96];
                if[k < ZE_MAX && zg_realize[one, text, text +% cstr_len[cstr_at[text]]] == 1 && buf_len[one] > 0] {
                    zp_add[h, zp_text[buf_data[one], buf_len[one]]];
                    set k +%= 1;
                };
            };
        };
    };
    return k;
}

// a relation of code's `kind` templates as one row sentence; 1 when written
func row[b: i64, h: i64, code: i64, kind_text: cstr, reason: i64, row_kind_text: cstr] return[i64] {
    if[leaves[h, code, kind_text, reason] == 0] {
        return 0;
    };
    expr t = buf_new[160];
    zp_realise[t, h];
    zork_sentence[b, t, row_kind_text];
    return 1;
}

export func zork_explain[b: i64, code: i64, kind_text: cstr] return[i64] {
    expr kind = cstr_addr[kind_text];
    if[code == 0] {
        return 0;
    };
    expr reason = ctx_diag_reason[];
    if[cstr_eq[kind, "fix"] == 1 && row[b, zp_rel[R_SEQ], code, "step", reason, "fix"] == 1] {
        return 1;
    };
    if[cstr_eq[kind, "why"] == 1] {
        expr facts = zp_rel[R_AND];
        zp_style[facts, 1, cstr_addr["; "], 2];
        if[row[b, facts, code, "fact", reason, "why"] == 1] {
            return 1;
        };
    };
    if[zg_rows[b, cstr_at[code], kind_text, reason] == 1] {
        return 1;
    };
    if[reason != 0] {
        return 0;
    };
    return zg_rows[b, "*", kind_text, 0];
}
