/*
 * zork/zork — the Zork diagnostic protocol's entry point (book ch. 23).
 *
 *   zork_init[]                                   once, before any report
 *   zork_add_source[path, text, len] -> id        (zork/sources)
 *   zork_note / zork_ref / zork_symbol / ...      context (zork/context)
 *   zork_report[phase, code, msg, src, pos]       render to stderr, count it
 *   zork_error_count[] / zork_warning_count[]
 *
 * Phases are protocol ids shared by every tool that speaks Zork; the compiler's
 * PH_* constants (compiler/core/defs.sig) carry the same values.
 *
 *   1 Lexer  2 Parse  3 Semantic  4 Codegen  5 Driver  6 Warning  7 Runtime  8 Link
 *
 * A code is a domain letter and three digits (book Appendix A); a code whose
 * letter is W is a warning whatever the phase. src < 0 means no source.
 *
 * Reports are held, not printed at once, so repeats can be folded: every report
 * with the same code, message and note joins one group, printed once at
 * zork_flush[] with the places it occurred (file and line ranges), then a
 * single snippet and the explanation. The tool calls zork_flush[] before it
 * exits (and before it prints anything a held report should precede).
 */

use[ZORK_WIDTH from defs];
use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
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
    fe_alloc,
    fe_cstr_of,
    fe_exit,
    fe_perm_begin,
    fe_perm_end,
    mem_eq,
    out_buf,
    write_file,
    from rt
];
use[
    zork_shown_path,
    zork_source_iface,
    zork_source_len,
    zork_source_name,
    zork_source_path,
    zork_source_text,
    zork_source_valid,
    zork_sources_init,
    from sigma::zork::sources
];
use[
    ctx_diag_clear,
    ctx_diag_edit_applicability,
    ctx_diag_edit_count,
    ctx_diag_edit_end,
    ctx_diag_edit_start,
    ctx_diag_edit_text,
    ctx_diag_note,
    ctx_diag_origin,
    zork_note,
    from sigma::zork::context
];
use[zork_cat_find, zork_cat_severity, zork_dom_banner, zork_tables_defer, zork_tables_init from sigma::zork::tables];
use[zork_flow, zork_pad from sigma::zork::rows];
use[zork_prose_on from sigma::zork::prose];
use[
    zh_about_found,
    zh_about_missing,
    zh_about_on,
    zh_about_related,
    zh_about_take,
    zh_links,
    zh_note,
    from sigma::zork::related
];
use[
    zork_gutter,
    zork_line_start,
    zork_render_arrow,
    zork_render_banner,
    zork_render_body,
    zork_render_json,
    from sigma::zork::render
];

const ZP_LEXER: i64    = 1;
const ZP_PARSE: i64    = 2;
const ZP_SEMANTIC: i64 = 3;
const ZP_CODEGEN: i64  = 4;
const ZP_DRIVER: i64   = 5;
const ZP_WARNING: i64  = 6;
const ZP_RUNTIME: i64  = 7;
const ZP_LINK: i64     = 8;

mut G_errors: i64   = 0;
mut G_warnings: i64 = 0;

// after this many errors Zork stops the tool: later errors mostly follow from
// earlier ones, and a screen of them hides the one that matters
mut G_max_errors: i64 = 20;

// may Zork draw with UTF-8 (box corners, the snippet marker)? The tool sets it
// from the locale; without it Zork keeps to ASCII
mut G_utf8: i64 = 0;

// output form: 0 human text, 1 JSON Lines (one result object per report)
mut G_format: i64 = 0;

// 0 off, 1 collect machine edits, 2 collect machine and maybe edits
mut G_fix_mode: i64    = 0;
const MAX_FIXES: i64   = 4096;
mut G_fix_rec: i64     = 0; // MAX_FIXES records of 5 fields
mut G_nfix: i64        = 0;
mut G_fix_applied: i64 = 0;

export func zork_set_utf8[on: i64] {
    set G_utf8 = on;
}

export func zork_set_format[on: i64] {
    set G_format = on;
}

export func zork_set_fix_mode[which: i64] {
    set G_fix_mode = which;
    if[which != 0 && G_fix_rec == 0] {
        set G_fix_rec = fe_alloc[MAX_FIXES *% 5 *% 8];
    };
}

export func zork_fix_enabled[] return[i64] {
    return G_fix_mode;
}

func zf_get[i: i64, k: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_fix_rec +% (i *% 5 +% k) *% 8, rawptr], i64];
    };
}

func zf_put[i: i64, k: i64, v: i64] {
    @unsafe {
        set deref[bitcast[G_fix_rec +% (i *% 5 +% k) *% 8, rawptr], i64] = v;
    };
}

