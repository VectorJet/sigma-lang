/*
 * zork/render — one diagnostic as text (book 23.12).
 *
 *   [Zork][Semantic] error[S009]: Cannot mutate an immutable binding
 *    --> main.sig:3:9
 *      |
 *    3 |     set x = 3;
 *      |         ^ 'x' is not declared mut
 *      |
 *      = because: x is i64 because of line 2: mut x: i64 = 1;
 *      = why:  The binding 'x' was declared without mut, so it cannot change.
 *      = fix:  Declare it with mut if it needs to change.
 *      = book: 8.6
 *
 * The layout keeps a diagnostic short and scannable: the source line with the
 * offending token underlined, a short note beside the underline, then at most
 * five labelled rows (note, because, why, fix, book) aligned to the gutter and
 * wrapped at ZORK_WIDTH columns. The renderer only reads the source registry (zork/sources),
 * the context (zork/context), the catalog (zork/tables) and the grammar engine
 * (zork/grammar). A position is line << 24 | column, or 0 for none.
 */

use[ZORK_WIDTH from defs];
use[
    buf_byte,
    buf_cstr,
    buf_data,
    buf_int,
    buf_len,
    buf_mem,
    buf_new,
    byte_of,
    cstr_addr,
    cstr_at,
    cstr_eq,
    cstr_len,
    mem_eq,
    out_buf,
    from rt
];
use[
    zork_cwd,
    zork_shown_path,
    zork_source_iface,
    zork_source_len,
    zork_source_path,
    zork_source_text,
    zork_source_valid,
    from sigma::zork::sources
];
use[
    ctx_diag_actual,
    ctx_diag_because,
    ctx_diag_decl,
    ctx_diag_edit_applicability,
    ctx_diag_edit_count,
    ctx_diag_edit_end,
    ctx_diag_edit_start,
    ctx_diag_edit_text,
    ctx_diag_expected,
    ctx_diag_fix,
    ctx_diag_module,
    ctx_diag_module_len,
    ctx_diag_note,
    ctx_diag_reason,
    ctx_diag_ref,
    ctx_diag_suggestion,
    ctx_diag_suggestion_len,
    ctx_diag_symbol,
    ctx_diag_symbol_len,
    ctx_diag_try,
    ctx_diag_where,
    ctx_diag_why,
    from sigma::zork::context
];
use[
    zork_cat_find,
    zork_cat_refs,
    zork_cat_title,
    zork_label,
    zork_tpl_code,
    zork_tpl_count,
    zork_tpl_kind,
    zork_tpl_reason,
    from sigma::zork::tables
];
use[zork_explain_see, zork_set_placeholder, zork_tpl_sentence from sigma::zork::grammar];
use[zork_explain from sigma::zork::explain];
use[LABEL, zork_code_row, zork_flow, zork_pad, zork_row from sigma::zork::rows];
use[zork_prose_on, zork_prose_takes, zork_prose_text from sigma::zork::prose];
use[zh_about_on from sigma::zork::related];

const INLINE_NOTE: i64 = 40; // a note this short sits beside the underline

const CH_TAB: i64      = 9;
const CH_NL: i64       = 10;
const CH_SPACE: i64    = 32;
const CH_COMMA: i64    = 44;
const CH_DOT: i64      = 46;
const CH_COLON: i64    = 58;
const CH_LBRACKET: i64 = 91;
const CH_RBRACKET: i64 = 93;
const CH_CARET: i64    = 94;

// render into buffer b. banner is the phase name, kind "error" or "warning".
export func zork_render[b: i64, banner_text: cstr, kind_text: cstr, code_text: cstr, msg: i64, src: i64, pos: i64] {
    expr banner = cstr_addr[banner_text];
    expr code   = cstr_addr[code_text];
    zork_render_banner[b, banner, kind_text, code, msg];
    expr gutter = zork_gutter[pos];
    if[zork_source_valid[src] == 1] {
        zork_render_arrow[b, src, pos, gutter];
    };
    zork_render_body[b, code, msg, src, pos, gutter];
}

