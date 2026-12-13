/*
 * term/diff — a unified diff drawn unified or side by side (after
 * opentui's DiffRenderable), on top of term::code: file and hunk headers,
 * old / new line numbers, +/- signs, added / removed / context colors for
 * the text and the gutter, syntax highlighting of the code, and in the
 * split view removed and added lines paired row for row (the shorter side
 * padded with filler rows) with both sides scrolling together. Inside each
 * pair of removed / added lines the words that changed are marked (a token
 * LCS; a line with under a third of its words in common is left whole).
 *
 *   mut d  = diff::diff_new[262144];
 *   expr dv = addr[d];
 *   dv.set_lang[highlight::lang_for["sig"]];
 *   dv.set_diff[patch_text];
 *   dv.set_view[diff::VIEW_SPLIT];
 *   dv.draw[b, 0, 0, 120, 40];
 *   dv.added[], dv.removed[], dv.hunks[]
 */
mode[functional];
use[max, min from std::core::order];
use[term::screen];
use[term::text];
use[term::highlight];
use[term::gutter];
use[term::code];
use[alloc, grow, next_cap, put, put_byte, release, word from term::heapbuf];

const VIEW_UNIFIED: i64 = 0;
const VIEW_SPLIT: i64   = 1;

// row kinds
const R_CONTEXT: i64 = 0;
const R_ADDED: i64   = 1;
const R_REMOVED: i64 = 2;
const R_HUNK: i64    = 3; // @@ -a,b +c,d @@
const R_FILE: i64    = 4; // diff --git / --- / +++ / index ...
const R_NOTE: i64    = 5; // \ No newline at end of file

private const W_KIND: i64  = 0;
private const W_OLD: i64   = 1;
private const W_NEW: i64   = 2;
private const W_OFF: i64   = 3; // the text (after the +/-/space prefix)
private const W_LEN: i64   = 4;
private const W_LINE: i64  = 5; // the view line it was drawn on
private const W_WORDS: i64 = 6;

// lines longer than this many tokens are not diffed word by word
private const TOKEN_MAX: i64 = 256;

store Colors {
    mut added_bg:        i64;
    mut removed_bg:      i64;
    mut context_bg:      i64;
    mut added_num_bg:    i64;
    mut removed_num_bg:  i64;
    mut added_sign:      i64;
    mut removed_sign:    i64;
    mut hunk_fg:         i64;
    mut hunk_bg:         i64;
    mut file_fg:         i64;
    mut filler_bg:       i64;
    mut number_fg:       i64;
    mut added_word_bg:   i64; // the words that changed within a changed line
    mut removed_word_bg: i64;
}

func colors_default[] return[Colors] {
    return Colors[
        added_bg = screen::rgb[22, 48, 30],
        removed_bg = screen::rgb[56, 24, 28],
        context_bg = screen::TRANSPARENT,
        added_num_bg = screen::rgb[28, 66, 40],
        removed_num_bg = screen::rgb[76, 30, 36],
        added_sign = screen::indexed[114],
        removed_sign = screen::indexed[203],
        hunk_fg = screen::indexed[110],
        hunk_bg = screen::rgb[24, 32, 48],
        file_fg = screen::indexed[221],
        filler_bg = screen::rgb[30, 30, 30],
        number_fg = screen::indexed[243],
        added_word_bg = screen::rgb[40, 100, 56],
        removed_word_bg = screen::rgb[120, 40, 48],
    ];
}