// add one accepted edit, folding exact repeats
func zf_add[src: i64, start: i64, end: i64, text: i64, applicability: i64] {
    mut i: i64 = 0;
    limit[i < G_nfix][i +%= 1] {
        if[zf_get[i, 0] == src && zf_get[i, 1] == start && zf_get[i, 2] == end
            && zf_get[i, 4] == applicability && zk_same[zf_get[i, 3], text] == 1] {
            return;
        };
    };
    if[G_nfix >= MAX_FIXES] {
        return;
    };
    zf_put[G_nfix, 0, src];
    zf_put[G_nfix, 1, start];
    zf_put[G_nfix, 2, end];
    zf_put[G_nfix, 3, zk_copy[text]];
    zf_put[G_nfix, 4, applicability];
    set G_nfix += 1;
}

// copy this report's acceptable edits into the fix list, before the context clears
func zf_collect[src: i64] {
    if[G_fix_mode == 0 || zork_source_valid[src] == 0 || zork_source_iface[src] == 1 || zork_source_text[src] == 0] {
        return;
    };
    expr n     = ctx_diag_edit_count[];
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        expr app = ctx_diag_edit_applicability[i];
        guard[app < G_fix_mode] else { continue; };
        zf_add[src, ctx_diag_edit_start[i], ctx_diag_edit_end[i], cstr_addr[ctx_diag_edit_text[i]], app];
    };
}

// a packed line:column position as a byte offset in src, or -1
func zf_offset[src: i64, pos: i64] return[i64] {
    if[pos == 0] {
        return 0 -% 1;
    };
    expr line = pos >> 24;
    expr col  = pos & 16777215;
    if[col < 1] {
        return 0 -% 1;
    };
    expr k = zork_line_start[zork_source_text[src], zork_source_len[src], line];
    if[k < 0] {
        return 0 -% 1;
    };
    return k +% col -% 1;
}

// apply the collected edits, one source file at a time. Returns 0 when at
// least one edit was applied, 1 when there was nothing to apply, 2 when a
// write failed, and -1 when --fix was not requested.
export func zork_apply_fixes[] return[i64] {
    @unsafe {
        if[G_fix_mode == 0] {
            return 0 -% 1;
        };
        set G_fix_applied = 0;
        if[G_nfix == 0] {
            return 1;
        };
        mut used        = fe_alloc[G_nfix *% 8];
        mut failed: i64 = 0;
        mut src_i: i64  = 0;
        limit[src_i < G_nfix][src_i +%= 1] {
            guard[deref[bitcast[used +% src_i *% 8, rawptr], i64] == 0] else { continue; };
            expr src        = zf_get[src_i, 0];
            expr data       = zork_source_text[src];
            expr n          = zork_source_len[src];
            expr path: cstr = cstr_at[zork_source_path[src]];
            if[zork_source_valid[src] == 0 || zork_source_iface[src] == 1 || data == 0 || path == null] {
                set deref[bitcast[used +% src_i *% 8, rawptr], i64] = 1;
                continue;
            };
            // the indices of this source's edits, in source order
            expr idx       = fe_alloc[(G_nfix +% 1) *% 8];
            mut count: i64 = 0;
            mut cap: i64   = n +% 1;
            mut j: i64     = 0;
            limit[j < G_nfix][j +%= 1] {
                if[zf_get[j, 0] == src && deref[bitcast[used +% j *% 8, rawptr], i64] == 0] {
                    expr s = zf_offset[src, zf_get[j, 1]];
                    expr e = zf_offset[src, zf_get[j, 2]];
                    if[s >= 0 && e >= s && e <= n] {
                        set deref[bitcast[idx +% count *% 8, rawptr], i64] = j;
                        set count += 1;
                        expr text = zf_get[j, 3];
                        if[text != 0] {
                            set cap +%= cstr_len[cstr_at[text]];
                        };
                    };
                    set deref[bitcast[used +% j *% 8, rawptr], i64] = 1;
                };
            };
            // insertion sort by byte offset: applying high-to-low needs the order
            mut a: i64 = 0;
            limit[a < count][a +%= 1] {
                mut b: i64 = a;
                limit[b > 0] {
                    expr here = deref[bitcast[idx +% b *% 8, rawptr], i64];
                    expr prev = deref[bitcast[idx +% (b -% 1) *% 8, rawptr], i64];
                    if[zf_offset[src, zf_get[prev, 1]] <= zf_offset[src, zf_get[here, 1]]] {
                        break;
                    };
                    set deref[bitcast[idx +% b *% 8, rawptr], i64]        = prev;
                    set deref[bitcast[idx +% (b -% 1) *% 8, rawptr], i64] = here;
                    set b -= 1;
                };
            };
            expr out         = buf_new[cap];
            mut cursor: i64  = 0;
            mut changed: i64 = 0;
            set a            = 0;
            limit[a < count][a +%= 1] {
                expr k = deref[bitcast[idx +% a *% 8, rawptr], i64];
                expr s = zf_offset[src, zf_get[k, 1]];
                expr e = zf_offset[src, zf_get[k, 2]];
                guard[s >= cursor && e >= s && e <= n] else { continue; };
                if[s > cursor] {
                    buf_mem[out, data +% cursor, s -% cursor];
                };
                expr text = zf_get[k, 3];
                if[text != 0] {
                    buf_cstr[out, cstr_at[text]];
                };
                set cursor = e;
                set changed += 1;
            };
            if[changed == 0] {
                continue;
            };
            if[cursor < n] {
                buf_mem[out, data +% cursor, n -% cursor];
            };
            if[write_file[path, out] != 0] {
                set failed += 1;
            } else {
                set G_fix_applied +%= changed;
            };
        };
        if[failed > 0] {
            return 2;
        };
        if[G_fix_applied == 0] {
            return 1;
        };
        return 0;
    };
}