// everything below the ` --> ` line: the snippet (when the source text is
// known), the note when it did not fit beside the underline, then why, fix and
// book. A group of repeated diagnostics prints this once (zork/zork).
export func zork_render_body[b: i64, code: i64, msg: i64, src: i64, pos: i64, gutter: i64] {
    mut note_shown: i64 = 0;
    if[zork_source_valid[src] == 1 && pos != 0 && zork_source_text[src] != 0 && zork_source_iface[src] == 0] {
        set note_shown = zork_render_snippet[b, src, pos >> 24, pos & 16777215, gutter];
    };
    expr prose    = zork_prose_on[];
    mut said: i64 = 0; // the paragraph, in prose mode
    if[prose == 1] {
        set said = zork_render_prose[b, gutter, code];
    };
    expr note = ctx_diag_note[];
    if[cstr_addr[note] != 0 && note_shown == 0] {
        zork_row[b, gutter, "note", note];
    };
    expr because = ctx_diag_because[];
    if[cstr_addr[because] != 0 && (said == 0 || zork_prose_takes[cstr_addr[because]] == 0)] {
        zork_row[b, gutter, "because", because];
    };
    expr decl = ctx_diag_decl[];
    if[cstr_addr[decl] != 0] {
        zork_row[b, gutter, "decl", decl];
    };
    expr tail = zork_msg_tail[msg];
    if[tail >= 0] {
        // ` (tried: a, b)` left the banner: it becomes `= tried: a, b`
        expr t     = msg +% tail +% 2;
        mut k: i64 = 0;
        limit[byte_of[t +% k] != CH_COLON][k +%= 1] {};
        expr label = buf_new[16];
        buf_mem[label, t, k];
        buf_byte[label, 0];
        expr text = buf_new[256];
        zork_put_text[text, t +% k +% 2, cstr_len[cstr_at[t]] -% k -% 3];
        buf_byte[text, 0];
        zork_row[b, gutter, cstr_at[buf_data[label]], cstr_at[buf_data[text]]];
    };
    if[prose == 0] {
        zork_render_sentences[b, gutter, code];
    };
    mut try_text: i64 = ctx_diag_try[];
    if[try_text == 0] {
        // no hand-built text: apply this report's machine edits
        set try_text = zork_try_from_edits[src];
    };
    if[try_text != 0] {
        zork_code_row[b, gutter, "try", try_text];
    };
    zork_render_refs[b, gutter, code];
    buf_byte[b, CH_NL];
}

// the why, fix and see rows. Each stands on its own: a reporter that knows the
// repair still gets the grammar engine's why, and a report with neither row
// gets the frame defaults (zork/explain: zork_explain)
func zork_render_sentences[b: i64, gutter: i64, code: i64] {
    expr why = zork_row_text[ctx_diag_why[], code, "why"];
    if[why != 0] {
        zork_row[b, gutter, "why", cstr_at[why]];
    };
    expr fix = zork_row_text[ctx_diag_fix[], code, "fix"];
    if[fix != 0] {
        zork_row[b, gutter, "fix", cstr_at[fix]];
    };
    expr see = zork_see_text[code];
    if[see != 0] {
        zork_row[b, gutter, "see", cstr_at[see]];
    };
}

// the same sentences as one paragraph (zork/prose), between the snippet and
// the rows that are not prose. `sig explain --about` also says where the
// report is, and lists the related ones itself. Returns the paragraph, or 0.
func zork_render_prose[b: i64, gutter: i64, code: i64] return[i64] {
    mut where: i64 = 0;
    mut see: i64   = 0;
    if[zh_about_on[] == 1] {
        set where = ctx_diag_where[];
    } else {
        set see = zork_see_text[code];
    };
    expr text = zork_prose_text[
        where,
        zork_row_text[ctx_diag_why[], code, "why"],
        cstr_addr[ctx_diag_because[]],
        zork_row_text[ctx_diag_fix[], code, "fix"],
        see,
    ];
    if[text != 0] {
        zork_pad[b, gutter];
        zork_flow[b, text, gutter];
    };
    return text;
}

// the reporter's own sentence, else the grammar engine's; 0 when neither
func zork_row_text[own_text: i64, code: i64, kind_text: cstr] return[i64] {
    if[own_text != 0] {
        return own_text;
    };
    expr sentence = buf_new[128];
    if[zork_explain[sentence, code, kind_text] == 0] {
        return 0;
    };
    buf_byte[sentence, 0];
    return buf_data[sentence];
}

func zork_see_text[code: i64] return[i64] {
    expr see = buf_new[128];
    if[zork_explain_see[see, code] == 0] {
        return 0;
    };
    buf_byte[see, 0];
    return buf_data[see];
}

// `[Zork][Semantic] error[S009]: message`
export func zork_render_banner[b: i64, banner: i64, kind_text: cstr, code: i64, msg: i64] {
    buf_cstr[b, "[Zork]["];
    buf_cstr[b, cstr_at[banner]];
    buf_cstr[b, "] "];
    buf_cstr[b, kind_text];
    buf_byte[b, CH_LBRACKET];
    buf_cstr[b, cstr_at[code]];
    buf_byte[b, CH_RBRACKET];
    expr lab: cstr = cstr_at[zork_label[code]];
    if[lab != null] {
        buf_byte[b, CH_SPACE];
        buf_cstr[b, lab];
    };
    buf_byte[b, CH_COLON];
    buf_byte[b, CH_SPACE];
    expr tail = zork_msg_tail[msg];
    if[tail >= 0] {
        zork_put_text[b, msg, tail];
    } else {
        zork_put_text[b, msg, cstr_len[cstr_at[msg]]];
    };
    buf_byte[b, CH_NL];
}

