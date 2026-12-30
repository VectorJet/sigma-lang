/*
 * term/texttable — a text table drawn into a screen buffer (after opentui's
 * TextTable): cells wrap (none / char / word), columns size to their content
 * or fill the width, shrink to fit with a proportional or balanced fitter,
 * align left / right / center per column, take padding, gaps or inner and
 * outer box-drawing borders, an emphasized header row and a selected row.
 *
 *   mut t  = texttable::table_new[3];
 *   expr tb = addr[t];
 *   tb.row[["name", "size", "kind"]];
 *   tb.row[["main.sig", "12 KiB", "source"]];
 *   tb.set_align[1, text::ALIGN_RIGHT];
 *   tb.set_wrap[text::WRAP_WORD];
 *   expr rows = tb.draw[b, 0, 0, 40, 10];   // rows used
 *
 * The table copies its cells, so the strings may be temporaries. Measure
 * first with layout[max_width] (width[] / height[] then answer) to place it.
 */
mode[functional];
use[max, min from std::core::order];
use[term::screen];
use[term::text];
use[Block, alloc, grow, next_cap, put, put_byte, text_at, word from term::heapbuf];

const COL_MAX: i64 = 32;

const WIDTH_CONTENT: i64 = 0; // columns as wide as their widest cell
const WIDTH_FULL: i64    = 1; // columns stretched to the whole width

const FIT_PROPORTIONAL: i64 = 0; // when too wide, wide columns give up the most (sqrt-weighted water fill)
const FIT_BALANCED: i64     = 1; // narrow columns keep their width, the rest share what is left

// ┬ ┴ ├ ┤ ┼ for each screen::BORDER_* style
expr JOINS: array[i64, 25] = [
    0x252C,
    0x2534,
    0x251C,
    0x2524,
    0x253C,
    0x252C,
    0x2534,
    0x251C,
    0x2524,
    0x253C,
    0x2566,
    0x2569,
    0x2560,
    0x2563,
    0x256C,
    0x2533,
    0x253B,
    0x2523,
    0x252B,
    0x254B,
    43,
    43,
    43,
    43,
    43,
];
// ┌ ┐ └ ┘ ─ │
expr EDGES: array[i64, 30] = [
    0x250C,
    0x2510,
    0x2514,
    0x2518,
    0x2500,
    0x2502,
    0x256D,
    0x256E,
    0x2570,
    0x256F,
    0x2500,
    0x2502,
    0x2554,
    0x2557,
    0x255A,
    0x255D,
    0x2550,
    0x2551,
    0x250F,
    0x2513,
    0x2517,
    0x251B,
    0x2501,
    0x2503,
    43,
    43,
    43,
    43,
    45,
    124,
];

