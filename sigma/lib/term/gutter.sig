/*
 * term/gutter — a line-number gutter with per-line colors, signs and
 * diagnostics (after opentui's LineNumberRenderable), for any view that
 * draws numbered lines (term::code, term::diff).
 *
 *   mut g   = gutter::gutter_new[];
 *   expr gp = addr[g];
 *   gp.sign[4, 43, screen::indexed[2]];                      // '+' on line 4
 *   gp.line_color[4, screen::rgb[20, 60, 20]];
 *   gp.diagnostic[9, 4, 10, gutter::SEV_ERROR, "unknown name"];
 *   expr w = gp.width[line_count];
 *   gp.draw_row[b, x, y, line, true];                        // one visual row
 *
 * Lines are 0-based; the number shown is line + offset + 1 unless
 * number_for[] overrides it. Decorations are sparse (a few hundred lines),
 * kept in insertion order; a later one for the same line wins.
 */
mode[functional];
use[max from std::core::order];
use[term::screen];
use[alloc, grow, next_cap, put, put_byte, word from term::heapbuf];

const SEV_ERROR: i64   = 1;
const SEV_WARNING: i64 = 2;
const SEV_INFO: i64    = 3;
const SEV_HINT: i64    = 4;

private const D_COLOR: i64  = 1; // a: background for the whole line
private const D_SIGN: i64   = 2; // a: char, b: fg
private const D_HIDE: i64   = 3; // no number on this line
private const D_NUMBER: i64 = 4; // a: the number to show
private const D_NUMBG: i64  = 5; // a: background of the gutter cells only
private const D_TEXTFG: i64 = 6; // a: one color for the line's text (no highlighting)

// diagnostic words
private const G_LINE: i64  = 0;
private const G_START: i64 = 1;
private const G_END: i64   = 2;
private const G_SEV: i64   = 3;
private const G_MOFF: i64  = 4;
private const G_MLEN: i64  = 5;
private const G_WORDS: i64 = 6;

// the foreground for a severity
func severity_color[sev: i64] return[i64] {
    if[sev == SEV_ERROR] { return screen::indexed[203]; };
    if[sev == SEV_WARNING] { return screen::indexed[221]; };
    if[sev == SEV_INFO] { return screen::indexed[75]; };
    return screen::indexed[244];
}

// the gutter sign for a severity: E W I H
func severity_sign[sev: i64] return[i64] {
    if[sev == SEV_ERROR] { return 69; };
    if[sev == SEV_WARNING] { return 87; };
    if[sev == SEV_INFO] { return 73; };
    return 72;
}

private func digits[n: i64] return[i64] {
    mut d: i64 = 1;
    mut v      = n;
    limit[v >= 10] { set v = v / 10; set d += 1; };
    return d;
}

