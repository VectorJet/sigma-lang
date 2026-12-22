/*
 * zork/related — what the reports of one run have to do with each other.
 *
 * The history has one record per report about a name (its context symbol):
 * source, line, code, the name, and whether it was an error.
 *
 *   zh_note[code, src, pos, err]   before a report is rendered: an earlier
 *                 report of the name on another line sets the context's
 *                 `earlier`, for "The name 'n' is also in the S005 error at
 *                 line 9." (ZIL's THIS-IS-IT across turns)
 *   zh_links[b]   the closing box's paragraph in prose mode: "Four of the
 *                 errors name 'buf' (lines 7, 8, 9 and 10). Start with line 7:
 *                 the others may follow from it."
 *
 * zh_about_* is `sig explain CODE --about FILE:LINE`: the compile it runs
 * prints only the report asked for, and then what else names the same thing.
 * The option is `-Z zork-about=LINE:CODE:FILE`, CODE empty for any code.
 */

use[
    buf_byte,
    buf_cstr,
    buf_int,
    buf_len,
    byte_of,
    cstr_at,
    cstr_eq,
    cstr_len,
    fe_alloc,
    fe_cstr_of,
    fe_perm_begin,
    fe_perm_end,
    from rt
];
use[zork_shown_path, zork_source_path from sigma::zork::sources];
use[ctx_diag_symbol, ctx_diag_symbol_len, zork_earlier from sigma::zork::context];
use[zm_count from sigma::zork::morph];

const ZH_MAX: i64   = 256;
const LINES: i64    = 6; // lines listed for one name, then "and N more"
const NAMES: i64    = 3; // names the closing paragraph takes
const CH_COLON: i64 = 58;

store hist_rec {
    mut src:  i64;
    mut line: i64;
    mut code: i64; // C string
    mut name: i64; // C string, or 0: a report about no name
    mut err:  i64;
}

// record i of a table of hist_rec
func rec[tab: i64, i: i64] return[ptr[hist_rec]] {
    @unsafe {
        return bitcast[tab +% i *% (sizeof[hist_rec] as i64), ptr[hist_rec]];
    };
}

mut G_hist: i64  = 0; // ZH_MAX records
mut G_nhist: i64 = 0;

func same_name[a: i64, c: i64] return[i64] {
    if[a == 0 || c == 0] {
        return 0;
    };
    return cstr_eq[a, cstr_at[c]];
}

// remember this report; see the header
export func zh_note[code: i64, src: i64, pos: i64, err: i64] {
    expr sp = ctx_diag_symbol[];
    expr sn = ctx_diag_symbol_len[];
    if[src < 0 || pos == 0] {
        return;
    };
    if[G_hist == 0] {
        fe_perm_begin[];
        set G_hist = fe_alloc[ZH_MAX *% (sizeof[hist_rec] as i64)];
        fe_perm_end[];
    };
    expr line     = pos >> 24;
    mut name: i64 = 0;
    if[sp != 0 && sn > 0] {
        set name   = fe_cstr_of[sp, sn];
        mut i: i64 = G_nhist;
        limit[i > 0] {
            set i -%= 1;
            expr r = rec[G_hist, i];
            if[r.src == src && r.line != line && same_name[r.name, name] == 1] {
                zork_earlier[r.line, r.code];
                break;
            };
        };
    };
    if[G_nhist < ZH_MAX] {
        expr r     = rec[G_hist, G_nhist];
        set r.src  = src;
        set r.line = line;
        set r.code = fe_cstr_of[code, cstr_len[cstr_at[code]]];
        set r.name = name;
        set r.err  = err;
        set G_nhist +%= 1;
    };
}

// ── lines ───────────────────────────────────────────────────────────────

mut G_lines: i64  = 0; // ZH_MAX lines, sorted, each once
mut G_nlines: i64 = 0;

func line_at[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_lines +% i *% 8, rawptr], i64];
    };
}

func line_put[i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[G_lines +% i *% 8, rawptr], i64] = v;
    };
}

func lines_reset[] {
    if[G_lines == 0] {
        fe_perm_begin[];
        set G_lines = fe_alloc[ZH_MAX *% 8];
        fe_perm_end[];
    };
    set G_nlines = 0;
}