store TextTable {
    mut cols:        i64;
    mut cell_cap:    i64;
    mut byte_cap:    i64;
    mut row_cap:     i64;
    mut cells:       Block; // (offset, length) per cell, row-major
    mut n_cells:     i64;
    mut bytes:       Block;
    mut n_bytes:     i64;
    mut aligns:      Block; // per column
    mut want:        Block; // per column: intrinsic width + padding
    mut widths:      Block; // per column, from the last layout (cell content + padding)
    mut heights:     Block; // per row, from the last layout
    mut wrap:        i64;
    mut width_mode:  i64;
    mut fitter:      i64;
    mut pad_x:       i64;
    mut pad_y:       i64;
    mut gap_n:       i64;
    mut inner:       bool;
    mut outer:       bool;
    mut border:      i64;
    mut border_fg:   i64;
    mut fore:        i64;
    mut back:        i64;
    mut header:      bool;
    mut header_attr: i64;
    mut selected:    i64;
    mut select_bg:   i64;
    mut laid_w:      i64;

    // Append a row of cells (missing cells are empty, extra ones dropped).
    op row[self: noescape ptr[TextTable], values: slice[str]] {
        mut c: i64 = 0;
        limit[c < self.cols][c += 1] {
            if[c < (values.len as i64)] { self.add[values[c]]; } else { self.add[""]; };
        };
    }

    // Append one cell; rows fill left to right.
    op add[self: noescape ptr[TextTable], value: str] {
        if[self.n_cells >= self.cell_cap] {
            expr cc           = next_cap[self.cell_cap, self.n_cells + 1];
            set self.cells    = grow[self.cells, self.cell_cap * 16, cc * 16];
            set self.cell_cap = cc;
            // a row per cell at most
            set self.heights = grow[self.heights, self.row_cap * 8, cc * 8];
            set self.row_cap = cc;
        };
        expr n = value.len as i64;
        if[self.n_bytes + n > self.byte_cap] {
            expr bc           = next_cap[self.byte_cap, self.n_bytes + n];
            set self.bytes    = grow[self.bytes, self.n_bytes, bc];
            set self.byte_cap = bc;
        };
        mut i: i64 = 0;
        limit[i < n][i += 1] { put_byte[self.bytes, self.n_bytes + i, value[i] as i64]; };
        put[self.cells, self.n_cells * 2, self.n_bytes];
        put[self.cells, self.n_cells * 2 + 1, n];
        set self.n_bytes += n;
        set self.n_cells += 1;
        set self.laid_w = 0 - 1;
    }

    op clear[self: noescape ptr[TextTable]] {
        set self.n_cells = 0; set self.n_bytes = 0; set self.laid_w = 0 - 1;
    }

    // Empty it and give it `cols` columns, each aligned left (options are kept).
    op reset[self: noescape ptr[TextTable], cols: i64] {
        self.clear[];
        set self.cols = min[max[cols, 1], COL_MAX];
        mut i: i64    = 0;
        limit[i < COL_MAX][i += 1] { put[self.aligns, i, text::ALIGN_LEFT]; };
    }

    op rows[self: noescape ptr[TextTable]] return[i64] {
        return (self.n_cells + self.cols - 1) / max[self.cols, 1];
    }

    op cell[self: noescape ptr[TextTable], r: i64, c: i64] return[str] {
        expr k = r * self.cols + c;
        if[r < 0 || c < 0 || c >= self.cols || k >= self.n_cells] { return ""; };
        return text_at[self.bytes.from[word[self.cells, k * 2]], word[self.cells, k * 2 + 1]];
    }

    op set_align[self: noescape ptr[TextTable], c: i64, a: i64] {
        if[c >= 0 && c < self.cols] { put[self.aligns, c, a]; };
    }
    op set_wrap[self: noescape ptr[TextTable], m: i64] { set self.wrap = m; set self.laid_w = 0 - 1; }
    op set_width_mode[self: noescape ptr[TextTable], m: i64] { set self.width_mode = m; set self.laid_w = 0 - 1; }
    op set_fitter[self: noescape ptr[TextTable], f: i64] { set self.fitter = f; set self.laid_w = 0 - 1; }
    op set_padding[self: noescape ptr[TextTable], px: i64, py: i64] {
        set self.pad_x = max[px, 0]; set self.pad_y = max[py, 0]; set self.laid_w = 0 - 1;
    }
    // columns between cells when there are no inner borders
    op set_gap[self: noescape ptr[TextTable], g: i64] { set self.gap_n = max[g, 0]; set self.laid_w = 0 - 1; }
    // inner lines between cells and rows, and the outer frame; style is screen::BORDER_*
    op set_borders[self: noescape ptr[TextTable], inner: bool, outer: bool, style: i64, fg: i64] {
        set self.inner  = inner; set self.outer = outer;
        set self.border = min[max[style, 0], 4]; set self.border_fg = fg;
        set self.laid_w = 0 - 1;
    }
    op set_colors[self: noescape ptr[TextTable], fg: i64, bg: i64] { set self.fore = fg; set self.back = bg; }
    // the first row is a header: drawn with `attr` and ruled off
    op set_header[
        self: noescape ptr[TextTable],
        on: bool,
        attr: i64,
    ] { set self.header = on; set self.header_attr = attr; }
    // highlight row r (-1: none) with background bg
    op select[self: noescape ptr[TextTable], r: i64, bg: i64] { set self.selected = r; set self.select_bg = bg; }

    // Size columns and rows for at most `max_width` columns; returns the table's width.
    op layout[self: noescape ptr[TextTable], max_width: i64] return[i64] {
        layout_table[self, max_width];
        return self.width[];
    }

    op col_width[self: noescape ptr[TextTable], c: i64] return[i64] {
        if[c < 0 || c >= self.cols] { return 0; };
        return word[self.widths, c];
    }

    op row_height[self: noescape ptr[TextTable], r: i64] return[i64] {
        if[r < 0 || r >= self.rows[]] { return 0; };
        return word[self.heights, r];
    }

    // total width after layout[]
    op width[self: noescape ptr[TextTable]] return[i64] {
        mut w      = frame_cols[self];
        mut c: i64 = 0;
        limit[c < self.cols][c += 1] { set w += word[self.widths, c]; };
        return w;
    }

    // total height after layout[]
    op height[self: noescape ptr[TextTable]] return[i64] {
        expr n = self.rows[];
        mut h  = 0;
        if[self.outer] { set h = 2; };
        mut r: i64 = 0;
        limit[r < n][r += 1] {
            set h += word[self.heights, r];
            if[r > 0 && (self.inner || (self.header && r == 1))] { set h += 1; };
        };
        return h;
    }

    // Draw at (x, y), laid out for `max_width`, clipped to `max_height` rows; returns rows used.
    op draw[
        self: noescape ptr[TextTable],
        dst: noescape ptr[screen::buffer],
        x: i64,
        y: i64,
        max_width: i64,
        max_height: i64,
    ] return[i64] {
        if[self.laid_w != max_width] { layout_table[self, max_width]; };
        expr tw = self.width[];
        expr th = min[self.height[], max_height];
        dst.push_scissor[x, y, min[tw, max_width], th];
        if[self.back != screen::TRANSPARENT] { dst.fill_rect[x, y, tw, th, self.back]; };
        expr n = self.rows[];
        mut cy = y;
        if[self.outer] { rule[self, dst, x, cy, 0]; set cy += 1; };
        mut r: i64 = 0;
        limit[r < n && cy < y + max_height][r += 1] {
            if[r > 0 && (self.inner || (self.header && r == 1))] { rule[self, dst, x, cy, 1]; set cy += 1; };
            draw_row[self, dst, x, cy, r];
            set cy += word[self.heights, r];
        };
        if[self.outer && cy < y + max_height] { rule[self, dst, x, cy, 2]; set cy += 1; };
        dst.pop_scissor[];
        return min[cy - y, max_height];
    }
}