// the UTF-8 glyph, or its ASCII stand-in
func zk_glyph[utf8_text: cstr, ascii_text: cstr] return[cstr] {
    expr utf8: cstr  = utf8_text;
    expr ascii: cstr = ascii_text;
    if[G_utf8 == 1] {
        return utf8;
    };
    return ascii;
}

// set the error limit (0: no limit)
export func zork_set_max_errors[n: i64] {
    set G_max_errors = n;
}

export func zork_init[] {
    zork_flush[];
    zork_held_init[];
    zork_sources_init[];
    ctx_diag_clear[];
    zork_tables_init[];
    zork_tables_defer[];
    set G_errors         = 0;
    set G_warnings       = 0;
    set G_nfix           = 0;
    set G_fix_applied    = 0;
    set G_unique_total   = 0;
    set G_places_total   = 0;
    set G_child_unique   = 0;
    set G_child_places   = 0;
    set G_targets_failed = 0;
}

export func zork_error_count[] return[i64] {
    return G_errors;
}

// reports of any severity so far, never lowered (a tool tells a clean run
// from one that said something: sigc nit's result cache)
mut G_nreports: i64 = 0;

export func zork_report_total[] return[i64] {
    return G_nreports;
}

// codes a tool raised from warning to error (sigc nit's deny level)
mut G_deny: i64  = 0;
mut G_ndeny: i64 = 0;

export func zork_deny[code: i64] {
    if[G_deny == 0] {
        fe_perm_begin[];
        set G_deny = fe_alloc[256 *% 8];
        fe_perm_end[];
    };
    if[G_ndeny < 256 && zork_denied[code] == 0] {
        zk_put[G_deny, G_ndeny, code];
        set G_ndeny += 1;
    };
}

export func zork_denied[code: i64] return[i64] {
    mut i: i64 = 0;
    limit[i < G_ndeny][i +%= 1] {
        if[cstr_eq[zk_at[G_deny, i], cstr_at[code]] == 1] {
            return 1;
        };
    };
    return 0;
}

// 1 when the code is a warning: a W code, or a library code its catalog row
// (`@zork code[CODE, warning, ...]`, book 23.21) declares one
export func zork_is_warning[code: i64] return[i64] {
    if[zork_denied[code] == 1] {
        return 0;
    };
    if[byte_of[code] == 87] {
        return 1;
    };
    expr i = zork_cat_find[code];
    if[i >= 0 && zork_cat_severity[i] == 119] {
        return 1;
    };
    return 0;
}

// the banner for a report of code from phase: a library domain's own name
// when one claims the code, else the phase's
export func zork_banner_for[phase: i64, code: i64] return[i64] {
    expr d = zork_dom_banner[code];
    if[d != 0] {
        return d;
    };
    return zork_phase_name[phase];
}

export func zork_phase_name[phase: i64] return[i64] {
    if[phase == ZP_LEXER] {
        return cstr_addr["Lexer"];
    };
    if[phase == ZP_PARSE] {
        return cstr_addr["Parse"];
    };
    if[phase == ZP_SEMANTIC] {
        return cstr_addr["Semantic"];
    };
    if[phase == ZP_CODEGEN] {
        return cstr_addr["Codegen"];
    };
    if[phase == ZP_DRIVER] {
        return cstr_addr["Driver"];
    };
    if[phase == ZP_RUNTIME] {
        return cstr_addr["Runtime"];
    };
    if[phase == ZP_LINK] {
        return cstr_addr["Link"];
    };
    return cstr_addr["Warning"];
}