store Gutter {
    mut decos:      i64; // (line, kind, a, b), sorted by line then kind
    mut deco_cap:   i64;
    mut n_signs:    i64;
    mut diag_cap:   i64;
    mut msg_cap:    i64;
    mut n_decos:    i64;
    mut diags:      i64;
    mut n_diags:    i64;
    mut msgs:       i64;
    mut n_msgs:     i64;
    mut fore:       i64;
    mut back:       i64;
    mut current_fg: i64;
    mut current:    i64; // the cursor's line, drawn in current_fg (-1: none)
    mut min_digits: i64;
    mut pad_left:   i64;
    mut pad_right:  i64;
    mut offset:     i64;
    mut numbers:    bool;
    mut signs:      bool; // always reserve the sign column
    mut fixed:      bool; // min_digits is the width, whatever the line count

    op line_color[self: noescape ptr[Gutter], line: i64, bg: i64] { add_deco[self, line, D_COLOR, bg, 0]; }
    op number_bg[self: noescape ptr[Gutter], line: i64, bg: i64] { add_deco[self, line, D_NUMBG, bg, 0]; }
    op sign[self: noescape ptr[Gutter], line: i64, ch: i64, fg: i64] { add_deco[self, line, D_SIGN, ch, fg]; }
    op hide_number[self: noescape ptr[Gutter], line: i64] { add_deco[self, line, D_HIDE, 0, 0]; }
    op number_for[self: noescape ptr[Gutter], line: i64, n: i64] { add_deco[self, line, D_NUMBER, n, 0]; }
    // draw the line's text in one color, bypassing highlighting (headers, notes)
    op text_color[self: noescape ptr[Gutter], line: i64, fg: i64] { add_deco[self, line, D_TEXTFG, fg, 0]; }

    // the text color text_color[] gave the line (screen::TRANSPARENT: none)
    op line_fg[self: noescape ptr[Gutter], line: i64] return[i64] {
        expr k = find_deco[self, line, D_TEXTFG];
        if[k < 0] { return screen::TRANSPARENT; };
        return word[self.decos, k * 4 + 2];
    }

    op clear_decorations[self: noescape ptr[Gutter]] { set self.n_decos = 0; set self.n_signs = 0; }
    op clear_diagnostics[self: noescape ptr[Gutter]] { set self.n_diags = 0; set self.n_msgs = 0; }

    op set_colors[self: noescape ptr[Gutter], fg: i64, bg: i64, current_fg: i64] {
        set self.fore = fg; set self.back = bg; set self.current_fg = current_fg;
    }
    op set_current[self: noescape ptr[Gutter], line: i64] { set self.current = line; }
    op set_padding[self: noescape ptr[Gutter], left: i64, right: i64] {
        set self.pad_left = max[left, 0]; set self.pad_right = max[right, 0];
    }
    // reserve room for at least n digits (several gutters given the same n line up)
    op set_min_digits[self: noescape ptr[Gutter], n: i64] { set self.min_digits = max[n, 1]; }
    // exactly n digits (for views whose numbers come from number_for[], as a diff's)
    op fixed_digits[self: noescape ptr[Gutter], n: i64] { set self.min_digits = max[n, 1]; set self.fixed = true; }
    op set_offset[self: noescape ptr[Gutter], n: i64] { set self.offset = n; }
    op show_numbers[self: noescape ptr[Gutter], on: bool] { set self.numbers = on; }
    op reserve_signs[self: noescape ptr[Gutter], on: bool] { set self.signs = on; }

    /*
     * A diagnostic on `line` covering bytes [start, end) of that line
     * (end <= start: to the end of the line) with a message.
     */
    op diagnostic[self: noescape ptr[Gutter], line: i64, start: i64, end: i64, sev: i64, msg: str] {
        if[self.n_diags >= self.diag_cap] {
            expr dc           = next_cap[self.diag_cap, self.n_diags + 1];
            set self.diags    = grow[self.diags, self.diag_cap * G_WORDS * 8, dc * G_WORDS * 8];
            set self.diag_cap = dc;
        };
        expr n = msg.len as i64;
        if[self.n_msgs + n > self.msg_cap] {
            expr mc          = next_cap[self.msg_cap, self.n_msgs + n];
            set self.msgs    = grow[self.msgs, self.n_msgs, mc];
            set self.msg_cap = mc;
        };
        expr at    = self.diags + self.n_diags * G_WORDS * 8;
        mut i: i64 = 0;
        limit[i < n][i += 1] { put_byte[self.msgs, self.n_msgs + i, msg[i] as i64]; };
        put[at, G_LINE, line]; put[at, G_START, start]; put[at, G_END, end];
        put[at, G_SEV, sev]; put[at, G_MOFF, self.n_msgs]; put[at, G_MLEN, n];
        set self.n_msgs += n;
        set self.n_diags += 1;
    }

    op diagnostics[self: noescape ptr[Gutter]] return[i64] { return self.n_diags; }
    op diag_line[self: noescape ptr[Gutter], k: i64] return[i64] { return word[self.diags, k * G_WORDS + G_LINE]; }
    op diag_start[self: noescape ptr[Gutter], k: i64] return[i64] { return word[self.diags, k * G_WORDS + G_START]; }
    op diag_end[self: noescape ptr[Gutter], k: i64] return[i64] { return word[self.diags, k * G_WORDS + G_END]; }
    op diag_severity[self: noescape ptr[Gutter], k: i64] return[i64] { return word[self.diags, k * G_WORDS + G_SEV]; }
    op diag_message[self: noescape ptr[Gutter], k: i64] return[str] {
        @unsafe {
            return view[
                bitcast[
                    self.msgs + word[self.diags, k * G_WORDS + G_MOFF],
                    ptr[u8],
                ],
                word[self.diags, k * G_WORDS + G_MLEN],
            ] as str;
        }
    }

    // the most severe diagnostic on `line` (0: none); the first such index via worst_index
    op worst[self: noescape ptr[Gutter], line: i64] return[i64] {
        expr k = self.worst_index[line];
        if[k < 0] { return 0; };
        return self.diag_severity[k];
    }

    op worst_index[self: noescape ptr[Gutter], line: i64] return[i64] {
        mut best   = 0 - 1;
        mut k: i64 = 0;
        limit[k < self.n_diags][k += 1] {
            if[self.diag_line[k] != line] { continue; };
            if[best < 0 || self.diag_severity[k] < self.diag_severity[best]] { set best = k; };
        };
        return best;
    }

    // a diagnostic's severity covering byte `col` of `line` (0: none)
    op severity_at[self: noescape ptr[Gutter], line: i64, col: i64, line_len: i64] return[i64] {
        mut best: i64 = 0;
        mut k: i64    = 0;
        limit[k < self.n_diags][k += 1] {
            if[self.diag_line[k] != line] { continue; };
            mut e = self.diag_end[k];
            if[e <= self.diag_start[k]] { set e = line_len; };
            if[col >= self.diag_start[k] && col < e && (best == 0 || self.diag_severity[k] < best)] {
                set best = self.diag_severity[k];
            };
        };
        return best;
    }

    // the whole line's background (screen::TRANSPARENT: none)
    op line_bg[self: noescape ptr[Gutter], line: i64] return[i64] {
        expr k = find_deco[self, line, D_COLOR];
        if[k < 0] { return screen::TRANSPARENT; };
        return word[self.decos, k * 4 + 2];
    }

    // the columns the gutter takes for a document of `lines` lines
    op width[self: noescape ptr[Gutter], lines: i64] return[i64] {
        mut w = self.pad_left + self.pad_right;
        if[self.numbers && self.fixed] {
            set w += self.min_digits;
        } elif[self.numbers] {
            set w += max[digits[max[lines + self.offset, 1]], self.min_digits];
        };
        if[self.signs || has_signs[self]] { set w += 1; };
        return w;
    }

    /*
     * One visual row of the gutter `w` columns wide at (x, y) for `line`;
     * `first` is false for the continuation rows of a wrapped line (they
     * show no number). line < 0 draws a blank filler row.
     */
    op draw_row[
        self: noescape ptr[Gutter],
        dst: noescape ptr[screen::buffer],
        x: i64,
        y: i64,
        w: i64,
        line: i64,
        first: bool,
    ] {
        mut bg = self.back;
        if[line >= 0] {
            expr nb = find_deco[self, line, D_NUMBG];
            if[nb >= 0] {
                set bg = word[self.decos, nb * 4 + 2];
            } else {
                expr lb = self.line_bg[line];
                if[lb != screen::TRANSPARENT] { set bg = lb; };
            };
        };
        dst.fill_rect[x, y, w, 1, bg];
        if[line < 0 || !first] { return; };
        expr sign_col = self.signs || has_signs[self];
        mut right     = x + w - self.pad_right;
        if[sign_col] {
            set right -= 1;
            expr sk  = find_deco[self, line, D_SIGN];
            expr sev = self.worst[line];
            if[sev > 0] {
                dst.cell[right, y, severity_sign[sev], severity_color[sev], bg, screen::ATTR_BOLD];
            } elif[sk >= 0] {
                dst.cell[right, y, word[self.decos, sk * 4 + 2], word[self.decos, sk * 4 + 3], bg, 0];
            };
        };
        if[!self.numbers || find_deco[self, line, D_HIDE] >= 0] { return; };
        mut n   = line + self.offset + 1;
        expr ov = find_deco[self, line, D_NUMBER];
        if[ov >= 0] { set n = word[self.decos, ov * 4 + 2]; };
        mut fg = self.fore;
        if[line == self.current] { set fg = self.current_fg; };
        // right-aligned digits before the sign column
        mut v   = n;
        mut col = right - 1;
        limit[col >= x + self.pad_left] {
            dst.cell[col, y, 48 + v % 10, fg, bg, 0];
            set v = v / 10;
            set col -= 1;
            if[v == 0] { break; };
        };
    }
}

