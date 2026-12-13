/*
 * term/richtext — a lightweight rich-text node tree with byte-range selection.
 *
 * Nodes form a document tree (paragraphs and inline emphasis/code/link nodes
 * containing text leaves). Style cascades from ancestors to leaves. Text
 * offsets are document-global UTF-8 byte positions, so selection/extraction
 * works across node boundaries while drawing remains grapheme-aware.
 */
mode[functional];
use[max, min from std::core::order];
use[term::screen];
use[term::text];
use[alloc, byte_at, put, word from term::heapbuf];

const ROOT: i64      = 0;
const PARAGRAPH: i64 = 1;
const STRONG: i64    = 2;
const EMPHASIS: i64  = 3;
const CODE: i64      = 4;
const LINK: i64      = 5;
const TEXT: i64      = 6;
const BREAK: i64     = 7;
const NODE_MAX: i64  = 2048;
const TEXT_MAX: i64  = 262144;
const STACK_MAX: i64 = 128;
const N_PARENT: i64  = 0;
const N_FIRST: i64   = 1;
const N_LAST: i64    = 2;
const N_NEXT: i64    = 3;
const N_KIND: i64    = 4;
const N_OFF: i64     = 5;
const N_LEN: i64     = 6;
const N_FG: i64      = 7;
const N_BG: i64      = 8;
const N_ATTR: i64    = 9;
const N_LINK: i64    = 10;
const N_WORDS: i64   = 11;

store RichStyle {
    mut fg:    i64;
    mut bg:    i64;
    mut attrs: i64;
    mut link:  i64;

    op fg_color[self: RichStyle, color: i64] return[RichStyle] {
        mut s = self; set s.fg = color; return s;
    }
    op bg_color[self: RichStyle, color: i64] return[RichStyle] {
        mut s = self; set s.bg = color; return s;
    }
    op bold[self: RichStyle] return[RichStyle] {
        mut s = self; set s.attrs = s.attrs | screen::ATTR_BOLD; return s;
    }
    op italic[self: RichStyle] return[RichStyle] {
        mut s = self; set s.attrs = s.attrs | screen::ATTR_ITALIC; return s;
    }
    op underline[self: RichStyle] return[RichStyle] {
        mut s = self; set s.attrs = s.attrs | screen::ATTR_UNDERLINE; return s;
    }
    op dim[self: RichStyle] return[RichStyle] {
        mut s = self; set s.attrs = s.attrs | screen::ATTR_DIM; return s;
    }
    op hyperlink[self: RichStyle, id: i64] return[RichStyle] {
        mut s = self; set s.link = id; return s;
    }
}

func style[] return[RichStyle] {
    return RichStyle[fg = 0 - 1, bg = 0 - 1, attrs = 0, link = 0 - 1];
}