// ── held reports ────────────────────────────────────────────────────────

const MAX_GROUPS: i64 = 4096;
const MAX_PLACES: i64 = 65536;

// per group (MAX_GROUPS slots each)
mut G_g_code: i64        = 0; // code (C string, copied)
mut G_g_msg: i64         = 0; // message (C string, copied)
mut G_g_note: i64        = 0; // context note (C string, copied) or 0
mut G_g_head: i64        = 0; // the banner line (buffer)
mut G_g_body: i64        = 0; // snippet and rows of the first place (buffer)
mut G_g_gutter: i64      = 0;
mut G_g_first: i64       = 0; // first place
mut G_g_last: i64        = 0; // last place
mut G_g_count: i64       = 0; // places
mut G_ngroups: i64       = 0;
mut G_nerror_groups: i64 = 0;
mut G_unique_total: i64  = 0; // error groups, across flushes
mut G_places_total: i64  = 0; // error places, across flushes

// per place (MAX_PLACES slots each): a linked list per group
mut G_p_src: i64   = 0;
mut G_p_pos: i64   = 0;
mut G_p_next: i64  = 0;
mut G_nplaces: i64 = 0;

// slot i of a table of i64
func zk_at[tab: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[tab +% i *% 8, rawptr], i64];
    };
}

func zk_put[tab: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[tab +% i *% 8, rawptr], i64] = v;
    };
}

export func zork_held_init[] {
    if[G_g_code == 0] {
        fe_perm_begin[];
        set G_g_code = fe_alloc[MAX_GROUPS *% 8];
        fe_perm_end[];
        set G_g_msg    = fe_alloc[MAX_GROUPS *% 8];
        set G_g_note   = fe_alloc[MAX_GROUPS *% 8];
        set G_g_head   = fe_alloc[MAX_GROUPS *% 8];
        set G_g_body   = fe_alloc[MAX_GROUPS *% 8];
        set G_g_gutter = fe_alloc[MAX_GROUPS *% 8];
        set G_g_first  = fe_alloc[MAX_GROUPS *% 8];
        set G_g_last   = fe_alloc[MAX_GROUPS *% 8];
        set G_g_count  = fe_alloc[MAX_GROUPS *% 8];
        set G_p_src    = fe_alloc[MAX_PLACES *% 8];
        set G_p_pos    = fe_alloc[MAX_PLACES *% 8];
        set G_p_next   = fe_alloc[MAX_PLACES *% 8];
    };
    set G_ngroups       = 0;
    set G_nerror_groups = 0;
    set G_nplaces       = 0;
}

func zk_copy[s: i64] return[i64] {
    if[s == 0] {
        return 0;
    };
    return fe_cstr_of[s, cstr_len[cstr_at[s]]];
}

func zk_same[a: i64, b: i64] return[i64] {
    if[a == 0 || b == 0] {
        if[a == b] {
            return 1;
        };
        return 0;
    };
    return cstr_eq[a, cstr_at[b]];
}

// the group with this code, message and note, or -1
func zk_find[code: i64, msg: i64, note: i64] return[i64] {
    mut g: i64 = 0;
    limit[g < G_ngroups][g +%= 1] {
        if[cstr_eq[zk_at[G_g_code, g], cstr_at[code]] == 1 && cstr_eq[zk_at[G_g_msg, g], cstr_at[msg]] == 1
            && zk_same[zk_at[G_g_note, g], note] == 1] {
            return g;
        };
    };
    return 0 -% 1;
}

// add a place to group g
func zk_place[g: i64, src: i64, pos: i64] {
    zk_put[G_g_count, g, zk_at[G_g_count, g] +% 1];
    if[G_nplaces >= MAX_PLACES] {
        return;
    };
    expr p        = G_nplaces;
    set G_nplaces = p +% 1;
    zk_put[G_p_src, p, src];
    zk_put[G_p_pos, p, pos];
    zk_put[G_p_next, p, 0 -% 1];
    expr last = zk_at[G_g_last, g];
    if[last < 0] {
        zk_put[G_g_first, g, p];
    } else {
        zk_put[G_p_next, last, p];
    };
    zk_put[G_g_last, g, p];
}

// `L33`, or `L33-36` for a run of lines
func zk_range[b: i64, lo: i64, hi: i64] {
    buf_byte[b, 76];
    buf_int[b, lo];
    if[hi != lo] {
        buf_byte[b, 45];
        buf_int[b, hi];
    };
}

