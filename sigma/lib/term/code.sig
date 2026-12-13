/*
 * term/code — a code view (after opentui's CodeRenderable): owned text,
 * highlighted by term::highlight, drawn with a term::gutter (line numbers,
 * signs, per-line colors, diagnostics underlined in their severity's color
 * with the message after the line), byte-range marks (changed words,
 * search hits), wrapping (none / char / word),
 * vertical and horizontal scrolling, a cursor line and a byte selection.
 * Text may arrive in pieces (append[] while streaming): only the changed
 * tail is re-indexed, and highlighting reruns lazily at the next draw.
 *
 *   mut cv   = code::code_new[65536, 4096];   // initial room: bytes, lines (both grow)
 *   expr c   = addr[cv];
 *   c.set_lang[highlight::lang_for["sig"]];
 *   c.set_text[src];
 *   c.gutter_ptr[].diagnostic[2, 4, 9, gutter::SEV_ERROR, "unknown name"];
 *   c.draw[b, 0, 0, 80, 24];
 */
mode[functional];
use[max, min from std::core::order];
use[term::screen];
use[term::text];
use[term::highlight];
use[term::gutter];
use[alloc, grow, next_cap, put, put_byte, word from term::heapbuf];

store CodeView {
    mut bytes:        i64;
    mut cap:          i64;
    mut len:          i64;
    mut starts:       i64; // byte offset each line starts at
    mut line_cap:     i64;
    mut n_lines:      i64;
    mut spans:        highlight::Spans;
    mut lang:         highlight::Lang;
    mut theme:        highlight::Theme;
    mut lexed:        bool;
    mut gut:          gutter::Gutter;
    mut gutter_on:    bool;
    mut wrap:         i64;
    mut top:          i64; // first source line shown
    mut left:         i64; // columns scrolled right (WRAP_NONE)
    mut tab_w:        i64;
    mut fore:         i64;
    mut back:         i64;
    mut cursor:       i64; // cursor line (-1: none)
    mut cursor_bg:    i64;
    mut sel_a:        i64;
    mut sel_b:        i64;
    mut sel_bg:       i64;
    mut marks:        i64;
    mut n_marks:      i64;
    mut mark_cap:     i64;
    mut inline_msgs:  bool;
    mut highlight_on: bool;

    op text[self: noescape ptr[CodeView]] return[str] {
        @unsafe { return view[bitcast[self.bytes, ptr[u8]], self.len] as str; }
    }

    op set_text[self: noescape ptr[CodeView], s: str] {
        set self.n_marks = 0;
        set self.len     = 0;
        set self.n_lines = 1;
        put[self.starts, 0, 0];
        set self.top  = 0;
        set self.left = 0;
        self.append[s];
    }

    // Add text at the end (streaming); keeps the scroll position.
    op append[self: noescape ptr[CodeView], s: str] {
        expr n = s.len as i64;
        if[self.len + n > self.cap] {
            expr nc        = next_cap[self.cap, self.len + n];
            set self.bytes = grow[self.bytes, self.len, nc];
            set self.cap   = nc;
        };
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            expr c = s[i] as i64;
            put_byte[self.bytes, self.len, c];
            set self.len += 1;
            if[c == 10] {
                if[self.n_lines >= self.line_cap] {
                    expr lc           = next_cap[self.line_cap, self.n_lines + 1];
                    set self.starts   = grow[self.starts, self.n_lines * 8, lc * 8];
                    set self.line_cap = lc;
                };
                put[self.starts, self.n_lines, self.len];
                set self.n_lines += 1;
            };
        };
        set self.lexed = false;
    }

    op clear[self: noescape ptr[CodeView]] { self.set_text[""]; }

    op line_count[self: noescape ptr[CodeView]] return[i64] { return self.n_lines; }

    op line_start[self: noescape ptr[CodeView], line: i64] return[i64] {
        if[line <= 0] { return 0; };
        if[line >= self.n_lines] { return self.len; };
        return word[self.starts, line];
    }

    // the end of a line, its newline excluded
    op line_stop[self: noescape ptr[CodeView], line: i64] return[i64] {
        if[line + 1 >= self.n_lines] { return self.len; };
        return word[self.starts, line + 1] - 1;
    }

    op line_text[self: noescape ptr[CodeView], line: i64] return[str] {
        @unsafe {
            if[line < 0 || line >= self.n_lines] { return ""; };
            expr a = self.line_start[line];
            return view[bitcast[self.bytes + a, ptr[u8]], self.line_stop[line] - a] as str;
        }
    }

    op set_lang[self: noescape ptr[CodeView], l: highlight::Lang] { set self.lang = l; set self.lexed = false; }
    op set_theme[self: noescape ptr[CodeView], t: highlight::Theme] { set self.theme = t; }
    op set_highlight[self: noescape ptr[CodeView], on: bool] { set self.highlight_on = on; }
    // spans from elsewhere (a language server, another lexer): turns the built-in lexer off
    op spans_ptr[self: noescape ptr[CodeView]] return[ptr[highlight::Spans]] {
        set self.lexed = true; set self.highlight_on = false;
        return addr[self.spans];
    }
    op gutter_ptr[self: noescape ptr[CodeView]] return[ptr[gutter::Gutter]] { return addr[self.gut]; }
    op show_gutter[self: noescape ptr[CodeView], on: bool] { set self.gutter_on = on; }
    op set_wrap[self: noescape ptr[CodeView], m: i64] { set self.wrap = m; }
    op set_colors[self: noescape ptr[CodeView], fg: i64, bg: i64] { set self.fore = fg; set self.back = bg; }
    op set_tab_width[self: noescape ptr[CodeView], n: i64] { set self.tab_w = max[n, 1]; }
    op set_cursor[self: noescape ptr[CodeView], line: i64, bg: i64] {
        set self.cursor = line; set self.cursor_bg = bg; self.gut.set_current[line];
    }
    /*
     * A background over bytes [a, b) of the text (above line colors, below
     * the selection): changed words in a diff, search hits. Marks are kept
     * sorted by start as they are added in order.
     */
    op mark[self: noescape ptr[CodeView], a: i64, b: i64, bg: i64] {
        if[b <= a] { return; };
        if[self.n_marks >= self.mark_cap] {
            expr mc           = next_cap[self.mark_cap, self.n_marks + 1];
            set self.marks    = grow[self.marks, self.mark_cap * 24, mc * 24];
            set self.mark_cap = mc;
        };
        put[self.marks, self.n_marks * 3, a];
        put[self.marks, self.n_marks * 3 + 1, b];
        put[self.marks, self.n_marks * 3 + 2, bg];
        set self.n_marks += 1;
    }
    op clear_marks[self: noescape ptr[CodeView]] { set self.n_marks = 0; }
    op mark_count[self: noescape ptr[CodeView]] return[i64] { return self.n_marks; }
    op mark_start[self: noescape ptr[CodeView], k: i64] return[i64] { return word[self.marks, k * 3]; }
    op mark_end[self: noescape ptr[CodeView], k: i64] return[i64] { return word[self.marks, k * 3 + 1]; }

    // the mark background at byte q (screen::TRANSPARENT: none)
    op mark_at[self: noescape ptr[CodeView], q: i64] return[i64] {
        mut lo: i64 = 0;
        mut hi      = self.n_marks;
        limit[lo < hi] {
            expr mid = (lo + hi) / 2;
            if[word[self.marks, mid * 3 + 1] <= q] { set lo = mid + 1; } else { set hi = mid; };
        };
        if[lo < self.n_marks && word[self.marks, lo * 3] <= q] { return word[self.marks, lo * 3 + 2]; };
        return screen::TRANSPARENT;
    }

    op select[self: noescape ptr[CodeView], a: i64, b: i64, bg: i64] {
        set self.sel_a = min[a, b]; set self.sel_b = max[a, b]; set self.sel_bg = bg;
    }
    // show each line's first diagnostic message after its text
    op inline_messages[self: noescape ptr[CodeView], on: bool] { set self.inline_msgs = on; }

    op scroll_to[
        self: noescape ptr[CodeView],
        line: i64,
    ] { set self.top = min[max[line, 0], max[self.n_lines - 1, 0]]; }
    op scroll_by[self: noescape ptr[CodeView], d: i64] { self.scroll_to[self.top + d]; }
    op scroll_left[self: noescape ptr[CodeView], cols: i64] { set self.left = max[cols, 0]; }

    // keep `line` inside a view `rows` tall (no wrapping assumed)
    op reveal[self: noescape ptr[CodeView], line: i64, rows: i64] {
        if[line < self.top] { self.scroll_to[line]; };
        if[line >= self.top + rows] { self.scroll_to[line - rows + 1]; };
    }

    // follow the end, as a log or a streaming answer does, for a view `rows` tall
    op follow[self: noescape ptr[CodeView], rows: i64] { self.scroll_to[self.n_lines - rows]; }

    // the gutter's width (0 when hidden)
    op gutter_width[self: noescape ptr[CodeView]] return[i64] {
        if[!self.gutter_on] { return 0; };
        return self.gut.width[self.n_lines];
    }

    // visual rows of `line` at content width `cols`
    op rows_of[self: noescape ptr[CodeView], line: i64, cols: i64] return[i64] {
        return text::line_count[self.text[], self.line_start[line], self.line_stop[line], cols, self.wrap];
    }

    // all visual rows when drawn `width` columns wide
    op total_rows[self: noescape ptr[CodeView], width: i64] return[i64] {
        expr cols  = max[width - self.gutter_width[], 1];
        mut n: i64 = 0;
        mut l: i64 = 0;
        limit[l < self.n_lines][l += 1] { set n += self.rows_of[l, cols]; };
        return n;
    }

    // Draw into (x, y, w, h); returns rows drawn.
    op draw[
        self: noescape ptr[CodeView],
        dst: noescape ptr[screen::buffer],
        x: i64,
        y: i64,
        w: i64,
        h: i64,
    ] return[i64] {
        if[!self.lexed] {
            if[self.highlight_on] {
                expr lp = addr[self.lang];
                highlight::lex[lp, self.text[], addr[self.spans]];
            } else {
                self.spans.clear[];
            };
            set self.lexed = true;
        };
        expr gw   = self.gutter_width[];
        expr cols = max[w - gw, 1];
        dst.push_scissor[x, y, w, h];
        if[self.back != screen::TRANSPARENT] { dst.fill_rect[x, y, w, h, self.back]; };
        mut row: i64 = 0;
        mut line     = self.top;
        limit[row < h && line < self.n_lines][line += 1] {
            set row += draw_line[self, dst, x, y + row, gw, cols, h - row, line];
        };
        dst.pop_scissor[];
        return row;
    }
}