// where a long message's ` (label: ...)` tail starts, or -1. A message that
// would run past ZORK_WIDTH loses its parenthesised tail to a row of its own, so
// the banner stays one line and the list in the tail wraps.
export func zork_msg_tail[msg: i64] return[i64] {
    expr n = cstr_len[cstr_at[msg]];
    if[n +% 32 <= ZORK_WIDTH || n < 4 || byte_of[msg +% n -% 1] != 41] {
        return 0 -% 1;
    };
    mut i: i64 = n -% 1;
    limit[i > 0][i -%= 1] {
        if[byte_of[msg +% i] == 40 && byte_of[msg +% i -% 1] == CH_SPACE] {
            // a label of lower-case letters, then ': '
            mut k: i64 = i +% 1;
            limit[byte_of[msg +% k] >= 97 && byte_of[msg +% k] <= 122][k +%= 1] {};
            if[k > i +% 1 && k -% i -% 1 <= LABEL -% 1 && byte_of[msg +% k] == CH_COLON
                && byte_of[msg +% k +% 1] == CH_SPACE] {
                return i -% 1;
            };
            return 0 -% 1;
        };
    };
    return 0 -% 1;
}

// n bytes of text at p, with the working directory taken off the paths in it
export func zork_put_text[b: i64, p: i64, n: i64] {
    expr cwd: cstr = cstr_at[zork_cwd[]];
    mut cn: i64    = 0;
    if[cwd != null] {
        set cn = cstr_len[cwd];
    };
    mut i: i64 = 0;
    limit[i < n] {
        if[cn > 0 && i +% cn < n && mem_eq[p +% i, cn, cwd, cn] == 1] {
            set i +%= cn;
        } else {
            buf_byte[b, byte_of[p +% i]];
            set i +%= 1;
        };
    };
}

// the gutter width: the digits of the line number plus two, at least three
export func zork_gutter[pos: i64] return[i64] {
    if[pos == 0] {
        return 3;
    };
    expr digits = buf_new[16];
    buf_int[digits, pos >> 24];
    return buf_len[digits] +% 2;
}

/*
 * the place in the module's source that position pos of an interface text
 * stands for, as line << 24 | column, or 0 when it is not known. Items
 * whose bodies an interface keeps are laid out as written, below a `//#N`
 * line giving the source line they start at (iface_item_exact); `//#0`
 * ends them
 */
export func zork_iface_pos[src: i64, pos: i64] return[i64] {
    expr data = zork_source_text[src];
    if[data == 0 || pos == 0] {
        return 0;
    };
    expr n          = zork_source_len[src];
    mut line: i64   = 1;
    mut anchor: i64 = 0;
    mut at: i64     = 0;
    mut k: i64      = 0;
    limit[k < n && line < (pos >> 24)][k +%= 1] {
        if[byte_of[data +% k] == CH_NL] {
            set line += 1;
        } elif[byte_of[data +% k] == '/' as i64 && k +% 3 < n && (k == 0 || byte_of[data +% k -% 1] == CH_NL) && byte_of[data +% k +% 1] == '/' as i64 && byte_of[data +% k +% 2] == '#' as i64] {
            set anchor = 0;
            set at     = line;
            mut d: i64 = k +% 3;
            limit[d < n && byte_of[data +% d] >= '0' as i64 && byte_of[data +% d] <= '9' as i64][d +%= 1] {
                set anchor = anchor * 10 + byte_of[data +% d] - '0' as i64;
            };
        };
    };
    if[anchor == 0] {
        return 0;
    };
    return ((anchor + line - at - 1) << 24) | (pos & 16777215);
}

// ` --> path:line:col`
export func zork_render_arrow[b: i64, src: i64, pos: i64, gutter: i64] {
    zork_pad[b, gutter -% 2];
    buf_cstr[b, "--> "];
    buf_cstr[b, zork_shown_path[zork_source_path[src]]];
    if[pos != 0 && zork_source_iface[src] == 0] {
        expr line = pos >> 24;
        buf_byte[b, CH_COLON];
        buf_int[b, line];
        buf_byte[b, CH_COLON];
        buf_int[b, zork_display_col[src, line, pos & 16777215]];
    } elif[pos != 0 && zork_iface_pos[src, pos] != 0] {
        expr at = zork_iface_pos[src, pos];
        buf_byte[b, CH_COLON];
        buf_int[b, at >> 24];
        buf_byte[b, CH_COLON];
        buf_int[b, at & 16777215];
    };
    buf_byte[b, CH_NL];
}