// a source's path as shown
func zk_path[src: i64] return[cstr] {
    return zork_shown_path[zork_source_path[src]];
}

// one range in a places row, after ', ' or on a new line under indent when it
// would pass ZORK_WIDTH; returns the column after it
func zk_range_at[b: i64, lo: i64, hi: i64, first: i64, column: i64, indent: i64] return[i64] {
    expr r = buf_new[32];
    zk_range[r, lo, hi];
    mut col: i64 = column;
    if[first == 0] {
        if[col +% 2 +% buf_len[r] > ZORK_WIDTH] {
            buf_cstr[b, ",\n"];
            zork_pad[b, indent];
            set col = indent;
        } else {
            buf_cstr[b, ", "];
            set col +%= 2;
        };
    };
    buf_mem_buf[b, r];
    return col +% buf_len[r];
}

/*
 * the places of a group:
 *    --> 8 places in 3 files
 *        a.sig  L33-36
 *        b.sig  L17-18, L40
 */
func zk_places[b: i64, g: i64, gutter: i64] {
    expr files      = fe_alloc[zk_at[G_g_count, g] *% 8 +% 8];
    mut nfiles: i64 = 0;
    mut width: i64  = 0;
    mut p: i64      = zk_at[G_g_first, g];
    limit[p >= 0] {
        expr src      = zk_at[G_p_src, p];
        set p         = zk_at[G_p_next, p];
        mut seen: i64 = 0;
        mut k: i64    = 0;
        limit[k < nfiles][k +%= 1] {
            if[zk_at[files, k] == src] {
                set seen = 1;
            };
        };
        if[seen == 0] {
            zk_put[files, nfiles, src];
            set nfiles +%= 1;
            if[zork_source_valid[src] == 1 && cstr_len[zk_path[src]] > width] {
                set width = cstr_len[zk_path[src]];
            };
        };
    };
    zork_pad[b, gutter -% 2];
    buf_cstr[b, "--> "];
    buf_int[b, zk_at[G_g_count, g]];
    buf_cstr[b, " places"];
    if[nfiles > 1] {
        buf_cstr[b, " in "];
        buf_int[b, nfiles];
        buf_cstr[b, " files"];
    };
    buf_byte[b, 10];
    mut f: i64 = 0;
    limit[f < nfiles][f +%= 1] {
        expr src = zk_at[files, f];
        // the snippet below is the group's first place: its file is marked
        if[f == 0] {
            zork_pad[b, gutter];
            buf_cstr[b, zk_glyph["▸ ", "> "]];
        } else {
            zork_pad[b, gutter +% 2];
        };
        mut used: i64 = 0;
        if[zork_source_valid[src] == 1] {
            buf_cstr[b, zk_path[src]];
            set used = cstr_len[zk_path[src]];
        };
        zork_pad[b, width -% used +% 2];
        // the ranges wrap at ZORK_WIDTH, continued under the first
        mut indent: i64 = gutter +% 2 +% width +% 2;
        if[indent > ZORK_WIDTH -% 24] {
            // paths too long to keep a column: continue under the path
            set indent = gutter +% 4;
        };
        mut column: i64 = indent;
        mut lo: i64     = 0 -% 1;
        mut hi: i64     = 0 -% 1;
        mut first: i64  = 1;
        mut q: i64      = zk_at[G_g_first, g];
        limit[q >= 0] {
            expr line = zk_at[G_p_pos, q] >> 24;
            expr here = zk_at[G_p_src, q];
            set q     = zk_at[G_p_next, q];
            if[here != src || line == 0 || zork_source_iface[src] == 1] {
                // another file, an interface, or no line
            } elif[lo >= 0 && (line == hi || line == hi +% 1)] {
                set hi = line;
            } else {
                if[lo >= 0] {
                    set column = zk_range_at[b, lo, hi, first, column, indent];
                    set first  = 0;
                };
                set lo = line;
                set hi = line;
            };
        };
        if[lo >= 0] {
            set column = zk_range_at[b, lo, hi, first, column, indent];
        };
        buf_byte[b, 10];
    };
}

// ── the summary ─────────────────────────────────────────────────────────

// errors reported by build children (read back from their logs), and the
// targets that failed; each failed target also reports one D048 here, which
// the summary leaves out of the unique count (the target line covers it)
mut G_child_unique: i64   = 0;
mut G_child_places: i64   = 0;
mut G_targets_failed: i64 = 0;

// B2a: the totals a build driver sums over its sigc --build-query processes:
// 0 error groups, 1 places (across flushes), 2 child groups, 3 child places,
// 4 targets failed
export func zork_total[k: i64] return[i64] {
    if[k == 0] { return G_unique_total; };
    if[k == 1] { return G_places_total; };
    if[k == 2] { return G_child_unique; };
    if[k == 3] { return G_child_places; };
    return G_targets_failed;
}