store DiffView {
    mut src:        i64;
    mut src_len:    i64;
    mut src_cap:    i64;
    mut rowv:       i64;
    mut n_rows:     i64;
    mut n_added:    i64;
    mut n_removed:  i64;
    mut n_hunks:    i64;
    mut n_files:    i64;
    mut mode:       i64;
    mut left:       code::CodeView; // unified: the whole diff; split: the old side
    mut right:      code::CodeView; // split: the new side
    mut lang:       highlight::Lang;
    mut colors:     Colors;
    mut wrap:       i64;
    mut numbers:    bool;
    mut min_digits: i64;
    mut built:      bool;
    mut top:        i64;
    mut row_cap:    i64;
    mut words:      bool; // mark changed words in paired lines
    mut tok:        i64;  // scratch: token (start, end, changed) triples for both lines, then the LCS table
    mut tok_cap:    i64;

    // Parse a unified diff (git diff / diff -u output); the text is copied.
    op set_diff[self: noescape ptr[DiffView], patch: str] {
        expr n = patch.len as i64;
        if[n > self.src_cap] {
            release[self.src];
            set self.src     = alloc[n];
            set self.src_cap = n;
        };
        mut i: i64 = 0;
        limit[i < n][i += 1] { put_byte[self.src, i, patch[i] as i64]; };
        set self.src_len = n;
        parse[self];
        set self.built = false;
        set self.top   = 0;
    }

    op set_view[self: noescape ptr[DiffView], m: i64] { set self.mode = m; set self.built = false; }
    // highlight the words that changed inside paired removed / added lines (on by default)
    op word_diff[self: noescape ptr[DiffView], on: bool] { set self.words = on; set self.built = false; }
    op set_lang[self: noescape ptr[DiffView], l: highlight::Lang] { set self.lang = l; set self.built = false; }
    op set_colors[self: noescape ptr[DiffView], c: Colors] { set self.colors = c; set self.built = false; }
    op set_wrap[self: noescape ptr[DiffView], m: i64] { set self.wrap = m; set self.built = false; }
    op show_numbers[self: noescape ptr[DiffView], on: bool] { set self.numbers = on; set self.built = false; }
    // reserve this many digits (diffs given the same value line up)
    op set_min_digits[self: noescape ptr[DiffView], n: i64] { set self.min_digits = n; set self.built = false; }

    op rows[self: noescape ptr[DiffView]] return[i64] { return self.n_rows; }
    op row_kind[self: noescape ptr[DiffView], r: i64] return[i64] { return word[self.rowv, r * W_WORDS + W_KIND]; }
    // the row's old / new line number (0: none)
    op row_old[self: noescape ptr[DiffView], r: i64] return[i64] { return word[self.rowv, r * W_WORDS + W_OLD]; }
    op row_new[self: noescape ptr[DiffView], r: i64] return[i64] { return word[self.rowv, r * W_WORDS + W_NEW]; }
    op row_text[self: noescape ptr[DiffView], r: i64] return[str] {
        @unsafe {
            return view[
                bitcast[
                    self.src + word[self.rowv, r * W_WORDS + W_OFF],
                    ptr[u8],
                ],
                word[self.rowv, r * W_WORDS + W_LEN],
            ] as str;
        }
    }
    op added[self: noescape ptr[DiffView]] return[i64] { return self.n_added; }
    op removed[self: noescape ptr[DiffView]] return[i64] { return self.n_removed; }
    op hunks[self: noescape ptr[DiffView]] return[i64] { return self.n_hunks; }
    op files[self: noescape ptr[DiffView]] return[i64] { return self.n_files; }

    // the code view(s) after the last draw, to decorate further (diagnostics, a cursor)
    op left_ptr[self: noescape ptr[DiffView]] return[ptr[code::CodeView]] { ensure_built[self]; return addr[self.left]; }
    op right_ptr[self: noescape ptr[DiffView]] return[ptr[code::CodeView]] { ensure_built[self]; return addr[self.right]; }

    // the number of view lines (split: per side, both the same)
    op lines[self: noescape ptr[DiffView]] return[i64] { ensure_built[self]; return self.left.line_count[]; }

    op scroll_to[self: noescape ptr[DiffView], line: i64] {
        ensure_built[self];
        set self.top = min[max[line, 0], max[self.left.line_count[] - 1, 0]];
        self.left.scroll_to[self.top];
        self.right.scroll_to[self.top];
    }
    op scroll_by[self: noescape ptr[DiffView], d: i64] { self.scroll_to[self.top + d]; }

    // the view line of the next / previous hunk header from `line` (-1: none)
    op next_hunk[self: noescape ptr[DiffView], line: i64] return[i64] {
        ensure_built[self];
        expr gp    = self.left.gutter_ptr[];
        mut l: i64 = line + 1;
        limit[l < self.left.line_count[]][l += 1] {
            if[gp.line_fg[l] == self.colors.hunk_fg] { return l; };
        };
        return 0 - 1;
    }

    op draw[
        self: noescape ptr[DiffView],
        dst: noescape ptr[screen::buffer],
        x: i64,
        y: i64,
        w: i64,
        h: i64,
    ] return[i64] {
        ensure_built[self];
        if[self.mode == VIEW_SPLIT] {
            expr lw = w / 2;
            expr a  = self.left.draw[dst, x, y, lw, h];
            expr b  = self.right.draw[dst, x + lw, y, w - lw, h];
            return max[a, b];
        };
        return self.left.draw[dst, x, y, w, h];
    }
}