// ── the snippet ─────────────────────────────────────────────────────────

// a UTF-8 continuation byte (it adds no column)
export func zork_cont_byte[c: i64] return[i64] {
    if[c >= 128 && c <= 191] {
        return 1;
    };
    return 0;
}

// the characters in the n bytes at p
export func zork_chars[p: i64, n: i64] return[i64] {
    mut count: i64 = 0;
    mut i: i64     = 0;
    limit[i < n][i +%= 1] {
        if[zork_cont_byte[byte_of[p +% i]] == 0] {
            set count += 1;
        };
    };
    return count;
}

// the column to show for byte column col of a line: positions count bytes
// (they name the exact text), people count characters
export func zork_display_col[src: i64, line: i64, col: i64] return[i64] {
    expr data = zork_source_text[src];
    if[data == 0] {
        return col;
    };
    expr k = zork_line_start[data, zork_source_len[src], line];
    if[k < 0] {
        return col;
    };
    return zork_chars[data +% k, col -% 1] +% 1;
}

// line `line` of source src without its indentation, as a C string; 0 when
// the text is not known. Reporters use it to find a span to edit.
export func zork_source_line[src: i64, line: i64] return[i64] {
    if[zork_source_valid[src] == 0 || zork_source_iface[src] == 1] {
        return 0;
    };
    expr data = zork_source_text[src];
    if[data == 0] {
        return 0;
    };
    expr n     = zork_source_len[src];
    mut k: i64 = zork_line_start[data, n, line];
    if[k < 0] {
        return 0;
    };
    limit[k < n && (byte_of[data +% k] == CH_SPACE || byte_of[data +% k] == CH_TAB)][k +%= 1] {};
    mut e: i64 = k;
    limit[e < n && byte_of[data +% e] != CH_NL][e +%= 1] {};
    expr b = buf_new[e -% k +% 1];
    buf_mem[b, data +% k, e -% k];
    buf_byte[b, 0];
    return buf_data[b];
}

// the bytes of indentation before line `line`'s first character, or 0
export func zork_source_indent[src: i64, line: i64] return[i64] {
    if[zork_source_valid[src] == 0 || zork_source_iface[src] == 1] {
        return 0;
    };
    expr data = zork_source_text[src];
    if[data == 0] {
        return 0;
    };
    expr n     = zork_source_len[src];
    mut k: i64 = zork_line_start[data, n, line];
    if[k < 0] {
        return 0;
    };
    mut i: i64 = 0;
    limit[k +% i < n && (byte_of[data +% k +% i] == CH_SPACE || byte_of[data +% k +% i] == CH_TAB)][i +%= 1] {};
    return i;
}

/*
 * the corrected source line a `= try:` row shows, built from the frame's
 * machine edits: the line holding the first machine edit, with every machine
 * edit on that line applied in source order. Indentation is dropped, as in
 * zork_source_line. 0 when there is no machine edit on a known source.
 */