store RichText {
    mut nodes:    i64;
    mut count:    i64;
    mut stack:    i64;
    mut depth:    i64;
    mut bytes:    i64;
    mut byte_len: i64;
    mut anchor:   i64;
    mut cursor:   i64;

    op open[self: noescape ptr[RichText], kind: i64, s: RichStyle] return[i64] {
        return add_node[self, kind, s, "", false];
    }

    op close[self: noescape ptr[RichText]] {
        if[self.depth > 1] { set self.depth -= 1; };
    }

    op text[self: noescape ptr[RichText], value: str, s: RichStyle] return[i64] {
        return add_node[self, TEXT, s, value, true];
    }

    op line_break[self: noescape ptr[RichText]] {
        add_node[self, BREAK, style[], "\n", true];
    }

    op paragraph[self: noescape ptr[RichText], value: str, s: RichStyle] {
        self.open[PARAGRAPH, style[]];
        self.text[value, s];
        self.close[];
        self.line_break[];
    }

    op full_text[self: noescape ptr[RichText]] return[str] {
        @unsafe { return view[bitcast[self.bytes, ptr[u8]], self.byte_len] as str; }
    }

    op set_selection[self: noescape ptr[RichText], anchor: i64, cursor: i64] {
        expr doc = self.full_text[];
        expr a   = min[max[anchor, 0], self.byte_len];
        expr c   = min[max[cursor, 0], self.byte_len];
        if[a == c] {
            expr point      = boundary_floor[doc, a];
            set self.anchor = point;
            set self.cursor = point;
        } elif[a < c] {
            set self.anchor = boundary_floor[doc, a];
            set self.cursor = boundary_ceil[doc, c];
        } else {
            set self.anchor = boundary_ceil[doc, a];
            set self.cursor = boundary_floor[doc, c];
        };
    }

    op clear_selection[self: noescape ptr[RichText]] {
        set self.anchor = self.cursor;
    }

    op has_selection[self: noescape ptr[RichText]] return[bool] {
        return self.anchor != self.cursor;
    }

    op selection_start[self: noescape ptr[RichText]] return[i64] {
        return min[self.anchor, self.cursor];
    }

    op selection_end[self: noescape ptr[RichText]] return[i64] {
        return max[self.anchor, self.cursor];
    }

    op selected_text[self: noescape ptr[RichText]] return[str] {
        @unsafe {
            expr a = self.selection_start[];
            expr n = self.selection_end[] - a;
            return view[bitcast[self.bytes + a, ptr[u8]], n] as str;
        }
    }

    // Draw leaves in document order, applying inherited style and selection.
    // Returns the number of rows consumed (at least one).
    op draw[
        self: noescape ptr[RichText],
        dst: noescape ptr[screen::buffer],
        x: i64,
        y: i64,
        width: i64,
        height: i64,
        base_fg: i64,
        base_bg: i64,
        selection_bg: i64,
    ] return[i64] {
        @unsafe {
            expr doc                = self.full_text[];
            expr sel_a              = self.selection_start[];
            expr sel_b              = self.selection_end[];
            mut row: i64            = 0;
            mut col: i64            = 0;
            mut n: i64              = 1;
            mut consumed_until: i64 = 0;
            dst.push_scissor[x, y, width, height];
            limit[n < self.count && row < height][n += 1] {
                if[word[self.nodes, n * N_WORDS + N_KIND] != TEXT && word[self.nodes, n * N_WORDS + N_KIND] != BREAK] { continue; };
                expr off  = word[self.nodes, n * N_WORDS + N_OFF];
                expr len  = word[self.nodes, n * N_WORDS + N_LEN];
                expr fg0  = effective[self, n, N_FG];
                expr bg0  = effective[self, n, N_BG];
                mut attr  = effective_attrs[self, n];
                expr link = effective[self, n, N_LINK];
                mut fg    = base_fg;
                mut bg    = base_bg;
                if[fg0 >= 0] { set fg = fg0; };
                if[bg0 >= 0] { set bg = bg0; };
                if[link > 0] { set attr = screen::with_link[attr, link]; };
                mut p     = max[off, consumed_until];
                expr last = off + len;
                limit[p < last && row < height] {
                    expr e = text::cluster_end[doc, p];
                    if[e <= p] { break; };
                    if[byte_at[self.bytes, p] == 10 || byte_at[self.bytes, p] == 13] {
                        set row += 1; set col = 0; set p = e; set consumed_until = e; continue;
                    };
                    expr cw = text::cluster_width[doc, p, e];
                    if[cw > 0 && col + cw > width] { set row += 1; set col = 0; };
                    if[row >= height] { break; };
                    mut cell_bg = bg;
                    if[self.has_selection[] && p < sel_b && e > sel_a] { set cell_bg = selection_bg; };
                    if[cw > 0 && cw <= width] {
                        expr cluster = doc[(p as u64) until (e as u64)];
                        dst.draw_text[x + col, y + row, cluster, fg, cell_bg, attr];
                        set col += cw;
                    };
                    set p              = e;
                    set consumed_until = e;
                };
            };
            dst.pop_scissor[];
            return min[row + 1, height];
        }
    }
}