func diff_new[cap: i64] return[DiffView] {
    expr c = max[cap, 1];
    return DiffView[
        src = alloc[c],
        src_len = 0,
        src_cap = c,
        rowv = alloc[64 * W_WORDS * 8],
        row_cap = 64,
        words = true,
        tok = alloc[1024 * 8],
        tok_cap = 1024,
        n_rows = 0,
        n_added = 0,
        n_removed = 0,
        n_hunks = 0,
        n_files = 0,
        mode = VIEW_UNIFIED,
        left = code::code_new[c, 256],
        right = code::code_new[c, 256],
        lang = highlight::lang_plain[],
        colors = colors_default[],
        wrap = text::WRAP_NONE,
        numbers = true,
        min_digits = 1,
        built = false,
        top = 0,
    ];
}

private func starts[s: str, i: i64, p: str] return[bool] {
    if[i + (p.len as i64) > (s.len as i64)] { return false; };
    mut k: i64 = 0;
    limit[k < (p.len as i64)][k += 1] { if[s[i + k] != p[k]] { return false; }; };
    return true;
}

// the number at s[i..], and where it ends
private func number_at[s: str, i: i64, out_end: noescape ptr[i64]] return[i64] {
    mut v: i64 = 0;
    mut p      = i;
    limit[p < (s.len as i64) && s[p] >= 48 && s[p] <= 57] { set v = v * 10 + (s[p] as i64 - 48); set p += 1; };
    set deref[out_end] = p;
    return v;
}

private func add_row[d: noescape ptr[DiffView], kind: i64, old: i64, new_no: i64, off: i64, len: i64] {
    if[d.n_rows >= d.row_cap] {
        expr rc       = next_cap[d.row_cap, d.n_rows + 1];
        set d.rowv    = grow[d.rowv, d.row_cap * W_WORDS * 8, rc * W_WORDS * 8];
        set d.row_cap = rc;
    };
    expr at = d.n_rows * W_WORDS;
    put[d.rowv, at + W_LINE, 0 - 1];
    put[d.rowv, at + W_KIND, kind];
    put[d.rowv, at + W_OLD, old];
    put[d.rowv, at + W_NEW, new_no];
    put[d.rowv, at + W_OFF, off];
    put[d.rowv, at + W_LEN, len];
    set d.n_rows += 1;
}

private func parse[d: noescape ptr[DiffView]] {
    @unsafe {
        expr s          = view[bitcast[d.src, ptr[u8]], d.src_len] as str;
        set d.n_rows    = 0; set d.n_added = 0; set d.n_removed = 0; set d.n_hunks = 0; set d.n_files = 0;
        mut old_no: i64 = 0;
        mut new_no: i64 = 0;
        mut in_hunk     = false;
        mut p: i64      = 0;
        limit[p < d.src_len] {
            mut e     = text::line_end[s, p];
            expr next = e + 1;
            if[e > p && s[e - 1] == 13] { set e -= 1; };
            expr len = e - p;
            if[starts[s, p, "@@"]] {
                // @@ -a[,b] +c[,d] @@
                mut q = p + 2;
                limit[q < e && s[q] != 45] { set q += 1; };
                mut end_at: i64 = 0;
                set old_no      = number_at[s, q + 1, addr[end_at]];
                set q           = end_at;
                limit[q < e && s[q] != 43] { set q += 1; };
                set new_no  = number_at[s, q + 1, addr[end_at]];
                set in_hunk = true;
                set d.n_hunks += 1;
                add_row[d, R_HUNK, 0, 0, p, len];
            } elif[starts[s, p, "diff "] || (!in_hunk && (starts[s, p, "--- "] || starts[s, p, "+++ "] || starts[s, p, "index "]))] {
                if[starts[s, p, "diff "] || (starts[s, p, "--- "] && (d.n_rows == 0 || word[d.rowv, (d.n_rows - 1) * W_WORDS + W_KIND] != R_FILE))] {
                    set d.n_files += 1;
                };
                set in_hunk = false;
                add_row[d, R_FILE, 0, 0, p, len];
            } elif[in_hunk && len > 0 && s[p] == 43] {
                add_row[d, R_ADDED, 0, new_no, p + 1, len - 1];
                set new_no += 1; set d.n_added += 1;
            } elif[in_hunk && len > 0 && s[p] == 45] {
                add_row[d, R_REMOVED, old_no, 0, p + 1, len - 1];
                set old_no += 1; set d.n_removed += 1;
            } elif[in_hunk && len > 0 && s[p] == 92] {
                add_row[d, R_NOTE, 0, 0, p, len];
            } elif[in_hunk && (len == 0 || s[p] == 32)] {
                expr skip = min[len, 1];
                add_row[d, R_CONTEXT, old_no, new_no, p + skip, len - skip];
                set old_no += 1; set new_no += 1;
            } else {
                // text outside the diff proper (commit message, stat lines)
                set in_hunk = false;
                add_row[d, R_FILE, 0, 0, p, len];
            };
            set p = next;
        };
    }
}