export func zork_total_add[k: i64, v: i64] {
    if[k == 0] { set G_unique_total +%= v; }
    elif[k == 1] { set G_places_total +%= v; }
    elif[k == 2] { set G_child_unique +%= v; }
    elif[k == 3] { set G_child_places +%= v; }
    else { set G_targets_failed +%= v; };
}

export func zork_target_failed[unique: i64, places: i64] {
    set G_child_unique += unique;
    set G_child_places += places;
    set G_targets_failed += 1;
}

func zk_count[b: i64, n: i64, one_text: cstr, many_text: cstr] {
    buf_int[b, n];
    buf_byte[b, 32];
    if[n == 1] {
        buf_cstr[b, one_text];
    } else {
        buf_cstr[b, many_text];
    };
}

/*
 * the closing box, when there is more to say than the reports themselves:
 *
 *   ╭─ Zork ───────────────────────────────────────╮
 *   │ 20 unique errors across 87 locations         │
 *   │ 3 build targets affected                     │
 *   │ stopped after 20 unique errors: fix these    │
 *   │ first, later errors often follow from them   │
 *   ╰──────────────────────────────────────────────╯
 *
 * The first line is also what a build parent reads back from a child's log.
 */
// B2a: a build query process leaves the closing summary to the driver's last query
mut G_no_summary: i64 = 0;

export func zork_set_no_summary[on: i64] {
    set G_no_summary = on;
}

const BOX_LINES: i64 = 32;

export func zork_summary[stopped: i64] {
    if[G_format == 1 || G_no_summary == 1] {
        return;
    };
    mut unique: i64 = G_child_unique;
    mut places: i64 = G_child_places;
    set unique +%= G_unique_total -% G_targets_failed;
    set places +%= G_places_total -% G_targets_failed;
    if[unique <= 0 && G_targets_failed == 0] {
        return;
    };
    // in prose mode the box also says which errors share a name
    expr links = buf_new[256];
    if[zork_prose_on[] == 1] {
        zh_links[links];
    };
    if[stopped == 0 && G_targets_failed == 0 && places <= unique && buf_len[links] == 0] {
        return;
    };
    expr lines = fe_alloc[BOX_LINES *% 8];
    mut n: i64 = 0;
    expr l1    = buf_new[64];
    zk_count[l1, unique, "unique error", "unique errors"];
    buf_cstr[l1, " across "];
    zk_count[l1, places, "location", "locations"];
    zk_put[lines, n, l1];
    set n +%= 1;
    if[G_targets_failed > 0] {
        expr l2 = buf_new[48];
        zk_count[l2, G_targets_failed, "build target affected", "build targets affected"];
        zk_put[lines, n, l2];
        set n +%= 1;
    };
    if[stopped == 1] {
        expr l3 = buf_new[48];
        buf_cstr[l3, "stopped after "];
        zk_count[l3, G_max_errors, "unique error: fix this", "unique errors: fix these"];
        zk_put[lines, n, l3];
        set n +%= 1;
        expr l4 = buf_new[48];
        buf_cstr[l4, "first, later errors often follow from them"];
        zk_put[lines, n, l4];
        set n +%= 1;
    };
    if[buf_len[links] > 0] {
        // wrapped at the box's widest, one buffer per line
        expr d     = buf_data[links];
        expr e     = buf_len[links];
        mut p: i64 = 0;
        limit[p < e && n < BOX_LINES] {
            mut q: i64 = e;
            if[e -% p > ZORK_WIDTH -% 4] {
                set q = p +% ZORK_WIDTH -% 4;
                limit[q > p && byte_of[d +% q] != 32][q -%= 1] {};
                if[q == p] {
                    // one word longer than the box: kept whole
                    set q = p +% 1;
                    limit[q < e && byte_of[d +% q] != 32][q +%= 1] {};
                };
            };
            expr l = buf_new[ZORK_WIDTH];
            buf_mem[l, d +% p, q -% p];
            zk_put[lines, n, l];
            set n +%= 1;
            set p = q +% 1;
        };
    };
    mut inner: i64 = 40;
    mut i: i64     = 0;
    limit[i < n][i +%= 1] {
        if[buf_len[zk_at[lines, i]] > inner] {
            set inner = buf_len[zk_at[lines, i]];
        };
    };
    expr b = buf_new[512];
    // ╭─ Zork ──…──╮  (inner + 2 columns between the corners)
    buf_cstr[b, zk_glyph["╭─ Zork ", "+- Zork "]];
    zk_rule[b, inner +% 2 -% 7];
    buf_cstr[b, zk_glyph["╮\n", "+\n"]];
    set i = 0;
    limit[i < n][i +%= 1] {
        expr l = zk_at[lines, i];
        buf_cstr[b, zk_glyph["│ ", "| "]];
        buf_mem_buf[b, l];
        zork_pad[b, inner -% buf_len[l]];
        buf_cstr[b, zk_glyph[" │\n", " |\n"]];
    };
    buf_cstr[b, zk_glyph["╰", "+"]];
    zk_rule[b, inner +% 2];
    buf_cstr[b, zk_glyph["╯\n", "+\n"]];
    out_buf[2, b];
}