export func zork_try_from_edits[src: i64] return[i64] {
    expr count = ctx_diag_edit_count[];
    if[count == 0 || zork_source_valid[src] == 0 || zork_source_iface[src] == 1] {
        return 0;
    };
    expr data = zork_source_text[src];
    if[data == 0] {
        return 0;
    };
    expr total = zork_source_len[src];
    // the line to show: the first machine edit's start line
    mut line: i64 = 0;
    mut i: i64    = 0;
    limit[i < count && line == 0][i +%= 1] {
        if[ctx_diag_edit_applicability[i] == 0] {
            set line = ctx_diag_edit_start[i] >> 24;
        };
    };
    if[line == 0] {
        return 0;
    };
    expr k = zork_line_start[data, total, line];
    if[k < 0] {
        return 0;
    };
    mut e: i64 = k;
    limit[e < total && byte_of[data +% e] != CH_NL][e +%= 1] {};
    // a machine edit on this line that ends on a later line (a multi-line
    // use[...]) carries the shown text through to the end of that line
    set i = 0;
    limit[i < count][i +%= 1] {
        if[ctx_diag_edit_applicability[i] == 0 && (ctx_diag_edit_start[i] >> 24) == line] {
            expr stop = zork_edit_end_off[data, total, k, line, ctx_diag_edit_end[i]];
            limit[e < stop][e +%= 1] {};
            limit[e < total && byte_of[data +% e] != CH_NL][e +%= 1] {};
        };
    };
    mut cs: i64 = k;
    limit[cs < e && (byte_of[data +% cs] == CH_SPACE || byte_of[data +% cs] == CH_TAB)][cs +%= 1] {};
    // room for the line and every replacement on it
    mut cap: i64 = e -% k +% 1;
    set i        = 0;
    limit[i < count][i +%= 1] {
        if[ctx_diag_edit_applicability[i] == 0 && (ctx_diag_edit_start[i] >> 24) == line] {
            expr t = ctx_diag_edit_text[i];
            if[cstr_addr[t] != 0] {
                set cap +%= cstr_len[t];
            };
        };
    };
    expr b          = buf_new[cap];
    mut cursor: i64 = cs;
    mut used: i64   = 0; // one bit per edit: applied already
    limit[1 == 1] {
        // the earliest machine edit on this line that starts at or after the cursor
        mut best: i64    = 0 -% 1;
        mut best_at: i64 = total +% 1;
        set i            = 0;
        limit[i < count][i +%= 1] {
            if[ctx_diag_edit_applicability[i] == 0 && (ctx_diag_edit_start[i] >> 24) == line && (used & (1 << i)) == 0] {
                expr at = k +% (ctx_diag_edit_start[i] & 16777215) -% 1;
                if[at >= cursor && at < best_at] {
                    set best    = i;
                    set best_at = at;
                };
            };
        };
        if[best < 0] {
            break;
        };
        if[best_at > cursor] {
            buf_mem[b, data +% cursor, best_at -% cursor];
            set cursor = best_at;
        };
        expr replacement = ctx_diag_edit_text[best];
        if[cstr_addr[replacement] != 0] {
            buf_cstr[b, replacement];
        };
        mut stop: i64 = zork_edit_end_off[data, total, k, line, ctx_diag_edit_end[best]];
        if[stop > cursor] {
            set cursor = stop;
        };
        set used = used | (1 << best);
    };
    if[e > cursor] {
        buf_mem[b, data +% cursor, e -% cursor];
    };
    buf_byte[b, 0];
    return buf_data[b];
}

// the byte offset of an edit's packed end position; k is the offset of line
// `line`, the edit's start line
func zork_edit_end_off[data: i64, total: i64, k: i64, line: i64, end: i64] return[i64] {
    mut ls: i64 = k;
    if[(end >> 24) != line] {
        set ls = zork_line_start[data, total, end >> 24];
        if[ls < 0] {
            set ls = k;
        };
    };
    return ls +% (end & 16777215) -% 1;
}

// the offset of line `line` in the source, or -1 when the source is shorter
export func zork_line_start[data: i64, n: i64, line: i64] return[i64] {
    mut k: i64   = 0;
    mut cur: i64 = 1;
    limit[k < n && cur < line][k +%= 1] {
        if[byte_of[data +% k] == CH_NL] {
            set cur += 1;
        };
    };
    if[cur != line] {
        return 0 -% 1;
    };
    return k;
}

// how many columns to underline at p (the context symbol, when it is the text
// there; else one)
export func zork_span[p: i64, avail: i64] return[i64] {
    expr symbol: cstr = cstr_at[ctx_diag_symbol[]];
    expr n            = ctx_diag_symbol_len[];
    if[symbol == null || n == 0 || n > avail] {
        return 1;
    };
    if[mem_eq[p, n, symbol, n] == 0] {
        return 1;
    };
    return n;
}

// a note short enough to sit beside the underline?
export func zork_note_inline[note: i64] return[i64] {
    if[note == 0 || cstr_len[cstr_at[note]] > INLINE_NOTE] {
        return 0;
    };
    return 1;
}

/*
 *      |
 *    3 |     set x = 3;
 *      |         ^ note
 *      |
 * Returns 1 when the note went beside the underline.
 */