private func setup_view[d: noescape ptr[DiffView], v: noescape ptr[code::CodeView]] {
    v.clear[];
    v.set_lang[d.lang];
    v.set_wrap[d.wrap];
    expr gp = v.gutter_ptr[];
    gp.clear_decorations[];
    gp.clear_diagnostics[];
    gp.show_numbers[d.numbers];
    gp.reserve_signs[true];
    gp.set_min_digits[d.min_digits];
    gp.set_colors[d.colors.number_fg, screen::TRANSPARENT, d.colors.number_fg];
}

// one view line for row r on a side; side 0 old numbers, 1 new, 2 unified
private func emit[
    d: noescape ptr[DiffView],
    v: noescape ptr[code::CodeView],
    nth: noescape ptr[i64],
    r: i64,
    side: i64,
] {
    if[deref[nth] > 0] { v.append["\n"]; };
    set deref[nth] += 1;
    expr l    = v.line_count[] - 1;
    expr kind = d.row_kind[r];
    put[d.rowv, r * W_WORDS + W_LINE, l];
    v.append[d.row_text[r]];
    expr gp = v.gutter_ptr[];
    expr c  = d.colors;
    if[kind == R_HUNK || kind == R_FILE || kind == R_NOTE] {
        gp.hide_number[l];
        if[kind == R_HUNK] { gp.text_color[l, c.hunk_fg]; gp.line_color[l, c.hunk_bg]; };
        if[kind == R_FILE] { gp.text_color[l, c.file_fg]; };
        if[kind == R_NOTE] { gp.text_color[l, c.number_fg]; };
        return;
    };
    if[kind == R_ADDED] {
        gp.number_for[l, d.row_new[r]];
        gp.sign[l, 43, c.added_sign];
        gp.line_color[l, c.added_bg];
        gp.number_bg[l, c.added_num_bg];
    } elif[kind == R_REMOVED] {
        gp.number_for[l, d.row_old[r]];
        gp.sign[l, 45, c.removed_sign];
        gp.line_color[l, c.removed_bg];
        gp.number_bg[l, c.removed_num_bg];
    } else {
        if[side == 0] { gp.number_for[l, d.row_old[r]]; } else { gp.number_for[l, d.row_new[r]]; };
        if[c.context_bg != screen::TRANSPARENT] { gp.line_color[l, c.context_bg]; };
    };
}

private func filler[d: noescape ptr[DiffView], v: noescape ptr[code::CodeView], nth: noescape ptr[i64]] {
    if[deref[nth] > 0] { v.append["\n"]; };
    set deref[nth] += 1;
    expr l  = v.line_count[] - 1;
    expr gp = v.gutter_ptr[];
    gp.hide_number[l];
    gp.line_color[l, d.colors.filler_bg];
}