func code_new[text_cap: i64, line_cap: i64] return[CodeView] {
    expr lc = max[line_cap, 1];
    expr cv = CodeView[
        bytes = alloc[text_cap],
        cap = max[text_cap, 0],
        len = 0,
        starts = alloc[lc * 8],
        line_cap = lc,
        n_lines = 1,
        spans = highlight::spans_new[max[text_cap / 2, 64]],
        lang = highlight::lang_plain[],
        theme = highlight::theme_default[],
        lexed = false,
        gut = gutter::gutter_new[],
        gutter_on = true,
        wrap = text::WRAP_NONE,
        top = 0,
        left = 0,
        tab_w = 4,
        fore = screen::default_fg[],
        back = screen::TRANSPARENT,
        cursor = 0 - 1,
        cursor_bg = screen::indexed[236],
        sel_a = 0,
        sel_b = 0,
        sel_bg = screen::indexed[24],
        marks = alloc[16 * 24],
        n_marks = 0,
        mark_cap = 16,
        inline_msgs = true,
        highlight_on = true,
    ];
    put[cv.starts, 0, 0];
    return cv;
}

/*
 * Draw `line` from row y on, at most `room` rows; returns the rows used.
 * Each cluster takes the theme's style for its span's group; tabs advance
 * to the next stop; diagnostics underline their ranges.
 */