export func zork_render_snippet[b: i64, src: i64, line: i64, col: i64, gutter: i64] return[i64] {
    expr data = zork_source_text[src];
    expr n    = zork_source_len[src];
    expr k    = zork_line_start[data, n, line];
    if[k < 0] {
        return 0;
    };
    mut e: i64 = k;
    limit[e < n && byte_of[data +% e] != CH_NL][e +%= 1] {};
    zork_gutter_line[b, gutter];
    // the numbered source line
    buf_byte[b, CH_SPACE];
    buf_int[b, line];
    buf_cstr[b, " | "];
    buf_mem[b, data +% k, e -% k];
    buf_byte[b, CH_NL];
    // the underline, keeping tabs so it lines up with the source above
    zork_pad[b, gutter];
    buf_cstr[b, "| "];
    // one space per character before the column (continuation bytes add none)
    mut c: i64 = 1;
    limit[c < col][c +%= 1] {
        expr ch = byte_of[data +% k +% c -% 1];
        if[k +% c -% 1 < e && ch == CH_TAB] {
            buf_byte[b, CH_TAB];
        } elif[zork_cont_byte[ch] == 0] {
            buf_byte[b, CH_SPACE];
        };
    };
    expr at       = data +% k +% col -% 1;
    mut span: i64 = 1;
    if[at < data +% e] {
        set span = zork_span[at, data +% e -% at];
    };
    mut carets: i64 = zork_chars[at, span];
    if[carets == 0] {
        set carets = 1;
    };
    mut i: i64 = 0;
    limit[i < carets][i +%= 1] {
        buf_byte[b, CH_CARET];
    };
    expr note       = cstr_addr[ctx_diag_note[]];
    mut inline: i64 = zork_note_inline[note];
    if[inline == 1] {
        buf_byte[b, CH_SPACE];
        expr nl = cstr_len[cstr_at[note]];
        if[nl > 0 && byte_of[note +% nl -% 1] == CH_DOT] {
            buf_mem[b, note, nl -% 1];
        } else {
            buf_cstr[b, cstr_at[note]];
        };
    };
    buf_byte[b, CH_NL];
    zork_gutter_line[b, gutter];
    return inline;
}

// an empty gutter line: `   |`
export func zork_gutter_line[b: i64, gutter: i64] {
    zork_pad[b, gutter];
    buf_byte[b, 124];
    buf_byte[b, CH_NL];
}

// the book sections as text: `8.6` or `5.15, 7.9`, or 0 when none
func zork_refs_text[code: i64] return[i64] {
    mut refs: i64 = ctx_diag_ref[];
    mut all: i64  = 1;
    if[refs == 0] {
        expr entry = zork_cat_find[code];
        if[entry < 0] {
            return 0;
        };
        set refs = zork_cat_refs[entry];
        set all  = 0;
    };
    if[refs == 0 || byte_of[refs] == 0] {
        return 0;
    };
    expr text  = buf_new[32];
    mut p: i64 = refs;
    limit[byte_of[p] != 0] {
        if[p != refs] {
            buf_cstr[text, ", "];
        };
        mut end: i64 = p;
        limit[byte_of[end] != 0 && byte_of[end] != CH_SPACE && byte_of[end] != CH_COMMA][end +%= 1] {};
        if[end == p +% 1 && byte_of[p] >= 65 && byte_of[p] <= 90] {
            buf_cstr[text, "Appendix "];
        };
        buf_mem[text, p, end -% p];
        set p = end;
        if[all == 0] {
            break;
        };
        limit[byte_of[p] == CH_SPACE || byte_of[p] == CH_COMMA][p +%= 1] {};
    };
    buf_byte[text, 0];
    return text;
}

// `= book: 8.6` (or the sections the reporter named: `5.15, 7.9`); a
// section that is one capital letter names an appendix
export func zork_render_refs[b: i64, gutter: i64, code: i64] {
    expr text = zork_refs_text[code];
    if[text == 0] {
        return;
    };
    zork_row[b, gutter, "book", cstr_at[buf_data[text]]];
}

/*
 * `sigc --explain CODE`: the catalog entry and book sections, then the
 * code's templates as a worked example, one group per reason key, with
 * placeholder slots where a report would supply a value. 0 when the book has
 * no such code.
 */