private func ensure_built[d: noescape ptr[DiffView]] {
    if[d.built] { return; };
    expr lp = addr[d.left];
    expr rp = addr[d.right];
    setup_view[d, lp];
    setup_view[d, rp];
    // the widest number either side shows, so both gutters match
    mut widest: i64 = 1;
    mut r: i64      = 0;
    limit[r < d.n_rows][r += 1] { set widest = max[widest, max[d.row_old[r], d.row_new[r]]]; };
    mut digits: i64 = 1;
    limit[widest >= 10] { set widest = widest / 10; set digits += 1; };
    mut nl: i64 = 0;
    mut nr: i64 = 0;
    lp.gutter_ptr[].fixed_digits[max[digits, d.min_digits]];
    rp.gutter_ptr[].fixed_digits[max[digits, d.min_digits]];
    if[d.mode != VIEW_SPLIT] {
        set r = 0;
        limit[r < d.n_rows][r += 1] {
            mut side = 1;
            if[d.row_kind[r] == R_REMOVED] { set side = 0; };
            emit[d, lp, addr[nl], r, side];
        };
    } else {
        set r = 0;
        limit[r < d.n_rows] {
            expr kind = d.row_kind[r];
            if[kind == R_REMOVED || kind == R_ADDED] {
                // a change block: removed lines then added ones, paired row for row
                mut a = r;
                limit[a < d.n_rows && d.row_kind[a] == R_REMOVED] { set a += 1; };
                mut b = a;
                limit[b < d.n_rows && d.row_kind[b] == R_ADDED] { set b += 1; };
                expr dels  = a - r;
                expr adds  = b - a;
                mut k: i64 = 0;
                limit[k < max[dels, adds]][k += 1] {
                    if[k < dels] { emit[d, lp, addr[nl], r + k, 0]; } else { filler[d, lp, addr[nl]]; };
                    if[k < adds] { emit[d, rp, addr[nr], a + k, 1]; } else { filler[d, rp, addr[nr]]; };
                };
                set r = b;
                continue;
            };
            emit[d, lp, addr[nl], r, 0];
            emit[d, rp, addr[nr], r, 1];
            set r += 1;
        };
    };
    if[d.words] {
        // the removed side first, then the added side, so each view's marks go in order
        mark_words[d, lp, rp, 0];
        mark_words[d, lp, rp, 1];
    };
    lp.scroll_to[d.top];
    rp.scroll_to[d.top];
    set d.built = true;
}

// ---- word diff -----------------------------------------------------------------------------------------

private func is_word_byte[c: i64] return[bool] {
    return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c >= 128;
}

// split s into tokens (words, space runs, single other bytes) at slot `base` of tok; returns the count
private func tokenize[d: noescape ptr[DiffView], s: str, base: i64] return[i64] {
    expr n     = s.len as i64;
    mut k: i64 = 0;
    mut i: i64 = 0;
    limit[i < n && k < TOKEN_MAX + 1] {
        mut j  = i + 1;
        expr c = s[i] as i64;
        if[is_word_byte[c]] {
            limit[j < n && is_word_byte[s[j] as i64]] { set j += 1; };
        } elif[c == 32 || c == 9] {
            limit[j < n && (s[j] == 32 || s[j] == 9)] { set j += 1; };
        };
        put[d.tok, (base + k) * 3, i];
        put[d.tok, (base + k) * 3 + 1, j];
        put[d.tok, (base + k) * 3 + 2, 1];
        set k += 1;
        set i = j;
    };
    return k;
}

private func tok_eq[d: noescape ptr[DiffView], a: str, i: i64, b: str, j: i64] return[bool] {
    expr a0 = word[d.tok, i * 3];
    expr a1 = word[d.tok, i * 3 + 1];
    expr b0 = word[d.tok, j * 3];
    expr b1 = word[d.tok, j * 3 + 1];
    if[a1 - a0 != b1 - b0] { return false; };
    mut k: i64 = 0;
    limit[k < a1 - a0][k += 1] { if[a[a0 + k] != b[b0 + k]] { return false; }; };
    return true;
}

/*
 * Token LCS of old line a and new line b: tokens left with changed = 1 are
 * the difference. Returns false when there is nothing worth marking (too
 * long, identical, or so different that the whole line is the change).
 */
private func diff_words[
    d: noescape ptr[DiffView],
    a: str,
    b: str,
    na_out: noescape ptr[i64],
    nb_out: noescape ptr[i64],
] return[bool] {
    // room for both token lists and the (na + 1) x (nb + 1) table
    expr need = (2 * (TOKEN_MAX + 1)) * 3 + (TOKEN_MAX + 2) * (TOKEN_MAX + 2);
    if[d.tok_cap < need] {
        release[d.tok];
        set d.tok     = alloc[need * 8];
        set d.tok_cap = need;
    };
    expr na           = tokenize[d, a, 0];
    expr nb           = tokenize[d, b, na];
    set deref[na_out] = na;
    set deref[nb_out] = nb;
    if[na > TOKEN_MAX || nb > TOKEN_MAX || na == 0 || nb == 0] { return false; };
    expr tbl   = d.tok + (na + nb) * 24;
    expr w     = nb + 1;
    mut i: i64 = na;
    limit[i >= 0][i -= 1] {
        mut j: i64 = nb;
        limit[j >= 0][j -= 1] {
            mut v: i64 = 0;
            if[i < na && j < nb] {
                if[tok_eq[d, a, i, b, na + j]] {
                    set v = word[tbl, (i + 1) * w + j + 1] + 1;
                } else {
                    set v = max[word[tbl, (i + 1) * w + j], word[tbl, i * w + j + 1]];
                };
            };
            put[tbl, i * w + j, v];
        };
    };
    expr common = word[tbl, 0];
    if[common == na && common == nb] { return false; };
    set i           = 0;
    mut j: i64      = 0;
    mut shared: i64 = 0; // tokens in common that are not spaces
    limit[i < na && j < nb] {
        if[tok_eq[d, a, i, b, na + j]] {
            put[d.tok, i * 3 + 2, 0];
            put[d.tok, (na + j) * 3 + 2, 0];
            expr c0 = a[word[d.tok, i * 3]];
            if[c0 != 32 && c0 != 9] { set shared += 1; };
            set i += 1; set j += 1;
        } elif[word[tbl, (i + 1) * w + j] >= word[tbl, i * w + j + 1]] {
            set i += 1;
        } else {
            set j += 1;
        };
    };
    // under a third of the words in common: the line was rewritten, not edited
    return shared * 3 >= max[words_in[d, a, 0, na], words_in[d, b, na, nb]];
}