private func add_node[
    self: noescape ptr[RichText],
    kind: i64,
    s: RichStyle,
    value: str,
    leaf: bool,
] return[i64] {
    @unsafe {
        if[self.count >= NODE_MAX || self.depth >= STACK_MAX] { return 0 - 1; };
        expr n = self.count;
        set self.count += 1;
        expr at    = self.nodes + n * N_WORDS * 8;
        mut i: i64 = 0;
        limit[i < N_WORDS][i += 1] { put[at, i, 0]; };
        expr parent = word[self.stack, self.depth - 1];
        put[at, N_PARENT, parent];
        put[at, N_FIRST, 0 - 1];
        put[at, N_LAST, 0 - 1];
        put[at, N_NEXT, 0 - 1];
        put[at, N_KIND, kind];
        put[at, N_OFF, self.byte_len];
        put[at, N_LEN, 0];
        mut attrs = s.attrs;
        if[kind == STRONG] { set attrs = attrs | screen::ATTR_BOLD; };
        if[kind == EMPHASIS] { set attrs = attrs | screen::ATTR_ITALIC; };
        if[kind == CODE] { set attrs = attrs | screen::ATTR_DIM; };
        if[kind == LINK] { set attrs = attrs | screen::ATTR_UNDERLINE; };
        put[at, N_FG, s.fg]; put[at, N_BG, s.bg];
        put[at, N_ATTR, attrs]; put[at, N_LINK, s.link];
        if[word[self.nodes, parent * N_WORDS + N_LAST] < 0] {
            put[self.nodes, parent * N_WORDS + N_FIRST, n];
        } else {
            put[self.nodes, word[self.nodes, parent * N_WORDS + N_LAST] * N_WORDS + N_NEXT, n];
        };
        put[self.nodes, parent * N_WORDS + N_LAST, n];
        if[leaf] {
            mut count = min[value.len as i64, TEXT_MAX - self.byte_len];
            if[count < value.len as i64] { set count = boundary_floor[value, count]; };
            mut j: i64 = 0;
            limit[j < count][j += 1] {
                set deref[bitcast[self.bytes + self.byte_len + j, rawptr], u8] = value[j];
            };
            put[at, N_LEN, count];
            set self.byte_len += count;
        } else {
            put[self.stack, self.depth, n];
            set self.depth += 1;
        };
        return n;
    }
}

private func boundary_floor[s: str, at: i64] return[i64] {
    mut p: i64 = 0;
    limit[p < at && p < s.len as i64] {
        expr e = text::cluster_end[s, p];
        if[e <= p] { break; };
        if[e >= at] {
            if[e == at] { return e; } else { return p; };
        };
        set p = e;
    };
    return min[p, s.len as i64];
}

private func boundary_ceil[s: str, at: i64] return[i64] {
    mut p: i64 = 0;
    limit[p < at && p < s.len as i64] {
        expr e = text::cluster_end[s, p];
        if[e <= p] { break; };
        if[e >= at] { return e; };
        set p = e;
    };
    return min[p, s.len as i64];
}

private func effective[self: noescape ptr[RichText], n: i64, field: i64] return[i64] {
    mut p = n;
    limit[p >= 0] {
        expr v = word[self.nodes, p * N_WORDS + field];
        if[v >= 0] { return v; };
        set p = word[self.nodes, p * N_WORDS + N_PARENT];
    };
    return 0 - 1;
}

private func effective_attrs[self: noescape ptr[RichText], n: i64] return[i64] {
    mut p          = n;
    mut attrs: i64 = 0;
    limit[p >= 0] {
        set attrs = attrs | word[self.nodes, p * N_WORDS + N_ATTR];
        set p     = word[self.nodes, p * N_WORDS + N_PARENT];
    };
    return attrs;
}

func richtext_new[] return[RichText] {
    mut nodes  = alloc[NODE_MAX * N_WORDS * 8];
    mut stack  = alloc[STACK_MAX * 8];
    expr root  = nodes;
    mut i: i64 = 0;
    limit[i < N_WORDS][i += 1] { put[root, i, 0]; };
    put[root, N_PARENT, 0 - 1];
    put[root, N_FIRST, 0 - 1]; put[root, N_LAST, 0 - 1];
    put[root, N_NEXT, 0 - 1]; put[root, N_KIND, ROOT];
    put[root, N_FG, 0 - 1]; put[root, N_BG, 0 - 1];
    put[root, N_ATTR, 0]; put[root, N_LINK, 0 - 1];
    put[stack, 0, 0];
    return RichText[
        nodes = nodes,
        count = 1,
        stack = stack,
        depth = 1,
        bytes = alloc[TEXT_MAX],
        byte_len = 0,
        anchor = 0,
        cursor = 0,
    ];
}