func lines_add[line: i64] {
    mut i: i64 = 0;
    limit[i < G_nlines && line_at[i] < line][i +%= 1] {};
    if[(i < G_nlines && line_at[i] == line) || G_nlines >= ZH_MAX] {
        return;
    };
    mut j: i64 = G_nlines;
    limit[j > i][j -%= 1] {
        line_put[j, line_at[j -% 1]];
    };
    line_put[i, line];
    set G_nlines +%= 1;
}

// "line 7", "lines 7, 8 and 10", "lines 1, 2, 3, 4, 5, 6 and 3 more"
func lines_text[b: i64] {
    if[G_nlines == 1] {
        buf_cstr[b, "line "];
        buf_int[b, line_at[0]];
        return;
    };
    buf_cstr[b, "lines "];
    mut shown: i64 = G_nlines;
    if[shown > LINES +% 1] {
        set shown = LINES;
    };
    mut i: i64 = 0;
    limit[i < shown][i +%= 1] {
        if[i > 0 && i +% 1 == shown && shown == G_nlines] {
            buf_cstr[b, " and "];
        } elif[i > 0] {
            buf_cstr[b, ", "];
        };
        buf_int[b, line_at[i]];
    };
    if[shown < G_nlines] {
        buf_cstr[b, " and "];
        buf_int[b, G_nlines -% shown];
        buf_cstr[b, " more"];
    };
}

// ── the closing paragraph ───────────────────────────────────────────────

// was the name of record i, in its source, already in an earlier error?
func seen_before[i: i64] return[i64] {
    expr r     = rec[G_hist, i];
    mut j: i64 = 0;
    limit[j < i][j +%= 1] {
        expr q = rec[G_hist, j];
        if[q.err == 1 && q.src == r.src && same_name[q.name, r.name] == 1] {
            return 1;
        };
    };
    return 0;
}

// append the names several errors share, or nothing. The first line is a
// place to start, not a proven cause, and the sentence says no more than that.
export func zh_links[b: i64] {
    mut names: i64 = 0;
    mut i: i64     = 0;
    limit[i < G_nhist && names < NAMES][i +%= 1] {
        expr r = rec[G_hist, i];
        guard[r.err == 1 && r.name != 0 && seen_before[i] == 0] else { continue; };
        lines_reset[];
        mut count: i64 = 0;
        mut files: i64 = 0; // 1: errors in another file too, so say which
        mut j: i64     = 0;
        limit[j < G_nhist][j +%= 1] {
            expr q = rec[G_hist, j];
            guard[q.err == 1] else { continue; };
            if[q.src != r.src] {
                set files = 1;
            } elif[same_name[q.name, r.name] == 1] {
                set count +%= 1;
                lines_add[q.line];
            };
        };
        guard[G_nlines > 1] else { continue; };
        if[buf_len[b] > 0] {
            buf_byte[b, 32];
        };
        zm_count[b, count, 1];
        buf_cstr[b, " of the errors name '"];
        buf_cstr[b, cstr_at[r.name]];
        buf_cstr[b, "' ("];
        lines_text[b];
        if[files == 1] {
            buf_cstr[b, " of "];
            buf_cstr[b, zork_shown_path[zork_source_path[r.src]]];
        };
        buf_cstr[b, "). Start with line "];
        buf_int[b, line_at[0]];
        if[G_nlines == 2] {
            buf_cstr[b, ": the other may follow from it."];
        } else {
            buf_cstr[b, ": the others may follow from it."];
        };
        set names +%= 1;
    };
}

// ── sig explain --about ─────────────────────────────────────────────────

mut G_about_line: i64  = 0; // 0: off
mut G_about_code: i64  = 0; // C string, "" for any
mut G_about_path: i64  = 0;
mut G_about_found: i64 = 0;

// LINE:CODE:FILE: 1 when it is well formed
export func zh_about_set[v: i64] return[i64] {
    mut p: i64    = v;
    mut line: i64 = 0;
    limit[byte_of[p] >= 48 && byte_of[p] <= 57 && line < 16777216][p +%= 1] {
        set line = line *% 10 +% (byte_of[p] -% 48);
    };
    if[line == 0 || byte_of[p] != CH_COLON] {
        return 0;
    };
    expr cs = p +% 1;
    set p   = cs;
    limit[byte_of[p] != 0 && byte_of[p] != CH_COLON][p +%= 1] {};
    if[byte_of[p] == 0 || byte_of[p +% 1] == 0] {
        return 0;
    };
    set G_about_line = line;
    set G_about_code = fe_cstr_of[cs, p -% cs];
    set G_about_path = p +% 1;
    return 1;
}