private func draw_line[
    v: noescape ptr[CodeView],
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    gw: i64,
    cols: i64,
    room: i64,
    line: i64,
] return[i64] {
    expr s     = v.text[];
    expr start = v.line_start[line];
    expr stop  = v.line_stop[line];
    expr gp    = addr[v.gut];
    mut bg     = v.back;
    expr lb    = gp.line_bg[line];
    if[lb != screen::TRANSPARENT] { set bg = lb; };
    if[line == v.cursor] { set bg = v.cursor_bg; };
    expr has_diag      = gp.worst[line] > 0;
    expr plain_fg      = gp.line_fg[line];
    mut row: i64       = 0;
    mut p              = start;
    mut used_last: i64 = 0;
    limit[row < room] {
        expr cx = x + gw;
        if[v.gutter_on] { gp.draw_row[dst, x, y + row, gw, line, row == 0]; };
        if[bg != v.back] { dst.fill_rect[cx, y + row, cols, 1, bg]; };
        expr e  = text::break_line[s, p, stop, cols, v.wrap];
        mut col = 0 - v.left;
        if[v.wrap != text::WRAP_NONE] { set col = 0; };
        mut q = p;
        limit[q < e] {
            expr c = s[q] as i64;
            if[c == 9] {
                set col = (col / v.tab_w + 1) * v.tab_w;
                set q += 1;
                continue;
            };
            expr ce = text::cluster_end[s, q];
            expr cw = text::cluster_width[s, q, ce];
            if[col >= 0 && cw > 0] {
                expr g   = v.spans.at[q];
                mut fg   = v.theme.fg_of[g];
                mut attr = v.theme.attr_of[g];
                mut cbg  = bg;
                expr gbg = v.theme.bg_of[g];
                if[gbg != screen::TRANSPARENT] { set cbg = gbg; };
                if[g == highlight::G_NONE] { set fg = v.fore; set attr = 0; };
                if[plain_fg != screen::TRANSPARENT] { set fg = plain_fg; set attr = 0; set cbg = bg; };
                if[v.n_marks > 0] {
                    expr mb = v.mark_at[q];
                    if[mb != screen::TRANSPARENT] { set cbg = mb; };
                };
                if[v.sel_b > v.sel_a && q >= v.sel_a && q < v.sel_b] { set cbg = v.sel_bg; };
                if[has_diag] {
                    expr sev = gp.severity_at[line, q - start, stop - start];
                    if[sev > 0] {
                        set attr = attr | screen::ATTR_UNDERLINE;
                        set fg   = gutter::severity_color[sev];
                    };
                };
                if[col + cw <= cols] {
                    dst.draw_text[cx + col, y + row, s[(q as u64) until (ce as u64)], fg, cbg, attr];
                };
            };
            set col += cw;
            set q = ce;
        };
        set used_last = col;
        set row += 1;
        expr nq = text::next_line_start[s, e, stop, v.wrap];
        if[nq >= stop || nq <= p] { break; };
        set p = nq;
    };
    // the line's first diagnostic message after its last row, when it fits
    if[has_diag && v.inline_msgs] {
        expr k    = gp.worst_index[line];
        expr msg  = gp.diag_message[k];
        expr from = used_last + 2;
        if[from < cols && msg.len > 0] {
            expr sev = gp.diag_severity[k];
            dst.push_scissor[x + gw + from, y + row - 1, cols - from, 1];
            dst.draw_text[x + gw + from, y + row - 1, msg, gutter::severity_color[sev], bg, screen::ATTR_ITALIC];
            dst.pop_scissor[];
        };
    };
    return row;
}