export func zork_explain_card[code: i64] return[i64] {
    expr entry = zork_cat_find[code];
    if[entry < 0] {
        return 0;
    };
    expr b = buf_new[1024];
    buf_cstr[b, "[Zork][Explain] "];
    buf_cstr[b, cstr_at[code]];
    buf_cstr[b, ": "];
    buf_cstr[b, cstr_at[zork_cat_title[entry]]];
    buf_byte[b, CH_NL];
    expr refs = zork_refs_text[code];
    if[refs != 0] {
        zork_row[b, 3, "book", cstr_at[buf_data[refs]]];
    };
    zork_set_placeholder[1];
    mut shown: i64      = 0;
    mut have_group: i64 = 0;
    mut reason: i64     = 0;
    mut want_why: i64   = 1;
    mut want_fix: i64   = 1;
    mut i: i64          = 0;
    limit[i < zork_tpl_count[]][i +%= 1] {
        if[cstr_eq[zork_tpl_code[i], cstr_at[code]] == 1] {
            expr r            = zork_tpl_reason[i];
            mut newgroup: i64 = 0;
            if[have_group == 0] {
                set newgroup = 1;
            } elif[reason == 0 && r != 0] {
                set newgroup = 1;
            } elif[reason != 0 && r == 0] {
                set newgroup = 1;
            } elif[reason != 0 && r != 0 && cstr_eq[r, cstr_at[reason]] == 0] {
                set newgroup = 1;
            };
            if[newgroup == 1] {
                set have_group = 1;
                set reason     = r;
                set want_why   = 1;
                set want_fix   = 1;
                if[r != 0] {
                    zork_row[b, 3, "case", cstr_at[r]];
                };
            };
            expr kind       = zork_tpl_kind[i];
            mut use_it: i64 = 0;
            if[cstr_eq[kind, "why"] == 1 && want_why == 1] {
                set use_it   = 1;
                set want_why = 0;
            } elif[cstr_eq[kind, "fix"] == 1 && want_fix == 1] {
                set use_it   = 1;
                set want_fix = 0;
            };
            if[use_it == 1] {
                expr s = buf_new[128];
                if[zork_tpl_sentence[s, i] == 1] {
                    buf_byte[s, 0];
                    zork_row[b, 3, cstr_at[kind], cstr_at[buf_data[s]]];
                    set shown += 1;
                };
            };
        };
    };
    if[shown == 0] {
        // no prose of its own: show the frame defaults a report would get,
        // with placeholder values for the fields it would supply
        mut d: i64 = 0;
        limit[d < zork_tpl_count[]][d +%= 1] {
            if[cstr_eq[zork_tpl_code[d], "*"] == 1] {
                expr s = buf_new[128];
                if[zork_tpl_sentence[s, d] == 1] {
                    buf_byte[s, 0];
                    zork_row[b, 3, cstr_at[zork_tpl_kind[d]], cstr_at[buf_data[s]]];
                    set shown += 1;
                };
            };
        };
    };
    zork_set_placeholder[0];
    if[shown == 0] {
        zork_row[b, 3, "note", "The book has no explanation template for this code yet."];
    };
    buf_byte[b, CH_NL];
    out_buf[2, b];
    return 1;
}

// ── JSON Lines ──────────────────────────────────────────────────────────

// one JSON string, with the escapes a diagnostic needs
export func zork_json_str[b: i64, s_text: cstr] {
    expr s = cstr_addr[s_text];
    buf_byte[b, 34];
    if[s != 0] {
        mut i: i64 = 0;
        limit[byte_of[s +% i] != 0][i +%= 1] {
            expr c = byte_of[s +% i];
            if[c == 34] {
                buf_cstr[b, "\\\""];
            } elif[c == 92] {
                buf_cstr[b, "\\\\"];
            } elif[c == 10] {
                buf_cstr[b, "\\n"];
            } elif[c == 13] {
                buf_cstr[b, "\\r"];
            } elif[c == 9] {
                buf_cstr[b, "\\t"];
            } elif[c < 32] {
                buf_cstr[b, "\\u00"];
                zork_json_hex[b, c / 16];
                zork_json_hex[b, c -% c / 16 *% 16];
            } else {
                buf_byte[b, c];
            };
        };
    };
    buf_byte[b, 34];
}

func zork_json_hex[b: i64, c: i64] {
    if[c < 10] {
        buf_byte[b, c +% 48];
    } else {
        buf_byte[b, c +% 87];
    };
}

func zork_json_pos[b: i64, pos: i64] {
    buf_cstr[b, "{\"line\":"];
    buf_int[b, pos >> 24];
    buf_cstr[b, ",\"column\":"];
    buf_int[b, pos & 16777215];
    buf_byte[b, 125];
}

func zork_json_applicability[b: i64, app: i64] {
    if[app == 0] {
        zork_json_str[b, "machine"];
    } elif[app == 1] {
        zork_json_str[b, "maybe"];
    } else {
        zork_json_str[b, "placeholder"];
    };
}