func gutter_new[] return[Gutter] {
    return Gutter[
        decos = alloc[64 * 32],
        deco_cap = 64,
        n_signs = 0,
        diag_cap = 16,
        msg_cap = 1024,
        n_decos = 0,
        diags = alloc[16 * G_WORDS * 8],
        n_diags = 0,
        msgs = alloc[1024],
        n_msgs = 0,
        fore = screen::indexed[243],
        back = screen::TRANSPARENT,
        current_fg = screen::default_fg[],
        current = 0 - 1,
        min_digits = 1,
        pad_left = 1,
        pad_right = 1,
        offset = 0,
        numbers = true,
        signs = false,
        fixed = false,
    ];
}

// the first decoration at or after (line, kind)
private func deco_pos[g: noescape ptr[Gutter], line: i64, kind: i64] return[i64] {
    mut lo: i64 = 0;
    mut hi      = g.n_decos;
    limit[lo < hi] {
        expr mid = (lo + hi) / 2;
        expr ml  = word[g.decos, mid * 4];
        if[ml < line || (ml == line && word[g.decos, mid * 4 + 1] < kind)] { set lo = mid + 1; } else { set hi = mid; };
    };
    return lo;
}

private func add_deco[g: noescape ptr[Gutter], line: i64, kind: i64, a: i64, b: i64] {
    expr k = deco_pos[g, line, kind];
    if[k < g.n_decos && word[g.decos, k * 4] == line && word[g.decos, k * 4 + 1] == kind] {
        put[g.decos, k * 4 + 2, a]; put[g.decos, k * 4 + 3, b];
        return;
    };
    if[g.n_decos >= g.deco_cap] {
        expr dc        = next_cap[g.deco_cap, g.n_decos + 1];
        set g.decos    = grow[g.decos, g.deco_cap * 32, dc * 32];
        set g.deco_cap = dc;
    };
    // in-order additions append; others shift the tail up
    mut i = g.n_decos;
    limit[i > k][i -= 1] {
        mut w: i64 = 0;
        limit[w < 4][w += 1] { put[g.decos, i * 4 + w, word[g.decos, (i - 1) * 4 + w]]; };
    };
    if[kind == D_SIGN] { set g.n_signs += 1; };
    expr at = k * 4;
    put[g.decos, at, line]; put[g.decos, at + 1, kind]; put[g.decos, at + 2, a]; put[g.decos, at + 3, b];
    set g.n_decos += 1;
}

private func find_deco[g: noescape ptr[Gutter], line: i64, kind: i64] return[i64] {
    expr k = deco_pos[g, line, kind];
    if[k < g.n_decos && word[g.decos, k * 4] == line && word[g.decos, k * 4 + 1] == kind] { return k; };
    return 0 - 1;
}

private func has_signs[g: noescape ptr[Gutter]] return[bool] {
    return g.n_diags > 0 || g.n_signs > 0;
}