func table_new[cols: i64] return[TextTable] {
    expr c = min[max[cols, 1], COL_MAX];
    expr t = TextTable[
        cols = c,
        cells = alloc[64 * 16],
        cell_cap = 64,
        byte_cap = 1024,
        row_cap = 64,
        n_cells = 0,
        bytes = alloc[1024],
        n_bytes = 0,
        aligns = alloc[COL_MAX * 8],
        want = alloc[COL_MAX * 8],
        widths = alloc[COL_MAX * 8],
        heights = alloc[64 * 8],
        wrap = text::WRAP_WORD,
        width_mode = WIDTH_CONTENT,
        fitter = FIT_PROPORTIONAL,
        pad_x = 1,
        pad_y = 0,
        gap_n = 1,
        inner = true,
        outer = true,
        border = screen::BORDER_SINGLE,
        border_fg = screen::default_fg[],
        fore = screen::default_fg[],
        back = screen::TRANSPARENT,
        header = false,
        header_attr = screen::ATTR_BOLD,
        selected = 0 - 1,
        select_bg = screen::indexed[4],
        laid_w = 0 - 1,
    ];
    mut i: i64 = 0;
    limit[i < COL_MAX][i += 1] { put[t.aligns, i, text::ALIGN_LEFT]; put[t.widths, i, 0]; };
    return t;
}

// columns taken by borders and gaps
private func frame_cols[t: noescape ptr[TextTable]] return[i64] {
    mut w = 0;
    if[t.outer] { set w = 2; };
    if[t.inner] { set w += t.cols - 1; } else { set w += t.gap_n * (t.cols - 1); };
    return w;
}

// the widest line of cell text s
private func cell_intrinsic[s: str] return[i64] {
    mut best: i64 = 0;
    mut p: i64    = 0;
    limit[p <= (s.len as i64)] {
        expr e   = text::line_end[s, p];
        set best = max[best, text::range_width[s, p, e]];
        set p    = e + 1;
    };
    return best;
}

// visual lines of cell text s at `cols` content columns
private func cell_lines[s: str, cols: i64, wrap_mode: i64] return[i64] {
    mut n: i64 = 0;
    mut p: i64 = 0;
    limit[p <= (s.len as i64)] {
        expr e = text::line_end[s, p];
        set n += text::line_count[s, p, e, cols, wrap_mode];
        set p = e + 1;
    };
    return n;
}

// exact priority compare of g1^2/c1 against g2^2/c2 (opentui's comparePriority)
private func cmp_priority[g1: i64, c1: i64, g2: i64, c2: i64] return[i64] {
    expr l = g1 * g1 * c2;
    expr r = g2 * g2 * c1;
    if[l < r] { return 0 - 1; };
    if[l > r] { return 1; };
    return 0;
}