// one SARIF-result-shaped JSON object, followed by a newline. All the prose
// Zork knows is under `properties`, so editors can show it without parsing
// the human layout.
export func zork_render_json[b: i64, banner: i64, kind_text: cstr, code: i64, msg: i64, src: i64, pos: i64] {
    buf_cstr[b, "{\"ruleId\":"];
    zork_json_str[b, cstr_at[code]];
    buf_cstr[b, ",\"level\":"];
    zork_json_str[b, kind_text];
    buf_cstr[b, ",\"message\":{\"text\":"];
    zork_json_str[b, cstr_at[msg]];
    buf_byte[b, 125];
    buf_cstr[b, ",\"locations\":["];
    if[zork_source_valid[src] == 1] {
        buf_cstr[b, "{\"physicalLocation\":{\"artifactLocation\":{\"uri\":"];
        zork_json_str[b, zork_shown_path[zork_source_path[src]]];
        buf_byte[b, 125];
        if[zork_source_iface[src] == 1 && zork_iface_pos[src, pos] != 0] {
            expr at = zork_iface_pos[src, pos];
            buf_cstr[b, ",\"region\":{\"startLine\":"];
            buf_int[b, at >> 24];
            buf_cstr[b, ",\"startColumn\":"];
            buf_int[b, at & 16777215];
            buf_byte[b, 125];
            buf_cstr[b, "}}"];
        } elif[pos != 0 && zork_source_iface[src] == 0] {
            buf_cstr[b, ",\"region\":{\"startLine\":"];
            buf_int[b, pos >> 24];
            buf_cstr[b, ",\"startColumn\":"];
            buf_int[b, zork_display_col[src, pos >> 24, pos & 16777215]];
            buf_byte[b, 125];
            buf_cstr[b, "}}"];
        } else {
            buf_cstr[b, "}}}"];
        };
    };
    buf_cstr[b, "],\"properties\":{\"phase\":"];
    zork_json_str[b, cstr_at[banner]];
    buf_cstr[b, ",\"code\":"];
    zork_json_str[b, cstr_at[code]];
    buf_cstr[b, ",\"where\":"];
    zork_json_str[b, cstr_at[ctx_diag_where[]]];
    buf_cstr[b, ",\"expected\":"];
    zork_json_str[b, cstr_at[ctx_diag_expected[]]];
    buf_cstr[b, ",\"actual\":"];
    zork_json_str[b, cstr_at[ctx_diag_actual[]]];
    buf_cstr[b, ",\"suggestion\":"];
    expr sg = buf_new[128];
    buf_mem[sg, ctx_diag_suggestion[], ctx_diag_suggestion_len[]];
    buf_byte[sg, 0];
    zork_json_str[b, cstr_at[buf_data[sg]]];
    buf_cstr[b, ",\"module\":"];
    expr md = buf_new[128];
    buf_mem[md, ctx_diag_module[], ctx_diag_module_len[]];
    buf_byte[md, 0];
    zork_json_str[b, cstr_at[buf_data[md]]];
    buf_cstr[b, ",\"reason\":"];
    zork_json_str[b, cstr_at[ctx_diag_reason[]]];
    buf_cstr[b, ",\"note\":"];
    zork_json_str[b, ctx_diag_note[]];
    buf_cstr[b, ",\"because\":"];
    zork_json_str[b, ctx_diag_because[]];
    buf_cstr[b, ",\"decl\":"];
    zork_json_str[b, ctx_diag_decl[]];
    mut why: i64 = ctx_diag_why[];
    if[why == 0] {
        expr wb = buf_new[128];
        if[zork_explain[wb, code, "why"] != 0] {
            buf_byte[wb, 0];
            set why = buf_data[wb];
        } else {
            set why = cstr_addr[""];
        };
    };
    buf_cstr[b, ",\"why\":"];
    zork_json_str[b, cstr_at[why]];
    mut fix: i64 = ctx_diag_fix[];
    if[fix == 0] {
        expr fb = buf_new[128];
        if[zork_explain[fb, code, "fix"] != 0] {
            buf_byte[fb, 0];
            set fix = buf_data[fb];
        } else {
            set fix = cstr_addr[""];
        };
    };
    buf_cstr[b, ",\"fix\":"];
    zork_json_str[b, cstr_at[fix]];
    mut try_text: i64 = ctx_diag_try[];
    if[try_text == 0] {
        set try_text = zork_try_from_edits[src];
    };
    if[try_text == 0] {
        set try_text = cstr_addr[""];
    };
    buf_cstr[b, ",\"try\":"];
    zork_json_str[b, cstr_at[try_text]];
    buf_cstr[b, ",\"book\":"];
    expr refs = zork_refs_text[code];
    if[refs == 0] {
        zork_json_str[b, cstr_at[0]];
    } else {
        zork_json_str[b, cstr_at[buf_data[refs]]];
    };
    buf_cstr[b, ",\"edits\":["];
    mut i: i64 = 0;
    limit[i < ctx_diag_edit_count[]][i +%= 1] {
        if[i != 0] {
            buf_byte[b, 44];
        };
        buf_cstr[b, "{\"start\":"];
        zork_json_pos[b, ctx_diag_edit_start[i]];
        buf_cstr[b, ",\"end\":"];
        zork_json_pos[b, ctx_diag_edit_end[i]];
        buf_cstr[b, ",\"replacement\":"];
        zork_json_str[b, ctx_diag_edit_text[i]];
        buf_cstr[b, ",\"applicability\":"];
        zork_json_applicability[b, ctx_diag_edit_applicability[i]];
        buf_byte[b, 125];
    };
    buf_cstr[b, "]}}"];
    buf_byte[b, 10];
}