export func zh_about_on[] return[i64] {
    return (G_about_line != 0) as i64;
}

// has the report asked for been printed?
export func zh_about_found[] return[i64] {
    return G_about_found;
}

func about_code[code: i64] return[i64] {
    return (byte_of[G_about_code] == 0 || cstr_eq[G_about_code, cstr_at[code]] == 1) as i64;
}

func about_file[src: i64] return[i64] {
    expr path = zork_source_path[src];
    return (path != 0 && cstr_eq[path, cstr_at[G_about_path]] == 1) as i64;
}

// is this the report asked for? Then it counts as found.
export func zh_about_take[code: i64, src: i64, pos: i64] return[i64] {
    if[src < 0 || (pos >> 24) != G_about_line || about_code[code] == 0 || about_file[src] == 0] {
        return 0;
    };
    set G_about_found = 1;
    return 1;
}

// is record j the first with its code among those that pass (name 0: every
// report of the file, else those of the name on other lines)?
func passes[j: i64, name: i64] return[i64] {
    expr r = rec[G_hist, j];
    if[about_file[r.src] == 0] {
        return 0;
    };
    if[name == 0] {
        return 1;
    };
    return (r.line != G_about_line && same_name[r.name, name] == 1) as i64;
}

func first_of_code[j: i64, name: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < j][i +%= 1] {
        if[passes[i, name] == 1 && cstr_eq[rec[G_hist, i].code, cstr_at[rec[G_hist, j].code]] == 1] {
            return 0;
        };
    };
    return 1;
}

// "S009 at lines 7 and 10, and S005 at line 9": the reports that pass, by
// code; returns how many codes
func by_code[b: i64, name: i64] return[i64] {
    mut total: i64 = 0;
    mut j: i64     = 0;
    limit[j < G_nhist][j +%= 1] {
        if[passes[j, name] == 1 && first_of_code[j, name] == 1] {
            set total +%= 1;
        };
    };
    mut done: i64 = 0;
    set j         = 0;
    limit[j < G_nhist][j +%= 1] {
        guard[passes[j, name] == 1 && first_of_code[j, name] == 1] else { continue; };
        expr code = rec[G_hist, j].code;
        // the items hold lists of their own, so the last keeps its comma
        if[done > 0 && done +% 1 == total] {
            buf_cstr[b, ", and "];
        } elif[done > 0] {
            buf_cstr[b, ", "];
        };
        buf_cstr[b, cstr_at[code]];
        buf_cstr[b, " at "];
        lines_reset[];
        mut k: i64 = j;
        limit[k < G_nhist][k +%= 1] {
            if[passes[k, name] == 1 && cstr_eq[rec[G_hist, k].code, cstr_at[code]] == 1] {
                lines_add[rec[G_hist, k].line];
            };
        };
        lines_text[b];
        set done +%= 1;
    };
    return total;
}

// after the report: what else the check says about its name, or nothing
export func zh_about_related[b: i64, code: i64] {
    mut name: i64 = 0;
    mut i: i64    = 0;
    limit[i < G_nhist && name == 0][i +%= 1] {
        expr r = rec[G_hist, i];
        if[r.line == G_about_line && about_file[r.src] == 1 && cstr_eq[r.code, cstr_at[code]] == 1] {
            set name = r.name;
        };
    };
    if[name == 0] {
        return;
    };
    mut others: i64 = 0;
    set i           = 0;
    limit[i < G_nhist][i +%= 1] {
        set others +%= passes[i, name];
    };
    if[others == 0] {
        return;
    };
    buf_cstr[b, "The same check also reports '"];
    buf_cstr[b, cstr_at[name]];
    buf_cstr[b, "' elsewhere: "];
    by_code[b, name];
    buf_byte[b, 46];
}

// why there was nothing to explain
export func zh_about_missing[b: i64] {
    buf_cstr[b, "sig explain: "];
    if[byte_of[G_about_code] != 0] {
        buf_cstr[b, "no "];
        buf_cstr[b, cstr_at[G_about_code]];
    } else {
        buf_cstr[b, "nothing"];
    };
    buf_cstr[b, " is reported at "];
    buf_cstr[b, cstr_at[G_about_path]];
    buf_byte[b, CH_COLON];
    buf_int[b, G_about_line];
    buf_cstr[b, " (the check reports "];
    if[by_code[b, 0] == 0] {
        buf_cstr[b, "nothing in this file"];
    };
    buf_cstr[b, ")\n"];
}