// grow columns from `floor` toward their intrinsic widths, one cell at a time, by sqrt weight
private func fill_proportional[t: noescape ptr[TextTable], target: i64, floor: i64] {
    expr n         = t.cols;
    mut base_total = 0;
    mut c: i64     = 0;
    limit[c < n][c += 1] {
        put[t.widths, c, floor];
        set base_total += max[word[t.want, c], floor];
    };
    mut budget = min[max[target - floor * n, 0], base_total - floor * n];
    limit[budget > 0] {
        mut best = 0 - 1;
        set c    = 0;
        limit[c < n][c += 1] {
            expr cap = max[word[t.want, c], floor] - floor;
            expr g   = word[t.widths, c] - floor;
            if[g >= cap] { continue; };
            if[best < 0 || cmp_priority[g + 1, cap, word[t.widths, best] - floor + 1, max[word[t.want, best], floor] - floor] < 0] {
                set best = c;
            };
        };
        if[best < 0] { break; };
        put[t.widths, best, word[t.widths, best] + 1];
        set budget -= 1;
    };
}

// narrow columns keep min(width, even share); the rest shrink by sqrt weight
private func fill_balanced[t: noescape ptr[TextTable], target: i64, floor: i64] {
    expr n    = t.cols;
    expr even = max[floor, target / max[n, 1]];
    mut floors: array[i64, 32];
    mut total  = 0;
    mut ftotal = 0;
    mut c: i64 = 0;
    limit[c < n][c += 1] {
        set floors[c] = min[max[word[t.want, c], floor], even];
        set ftotal += floors[c];
        set total += max[word[t.want, c], floor];
        put[t.widths, c, max[word[t.want, c], floor]];
    };
    if[ftotal > target] {
        set c = 0; set ftotal = 0;
        limit[c < n][c += 1] { set floors[c] = floor; set ftotal += floor; };
    };
    mut excess = total - max[target, ftotal];
    limit[excess > 0] {
        // take a cell from the column with the most left to give, relative to its size
        mut best = 0 - 1;
        set c    = 0;
        limit[c < n][c += 1] {
            expr slack = word[t.widths, c] - floors[c];
            if[slack <= 0] { continue; };
            if[best < 0 || slack * slack * (max[word[t.want, best], floor] - floors[best]) > (word[t.widths, best] - floors[best]) * (word[t.widths, best] - floors[best]) * (max[word[t.want, c], floor] - floors[c])] {
                set best = c;
            };
        };
        if[best < 0] { break; };
        put[t.widths, best, word[t.widths, best] - 1];
        set excess -= 1;
    };
}

private func layout_table[t: noescape ptr[TextTable], max_width: i64] {
    expr n     = t.cols;
    expr rows  = t.rows[];
    mut c: i64 = 0;
    limit[c < n][c += 1] {
        mut w: i64 = 0;
        mut r: i64 = 0;
        limit[r < rows][r += 1] { set w = max[w, cell_intrinsic[t.cell[r, c]]]; };
        put[t.want, c, max[w, 1] + 2 * t.pad_x];
    };
    expr room = max_width - frame_cols[t];
    mut total = 0;
    set c     = 0;
    limit[c < n][c += 1] { set total += word[t.want, c]; put[t.widths, c, word[t.want, c]]; };
    if[total < room && t.width_mode == WIDTH_FULL] {
        expr extra = room - total;
        set c      = 0;
        limit[c < n][c += 1] {
            mut add = extra / n;
            if[c < extra % n] { set add += 1; };
            put[t.widths, c, word[t.want, c] + add];
        };
    } elif[total > room && t.wrap != text::WRAP_NONE] {
        expr floor = 1 + 2 * t.pad_x;
        if[t.fitter == FIT_BALANCED] {
            fill_balanced[t, room, floor];
        } else {
            fill_proportional[t, room, floor];
        };
    };
    mut r: i64 = 0;
    limit[r < rows][r += 1] {
        mut h: i64 = 1;
        set c      = 0;
        limit[c < n][c += 1] {
            expr inner = max[word[t.widths, c] - 2 * t.pad_x, 1];
            set h      = max[h, cell_lines[t.cell[r, c], inner, t.wrap]];
        };
        put[t.heights, r, h + 2 * t.pad_y];
    };
    set t.laid_w = max_width;
}