func zk_rule[b: i64, n: i64] {
    mut i: i64 = 0;
    limit[i < n][i +%= 1] {
        buf_cstr[b, zk_glyph["─", "-"]];
    };
}

/*
 * the end of the tool: every held report, then the summary
 * forget the held warnings (errors stay): a driver that hands each module to
 * a unit compile calls this once its own discovery pass is done, since every
 * unit reports its file's warnings again (their places stay allocated, unused)
 */
export func zork_drop_warnings[] {
    if[G_g_code == 0] {
        return;
    };
    mut out: i64 = 0;
    mut g: i64   = 0;
    limit[g < G_ngroups][g +%= 1] {
        if[zork_is_warning[zk_at[G_g_code, g]] == 1] {
            set G_warnings -= zk_at[G_g_count, g];
        } else {
            if[out != g] {
                zk_put[G_g_code, out, zk_at[G_g_code, g]];
                zk_put[G_g_msg, out, zk_at[G_g_msg, g]];
                zk_put[G_g_note, out, zk_at[G_g_note, g]];
                zk_put[G_g_head, out, zk_at[G_g_head, g]];
                zk_put[G_g_body, out, zk_at[G_g_body, g]];
                zk_put[G_g_gutter, out, zk_at[G_g_gutter, g]];
                zk_put[G_g_first, out, zk_at[G_g_first, g]];
                zk_put[G_g_last, out, zk_at[G_g_last, g]];
                zk_put[G_g_count, out, zk_at[G_g_count, g]];
            };
            set out = out +% 1;
        };
    };
    set G_ngroups = out;
    if[G_warnings < 0] {
        set G_warnings = 0;
    };
}

export func zork_finish[] {
    zork_flush[];
    if[zh_about_on[] == 1] {
        if[zh_about_found[] == 0] {
            expr m = buf_new[128];
            zh_about_missing[m];
            out_buf[2, m];
        };
        return;
    };
    zork_summary[0];
}

// before the compile region is released (driver: drv_release_compile): the
// held reports printed, and the tables a compile filled made again here
export func zork_detach[] {
    zork_flush[];
    set G_g_code = 0;
    zork_held_init[];
    zork_sources_init[];
}

// print every held report to stderr, in the order each was first reported
export func zork_flush[] {
    if[G_g_code == 0 || G_format == 1] {
        return;
    };
    mut g: i64 = 0;
    limit[g < G_ngroups][g +%= 1] {
        expr b     = buf_new[512];
        expr head  = zk_at[G_g_head, g];
        expr first = zk_at[G_g_first, g];
        if[zh_about_on[] == 1 && (first < 0 || zh_about_take[zk_at[G_g_code, g], zk_at[G_p_src, first], zk_at[G_p_pos, first]] == 0)] {
            continue;
        };
        buf_mem_buf[b, head];
        expr gutter = zk_at[G_g_gutter, g];
        if[zk_at[G_g_count, g] > 1] {
            zk_places[b, g, gutter];
        } elif[first >= 0 && zork_source_valid[zk_at[G_p_src, first]] == 1] {
            zork_render_arrow[b, zk_at[G_p_src, first], zk_at[G_p_pos, first], gutter];
        };
        buf_mem_buf[b, zk_at[G_g_body, g]];
        if[zh_about_on[] == 1] {
            zk_about_related[b, zk_at[G_g_code, g], gutter];
        };
        out_buf[2, b];
    };
    set G_ngroups       = 0;
    set G_nerror_groups = 0;
    set G_nplaces       = 0;
}

// `sig explain --about`: the other reports of the same name, as a paragraph
func zk_about_related[b: i64, code: i64, gutter: i64] {
    expr t = buf_new[128];
    zh_about_related[t, code];
    if[buf_len[t] == 0] {
        return;
    };
    buf_byte[t, 0];
    zork_pad[b, gutter];
    zork_flow[b, buf_data[t], gutter];
    buf_byte[b, 10];
}