private func words_in[d: noescape ptr[DiffView], s: str, first: i64, n: i64] return[i64] {
    mut w: i64 = 0;
    mut k: i64 = 0;
    limit[k < n][k += 1] {
        expr c = s[word[d.tok, (first + k) * 3]];
        if[c != 32 && c != 9] { set w += 1; };
    };
    return w;
}

// mark the changed tokens [first, first + n) of a line at byte `at` of view v; spaces between changes join them
private func mark_tokens[
    d: noescape ptr[DiffView],
    v: noescape ptr[code::CodeView],
    at: i64,
    first: i64,
    n: i64,
    bg: i64,
] {
    mut k: i64 = 0;
    limit[k < n] {
        if[word[d.tok, (first + k) * 3 + 2] == 0] { set k += 1; continue; };
        expr a = word[d.tok, (first + k) * 3];
        mut e  = k + 1;
        limit[e < n] {
            if[word[d.tok, (first + e) * 3 + 2] != 0] { set e += 1; continue; };
            // an unchanged space run between two changes
            expr s0 = word[d.tok, (first + e) * 3];
            expr s1 = word[d.tok, (first + e) * 3 + 1];
            if[e + 1 < n && word[d.tok, (first + e + 1) * 3 + 2] != 0 && s1 > s0 && is_space_tok[d, v, at, s0, s1]] {
                set e += 2;
                continue;
            };
            break;
        };
        v.mark[at + a, at + word[d.tok, (first + e - 1) * 3 + 1], bg];
        set k = e;
    };
}

private func is_space_tok[
    d: noescape ptr[DiffView],
    v: noescape ptr[code::CodeView],
    at: i64,
    s0: i64,
    s1: i64,
] return[bool] {
    expr t     = v.text[];
    mut i: i64 = at + s0;
    limit[i < at + s1][i += 1] { if[t[i] != 32 && t[i] != 9] { return false; }; };
    return true;
}

// pair each change block's removed and added lines and mark one side (0 removed, 1 added)
private func mark_words[
    d: noescape ptr[DiffView],
    lp: noescape ptr[code::CodeView],
    rp: noescape ptr[code::CodeView],
    side: i64,
] {
    mut v = lp;
    if[side == 1 && d.mode == VIEW_SPLIT] { set v = rp; };
    mut r: i64 = 0;
    limit[r < d.n_rows] {
        if[d.row_kind[r] != R_REMOVED] { set r += 1; continue; };
        mut a = r;
        limit[a < d.n_rows && d.row_kind[a] == R_REMOVED] { set a += 1; };
        mut b = a;
        limit[b < d.n_rows && d.row_kind[b] == R_ADDED] { set b += 1; };
        mut k: i64 = 0;
        limit[k < min[a - r, b - a]][k += 1] {
            expr old_r  = r + k;
            expr new_r  = a + k;
            mut na: i64 = 0;
            mut nb: i64 = 0;
            if[!diff_words[d, d.row_text[old_r], d.row_text[new_r], addr[na], addr[nb]]] { continue; };
            if[side == 0] {
                expr line = word[d.rowv, old_r * W_WORDS + W_LINE];
                mark_tokens[d, v, v.line_start[line], 0, na, d.colors.removed_word_bg];
            } else {
                expr line = word[d.rowv, new_r * W_WORDS + W_LINE];
                mark_tokens[d, v, v.line_start[line], na, nb, d.colors.added_word_bg];
            };
        };
        set r = b;
    };
}