// a horizontal border line: kind 0 top, 1 between rows, 2 bottom
private func rule[t: noescape ptr[TextTable], dst: noescape ptr[screen::buffer], x: i64, y: i64, kind: i64] {
    expr g  = t.border * 6;
    expr j  = t.border * 5;
    expr fg = t.border_fg;
    expr bg = t.back;
    mut cx  = x;
    if[t.outer] {
        mut left = EDGES[g];
        if[kind == 1] { set left = JOINS[j + 2]; };
        if[kind == 2] { set left = EDGES[g + 2]; };
        dst.cell[cx, y, left, fg, bg, 0];
        set cx += 1;
    };
    mut c: i64 = 0;
    limit[c < t.cols][c += 1] {
        if[c > 0] {
            if[t.inner] {
                mut mid = JOINS[j + 4];
                if[kind == 0] { set mid = JOINS[j]; };
                if[kind == 2] { set mid = JOINS[j + 1]; };
                dst.cell[cx, y, mid, fg, bg, 0];
                set cx += 1;
            } else {
                mut k: i64 = 0;
                limit[k < t.gap_n][k += 1] { dst.cell[cx + k, y, EDGES[g + 4], fg, bg, 0]; };
                set cx += t.gap_n;
            };
        };
        mut k: i64 = 0;
        limit[k < word[t.widths, c]][k += 1] { dst.cell[cx + k, y, EDGES[g + 4], fg, bg, 0]; };
        set cx += word[t.widths, c];
    };
    if[t.outer] {
        mut right = EDGES[g + 1];
        if[kind == 1] { set right = JOINS[j + 3]; };
        if[kind == 2] { set right = EDGES[g + 3]; };
        dst.cell[cx, y, right, fg, bg, 0];
    };
}

// one row: vertical borders and each cell's wrapped, aligned lines
private func draw_row[t: noescape ptr[TextTable], dst: noescape ptr[screen::buffer], x: i64, y: i64, r: i64] {
    expr h = word[t.heights, r];
    expr g = t.border * 6;
    mut bg = t.back;
    if[r == t.selected] { set bg = t.select_bg; };
    mut attr = 0;
    if[t.header && r == 0] { set attr = t.header_attr; };
    mut cx = x;
    if[t.outer] {
        mut k: i64 = 0;
        limit[k < h][k += 1] { dst.cell[cx, y + k, EDGES[g + 5], t.border_fg, t.back, 0]; };
        set cx += 1;
    };
    mut c: i64 = 0;
    limit[c < t.cols][c += 1] {
        if[c > 0] {
            if[t.inner] {
                mut k: i64 = 0;
                limit[k < h][k += 1] { dst.cell[cx, y + k, EDGES[g + 5], t.border_fg, t.back, 0]; };
                set cx += 1;
            } else {
                if[bg != t.back] { dst.fill_rect[cx, y, t.gap_n, h, bg]; };
                set cx += t.gap_n;
            };
        };
        expr cw = word[t.widths, c];
        if[bg != t.back] { dst.fill_rect[cx, y, cw, h, bg]; };
        expr inner = max[cw - 2 * t.pad_x, 1];
        expr s     = t.cell[r, c];
        expr align = word[t.aligns, c];
        dst.push_scissor[cx + t.pad_x, y + t.pad_y, inner, h - 2 * t.pad_y];
        mut line: i64 = 0;
        mut p: i64    = 0;
        limit[p <= (s.len as i64) && line < h - 2 * t.pad_y] {
            expr stop = text::line_end[s, p];
            mut q     = p;
            limit[line < h - 2 * t.pad_y] {
                expr e  = text::break_line[s, q, stop, inner, t.wrap];
                expr lw = text::range_width[s, q, e];
                mut off = 0;
                if[align == text::ALIGN_RIGHT] { set off = max[inner - lw, 0]; };
                if[align == text::ALIGN_CENTER] { set off = max[inner - lw, 0] / 2; };
                if[e > q] {
                    dst.draw_text[
                        cx + t.pad_x + off,
                        y + t.pad_y + line,
                        s[(q as u64) until (e as u64)],
                        t.fore,
                        bg,
                        attr,
                    ];
                };
                set line += 1;
                expr nq = text::next_line_start[s, e, stop, t.wrap];
                if[nq >= stop || nq <= q] { break; };
                set q = nq;
            };
            set p = stop + 1;
        };
        dst.pop_scissor[];
        set cx += cw;
    };
    if[t.outer] {
        mut k: i64 = 0;
        limit[k < h][k += 1] { dst.cell[cx, y + k, EDGES[g + 5], t.border_fg, t.back, 0]; };
    };
}