func buf_mem_buf[b: i64, other: i64] {
    buf_mem[b, buf_data[other], buf_len[other]];
}

// `in the interface of std::alloc::allocator`: an interface position names
// the module's source file, but not a line in it
func zk_iface_note[src: i64] return[i64] {
    expr b = buf_new[128];
    buf_cstr[b, "in the interface of "];
    expr n = zork_source_name[src];
    if[n == 0] {
        buf_cstr[b, zork_shown_path[zork_source_path[src]]];
    } else {
        mut i: i64 = 0;
        limit[byte_of[n +% i] != 0][i +%= 1] {
            if[byte_of[n +% i] == 46] {
                buf_cstr[b, "::"];
            } else {
                buf_byte[b, byte_of[n +% i]];
            };
        };
    };
    return buf_cstr_copy[b];
}

// print one diagnostic to stderr and count it; clears the context
// fills a lasting cache: its allocations outlive the function being generated
export func zork_report[phase: i64, code_text: cstr, msg_text: cstr, src: i64, pos: i64] {
    fe_perm_begin[];
    zork_report_perm_in[phase, code_text, msg_text, src, pos];
    fe_perm_end[];
}

func zork_report_perm_in[phase: i64, code_text: cstr, msg_text: cstr, src: i64, pos: i64] {
    expr msg  = cstr_addr[msg_text];
    expr code = cstr_addr[code_text];
    if[G_g_code == 0] {
        zork_held_init[];
    };
    expr warn = zork_is_warning[code];
    set G_nreports += 1;
    if[warn == 1] {
        set G_warnings += 1;
    } else {
        set G_errors += 1;
    };
    // the reporting phase, not the code's letter, names the banner
    mut ph: i64 = phase;
    if[ctx_diag_origin[] != 0] {
        set ph = ctx_diag_origin[];
    };
    mut note = cstr_addr[ctx_diag_note[]];
    if[note == 0 && src >= 0 && zork_source_valid[src] == 1 && zork_source_iface[src] == 1] {
        set note = zk_iface_note[src];
        zork_note[cstr_at[note]];
    };
    zf_collect[src];
    zh_note[code, src, pos, 1 -% warn];
    // JSON Lines: each report is its own result object, never grouped
    if[G_format == 1] {
        if[warn == 0 && G_max_errors > 0 && G_nerror_groups >= G_max_errors] {
            ctx_diag_clear[];
            fe_exit[1];
        };
        expr jb = buf_new[1024];
        if[warn == 1] {
            zork_render_json[jb, zork_banner_for[ZP_WARNING, code], "warning", code, msg, src, pos];
        } else {
            zork_render_json[jb, zork_banner_for[ph, code], "error", code, msg, src, pos];
            set G_nerror_groups += 1;
            set G_unique_total += 1;
            set G_places_total += 1;
        };
        out_buf[2, jb];
        ctx_diag_clear[];
        return;
    };
    mut g: i64 = 0 -% 1;
    if[zh_about_on[] == 0] {
        // sig explain --about shows one place, with its own snippet
        set g = zk_find[code, msg, note];
    };
    if[g < 0 && warn == 0 && G_max_errors > 0 && G_nerror_groups >= G_max_errors] {
        // one error more than the limit: what is held is what matters
        ctx_diag_clear[];
        zork_flush[];
        zork_summary[1];
        fe_exit[1];
    };
    if[g < 0 && G_ngroups < MAX_GROUPS] {
        set g         = G_ngroups;
        set G_ngroups = g +% 1;
        zk_put[G_g_code, g, zk_copy[code]];
        zk_put[G_g_msg, g, zk_copy[msg]];
        zk_put[G_g_note, g, zk_copy[note]];
        zk_put[G_g_first, g, 0 -% 1];
        zk_put[G_g_last, g, 0 -% 1];
        zk_put[G_g_count, g, 0];
        expr gutter = zork_gutter[pos];
        zk_put[G_g_gutter, g, gutter];
        expr head = buf_new[128];
        if[warn == 1] {
            zork_render_banner[head, zork_banner_for[ZP_WARNING, code], "warning", code, msg];
        } else {
            zork_render_banner[head, zork_banner_for[ph, code], "error", code, msg];
            set G_nerror_groups += 1;
            set G_unique_total += 1;
        };
        zk_put[G_g_head, g, head];
        expr body = buf_new[256];
        zork_render_body[body, code, msg, src, pos, gutter];
        zk_put[G_g_body, g, body];
    };
    if[g >= 0] {
        zk_place[g, src, pos];
    };
    if[warn == 0] {
        set G_places_total += 1;
    };
    ctx_diag_clear[];
}
