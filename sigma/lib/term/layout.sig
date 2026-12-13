/*
 * term/layout — boxes laid out in terminal cells (after Clay and the
 * flexbox subset Yoga gives opentui). A tree is declared every frame, laid
 * out, then painted into a term::screen buffer.
 *
 *   mut t = layout::tree_new[];
 *   expr tp = addr[t];
 *   tp.begin[80, 24];
 *   tp.open[0, layout::style[].column[].pad[1].border[screen::BORDER_ROUNDED, fg]];
 *     tp.leaf_text[0, layout::style[].fg[c].wrap[], "a paragraph that wraps"];
 *     tp.open[0, layout::style[].row[].grow_x[1].gap[2]]; ... tp.close[];
 *   tp.close[];
 *   tp.end[];               // lay out
 *   tp.paint[buffer];       // draw
 *
 * Each axis sizes as FIT (its content), GROW (a share of what is left, by
 * weight), FIXED (cells) or PERCENT (of the parent's inner size). Children
 * flow in a ROW or a COLUMN with a gap; padding and a border inset the
 * content; leftover space aligns children (start / center / end). When
 * children do not fit, the widest shrinkable ones give way down to their
 * minimum (a text's longest word), and below it when even that does not fit.
 * Children are clipped to their parent's content box; a scrolling element
 * also lets its content keep its height and offsets it.
 */

mode[functional];

use[max, min from std::core::order];
use[term::screen];
use[term::text];
use[alloc, put, word from term::heapbuf];

// sizing modes
const FIT: i64     = 0;
const GROW: i64    = 1;
const FIXED: i64   = 2;
const PERCENT: i64 = 3;

// directions
const ROW: i64    = 0;
const COLUMN: i64 = 1;

// alignment
const START: i64  = 0;
const CENTER: i64 = 1;
const END: i64    = 2;

const NO_BORDER: i64 = 0 - 1;

// How an element looks and sizes. A plain value: each op returns a changed copy.
store Style {
    mut dir:         i64;
    mut wmode:       i64;
    mut wval:        i64;
    mut hmode:       i64;
    mut hval:        i64;
    mut pad_l:       i64;
    mut pad_t:       i64;
    mut pad_r:       i64;
    mut pad_b:       i64;
    mut gap_n:       i64;
    mut align_x:     i64;
    mut align_y:     i64;
    mut bg_c:        i64;
    mut fg_c:        i64;
    mut attrs:       i64;
    mut border_kind: i64;
    mut border_fg:   i64;
    mut wraps:       bool;
    mut talign:      i64;
    mut clips:       bool;

    op row[self: Style] return[Style] { mut s = self; set s.dir = ROW; return s; }
    op column[self: Style] return[Style] { mut s = self; set s.dir = COLUMN; return s; }

    op width[self: Style, n: i64] return[Style] { mut s = self; set s.wmode = FIXED; set s.wval = n; return s; }
    op height[self: Style, n: i64] return[Style] { mut s = self; set s.hmode = FIXED; set s.hval = n; return s; }
    op grow_x[
        self: Style,
        weight: i64,
    ] return[Style] { mut s = self; set s.wmode = GROW; set s.wval = weight; return s; }
    op grow_y[
        self: Style,
        weight: i64,
    ] return[Style] { mut s = self; set s.hmode = GROW; set s.hval = weight; return s; }
    op grow[self: Style] return[Style] { return self.grow_x[1].grow_y[1]; }
    op pct_x[self: Style, p: i64] return[Style] { mut s = self; set s.wmode = PERCENT; set s.wval = p; return s; }
    op pct_y[self: Style, p: i64] return[Style] { mut s = self; set s.hmode = PERCENT; set s.hval = p; return s; }

    op pad[self: Style, n: i64] return[Style] { return self.pad_x[n].pad_y[n]; }
    op pad_x[self: Style, n: i64] return[Style] { mut s = self; set s.pad_l = n; set s.pad_r = n; return s; }
    op pad_y[self: Style, n: i64] return[Style] { mut s = self; set s.pad_t = n; set s.pad_b = n; return s; }
    op pad4[self: Style, l: i64, t: i64, r: i64, b: i64] return[Style] {
        mut s       = self;
        set s.pad_l = l;
        set s.pad_t = t;
        set s.pad_r = r;
        set s.pad_b = b;
        return s;
    }
    op gap[self: Style, n: i64] return[Style] { mut s = self; set s.gap_n = n; return s; }

    // where leftover space goes: START, CENTER or END on each axis
    op align[
        self: Style,
        x: i64,
        y: i64,
    ] return[Style] { mut s = self; set s.align_x = x; set s.align_y = y; return s; }
    op center[self: Style] return[Style] { return self.align[CENTER, CENTER]; }

    op bg[self: Style, c: i64] return[Style] { mut s = self; set s.bg_c = c; return s; }
    op fg[self: Style, c: i64] return[Style] { mut s = self; set s.fg_c = c; return s; }
    op attr[self: Style, a: i64] return[Style] { mut s = self; set s.attrs = s.attrs | a; return s; }
    op bold[self: Style] return[Style] { return self.attr[screen::ATTR_BOLD]; }
    op dim[self: Style] return[Style] { return self.attr[screen::ATTR_DIM]; }
    op italic[self: Style] return[Style] { return self.attr[screen::ATTR_ITALIC]; }
    op underline[self: Style] return[Style] { return self.attr[screen::ATTR_UNDERLINE]; }
    op reverse[self: Style] return[Style] { return self.attr[screen::ATTR_INVERSE]; }
    // a hyperlink (screen::link[url]) on the element's text
    op link[self: Style, id: i64] return[Style] {
        mut s       = self;
        set s.attrs = screen::with_link[s.attrs, id];
        return s;
    }

    // a box-drawing border (screen::BORDER_*) in color c
    op border[
        self: Style,
        kind: i64,
        c: i64,
    ] return[Style] { mut s = self; set s.border_kind = kind; set s.border_fg = c; return s; }
    // text: wrap at word boundaries to the element's width
    op wrap[self: Style] return[Style] { mut s = self; set s.wraps = true; return s; }
    // text: alignment of each line (START, CENTER, END)
    op text_align[self: Style, a: i64] return[Style] { mut s = self; set s.talign = a; return s; }
    // hide what overflows the content box
    op clip[self: Style] return[Style] { mut s = self; set s.clips = true; return s; }
}

// fit on both axes, a row, no padding, transparent, the default foreground
func style[] return[Style] {
    return Style[
        dir = ROW,
        wmode = FIT,
        wval = 0,
        hmode = FIT,
        hval = 0,
        pad_l = 0,
        pad_t = 0,
        pad_r = 0,
        pad_b = 0,
        gap_n = 0,
        align_x = START,
        align_y = START,
        bg_c = screen::TRANSPARENT,
        fg_c = screen::default_fg[],
        attrs = 0,
        border_kind = NO_BORDER,
        border_fg = screen::default_fg[],
        wraps = false,
        talign = START,
        clips = false,
    ];
}

// ---- the tree --------------------------------------------------------------------------------------------

const NODE_MAX: i64  = 4096;
const TEXT_MAX: i64  = 262144;
const STACK_MAX: i64 = 128;

// node words
const N_PARENT: i64  = 0;
const N_FIRST: i64   = 1;
const N_LAST: i64    = 2;
const N_NEXT: i64    = 3;
const N_ID: i64      = 4;
const N_DIR: i64     = 5;
const N_WMODE: i64   = 6;
const N_WVAL: i64    = 7;
const N_HMODE: i64   = 8;
const N_HVAL: i64    = 9;
const N_PADL: i64    = 10;
const N_PADT: i64    = 11;
const N_PADR: i64    = 12;
const N_PADB: i64    = 13;
const N_GAP: i64     = 14;
const N_AX: i64      = 15;
const N_AY: i64      = 16;
const N_BG: i64      = 17;
const N_FG: i64      = 18;
const N_ATTR: i64    = 19;
const N_BORDER: i64  = 20;
const N_BFG: i64     = 21;
const N_TOFF: i64    = 22; // text (-1: a container)
const N_TLEN: i64    = 23;
const N_TITOFF: i64  = 24; // border title
const N_TITLEN: i64  = 25;
const N_X: i64       = 26;
const N_Y: i64       = 27;
const N_W: i64       = 28;
const N_H: i64       = 29;
const N_FITW: i64    = 30;
const N_MINW: i64    = 31;
const N_FITH: i64    = 32;
const N_MINH: i64    = 33;
const N_SCROLL: i64  = 34; // scroll offset, or -1: not a scrolling element
const N_WRAP: i64    = 35;
const N_TALIGN: i64  = 36;
const N_CLIP: i64    = 37;
const N_CONTENT: i64 = 38; // a scrolling element: its content's height
const N_BAR: i64     = 39; // a bar: its fill in thousandths (+1), or 0: not a bar
const N_IMAGE: i64   = 40; // an image's address, or 0
const N_WORDS: i64   = 42;

store tree {
    mut nodes:    i64;
    mut count:    i64;
    mut stack:    i64;
    mut depth:    i64;
    mut text:     i64; // this frame's strings
    mut text_len: i64;
    mut width:    i64;
    mut height:   i64;

    // a new frame on a w x h screen; node 0 is the root, a column filling it
    op begin[self: noescape ptr[tree], w: i64, h: i64] {
        @unsafe {
            set self.count    = 0;
            set self.depth    = 0;
            set self.text_len = 0;
            set self.width    = w;
            set self.height   = h;
            self.open[0, style[].column[].width[w].height[h]];
        };
    }

    // a node's word
    op get[self: noescape ptr[tree], n: i64, f: i64] return[i64] {
        @unsafe {
            return word[self.nodes, n * N_WORDS + f];
        };
    }

    op put[self: noescape ptr[tree], n: i64, f: i64, v: i64] {
        @unsafe {
            put[self.nodes, n * N_WORDS + f, v];
        };
    }

    // the node index of an element opened now, as a child of the open one
    op add[self: noescape ptr[tree], id: i64, s: Style] return[i64] {
        @unsafe {
            if[self.count >= NODE_MAX] {
                return 0 - 1;
            };
            expr n = self.count;
            set self.count += 1;
            mut i: i64 = 0;
            limit[i < N_WORDS][i += 1] {
                self.put[n, i, 0];
            };
            mut parent: i64 = 0 - 1;
            if[self.depth > 0] {
                set parent = word[self.stack, self.depth - 1];
            };
            self.put[n, N_PARENT, parent];
            self.put[n, N_FIRST, 0 - 1];
            self.put[n, N_LAST, 0 - 1];
            self.put[n, N_NEXT, 0 - 1];
            if[parent >= 0] {
                if[self.get[parent, N_LAST] < 0] {
                    self.put[parent, N_FIRST, n];
                } else {
                    self.put[self.get[parent, N_LAST], N_NEXT, n];
                };
                self.put[parent, N_LAST, n];
            };
            self.put[n, N_ID, id];
            self.put[n, N_DIR, s.dir];
            self.put[n, N_WMODE, s.wmode];
            self.put[n, N_WVAL, s.wval];
            self.put[n, N_HMODE, s.hmode];
            self.put[n, N_HVAL, s.hval];
            self.put[n, N_PADL, s.pad_l];
            self.put[n, N_PADT, s.pad_t];
            self.put[n, N_PADR, s.pad_r];
            self.put[n, N_PADB, s.pad_b];
            self.put[n, N_GAP, s.gap_n];
            self.put[n, N_AX, s.align_x];
            self.put[n, N_AY, s.align_y];
            self.put[n, N_BG, s.bg_c];
            self.put[n, N_FG, s.fg_c];
            self.put[n, N_ATTR, s.attrs];
            self.put[n, N_BORDER, s.border_kind];
            self.put[n, N_BFG, s.border_fg];
            self.put[n, N_TOFF, 0 - 1];
            self.put[n, N_SCROLL, 0 - 1];
            self.put[n, N_WRAP, s.wraps as i64];
            self.put[n, N_TALIGN, s.talign];
            self.put[n, N_CLIP, s.clips as i64];
            return n;
        };
    }

    // open an element; its children follow until close
    op open[self: noescape ptr[tree], id: i64, s: Style] return[i64] {
        @unsafe {
            expr n = self.add[id, s];
            if[n >= 0 && self.depth < STACK_MAX] {
                put[self.stack, self.depth, n];
                set self.depth += 1;
            };
            return n;
        };
    }

    op close[self: noescape ptr[tree]] {
        @unsafe {
            if[self.depth > 1] {
                set self.depth -= 1;
            };
        };
    }

    // the element open now
    op top[self: noescape ptr[tree]] return[i64] {
        @unsafe {
            return word[self.stack, self.depth - 1];
        };
    }

    // a text element (no children)
    op leaf_text[self: noescape ptr[tree], id: i64, s: Style, t: str] return[i64] {
        expr n = self.add[id, s];
        if[n >= 0] {
            expr off = self.keep[t];
            self.put[n, N_TOFF, off];
            self.put[n, N_TLEN, min[t.len as i64, TEXT_MAX - off]];
        };
        return n;
    }

    // a horizontal bar filled to permille / 1000 of its width, in eighths of
    // a cell (style.fg the fill, style.bg the rest)
    op bar[self: noescape ptr[tree], id: i64, s: Style, permille: i64] return[i64] {
        expr n = self.add[id, s];
        if[n >= 0] {
            self.put[n, N_BAR, max[0, min[permille, 1000]] + 1];
        };
        return n;
    }

    // an image filling the element (style: its size in cells)
    op image[self: noescape ptr[tree], id: i64, s: Style, img: noescape ptr[screen::image]] return[i64] {
        @unsafe {
            expr n = self.add[id, s];
            if[n >= 0] {
                self.put[n, N_IMAGE, bitcast[img, i64]];
            };
            return n;
        };
    }

    // a title on node n's top border
    op title[self: noescape ptr[tree], n: i64, t: str] {
        if[n >= 0] {
            expr off = self.keep[t];
            self.put[n, N_TITOFF, off];
            self.put[n, N_TITLEN, min[t.len as i64, TEXT_MAX - off]];
        };
    }

    // node n scrolls its content by `offset` rows (clamped by layout)
    op scroll[self: noescape ptr[tree], n: i64, offset: i64] {
        if[n >= 0] {
            self.put[n, N_SCROLL, max[offset, 0]];
            self.put[n, N_CLIP, 1];
        };
    }

    // copy t into this frame's text; its offset
    op keep[self: noescape ptr[tree], t: str] return[i64] {
        @unsafe {
            expr off   = self.text_len;
            expr n     = min[t.len as i64, TEXT_MAX - off];
            mut i: i64 = 0;
            limit[i < n][i += 1] {
                set deref[bitcast[self.text + off + i, rawptr], u8] = t[i];
            };
            set self.text_len += n;
            return off;
        };
    }

    op str_at[self: noescape ptr[tree], off: i64, n: i64] return[str] {
        @unsafe {
            return view[bitcast[self.text + off, ptr[u8]], n] as str;
        };
    }

    op text_of[self: noescape ptr[tree], n: i64] return[str] {
        return self.str_at[self.get[n, N_TOFF], self.get[n, N_TLEN]];
    }

    // lay out the frame
    op end[self: noescape ptr[tree]] {
        lay_out[self];
    }

    op paint[self: noescape ptr[tree], b: noescape ptr[screen::buffer]] {
        paint_node[self, 0, b];
    }

    // where node n ended up
    op x[self: noescape ptr[tree], n: i64] return[i64] { return self.get[n, N_X]; }
    op y[self: noescape ptr[tree], n: i64] return[i64] { return self.get[n, N_Y]; }
    op w[self: noescape ptr[tree], n: i64] return[i64] { return self.get[n, N_W]; }
    op h[self: noescape ptr[tree], n: i64] return[i64] { return self.get[n, N_H]; }

    // a scrolling node's content height and its visible height
    op content_height[self: noescape ptr[tree], n: i64] return[i64] { return self.get[n, N_CONTENT]; }
    op inner_height[self: noescape ptr[tree], n: i64] return[i64] { return self.get[n, N_H] - inset_y[self, n]; }
}

func tree_new[] return[tree] {
    return tree[
        nodes = alloc[NODE_MAX * N_WORDS * 8],
        count = 0,
        stack = alloc[STACK_MAX * 8],
        depth = 0,
        text = alloc[TEXT_MAX],
        text_len = 0,
        width = 0,
        height = 0,
    ];
}

// ---- text wrapping ---------------------------------------------------------------------------------------

// The end of the line that starts at byte `at` of s when lines are `width`
// columns (width < 0: no wrapping; lines end only at newlines). Packed as
// end | next << 32: the line is s[at until end], the next starts at next.
func line_end[s: str, at: i64, width: i64] return[i64] {
    expr n       = s.len as i64;
    mut i        = at;
    mut col: i64 = 0;
    mut brk: i64 = 0 - 1; // the last space that could end the line
    limit[i < n] {
        expr c = s[i] as i64;
        if[c == 10] {
            return i | ((i + 1) << 32);
        };
        expr len = text::cluster_end[s, i] - i;
        expr cw  = text::cluster_width[s, i, i + len];
        if[width >= 0 && col + cw > width && c != 32] {
            if[brk > at] {
                // break at the last space; the next line starts after the spaces
                mut nx = brk;
                limit[nx < n && s[nx] == 32][nx += 1] {
                };
                return brk | (nx << 32);
            };
            if[i == at] {
                // a character wider than the line: take it anyway
                return (i + len) | ((i + len) << 32);
            };
            return i | (i << 32);
        };
        if[c == 32 && i > at] {
            set brk = i;
        };
        set col += cw;
        set i += len;
    };
    return n | (n << 32);
}

// lines of s at width (width < 0: unwrapped)
func line_count[s: str, width: i64] return[i64] {
    expr n = s.len as i64;
    if[n == 0] {
        return 1;
    };
    mut lines: i64 = 0;
    mut at: i64    = 0;
    limit[at < n] {
        set lines += 1;
        expr e = line_end[s, at, width];
        set at = e >> 32;
        if[at >= n && n > 0 && s[n - 1] == 10 && (e & 4294967295) == n - 1] {
            set lines += 1;
        };
    };
    return lines;
}

// the widest line of s, unwrapped
private func widest_line[s: str] return[i64] {
    expr n      = s.len as i64;
    mut best    = 0;
    mut at: i64 = 0;
    limit[at < n] {
        expr e   = line_end[s, at, 0 - 1];
        set best = max[best, text::width[s[(at as u64) until ((e & 4294967295) as u64)]]];
        set at   = e >> 32;
    };
    return best;
}

// the widest word of s
private func widest_word[s: str] return[i64] {
    expr n     = s.len as i64;
    mut best   = 0;
    mut col    = 0;
    mut i: i64 = 0;
    limit[i < n] {
        expr c = s[i] as i64;
        if[c == 32 || c == 10] {
            set col = 0;
            set i += 1;
            continue;
        };
        expr e = text::cluster_end[s, i];
        set col += text::cluster_width[s, i, e];
        set best = max[best, col];
        set i    = e;
    };
    return best;
}

// ---- layout ----------------------------------------------------------------------------------------------

private func has_border[t: noescape ptr[tree], n: i64] return[i64] {
    if[t.get[n, N_BORDER] >= 0] {
        return 1;
    };
    return 0;
}

func inset_x[t: noescape ptr[tree], n: i64] return[i64] {
    return t.get[n, N_PADL] + t.get[n, N_PADR] + 2 * has_border[t, n];
}

func inset_y[t: noescape ptr[tree], n: i64] return[i64] {
    return t.get[n, N_PADT] + t.get[n, N_PADB] + 2 * has_border[t, n];
}

private func child_count[t: noescape ptr[tree], n: i64] return[i64] {
    mut k: i64 = 0;
    mut c      = t.get[n, N_FIRST];
    limit[c >= 0] {
        set k += 1;
        set c = t.get[c, N_NEXT];
    };
    return k;
}

func lay_out[t: noescape ptr[tree]] {
    @unsafe {
        if[t.count == 0] {
            return;
        };
        fit_width[t, 0];
        t.put[0, N_W, t.width];
        size_children[t, 0, true];
        fit_height[t, 0];
        t.put[0, N_H, t.height];
        size_children[t, 0, false];
        t.put[0, N_X, 0];
        t.put[0, N_Y, 0];
        place[t, 0];
    };
}

// fit and minimum widths, bottom up
private func fit_width[t: noescape ptr[tree], n: i64] {
    mut c = t.get[n, N_FIRST];
    limit[c >= 0] {
        fit_width[t, c];
        set c = t.get[c, N_NEXT];
    };
    expr ins     = inset_x[t, n];
    mut fit: i64 = 0;
    mut mn: i64  = 0;
    if[t.get[n, N_TOFF] >= 0] {
        expr s  = t.text_of[n];
        set fit = widest_line[s];
        set mn  = fit;
        if[t.get[n, N_WRAP] != 0] {
            set mn = widest_word[s];
        };
    } else {
        expr row = t.get[n, N_DIR] == ROW;
        expr k   = child_count[t, n];
        set c    = t.get[n, N_FIRST];
        limit[c >= 0] {
            mut cf = t.get[c, N_FITW];
            mut cm = t.get[c, N_MINW];
            if[t.get[c, N_WMODE] == PERCENT] {
                set cf = 0;
                set cm = 0;
            };
            if[row] {
                set fit += cf;
                set mn += cm;
            } else {
                set fit = max[fit, cf];
                set mn  = max[mn, cm];
            };
            set c = t.get[c, N_NEXT];
        };
        if[row && k > 1] {
            set fit += (k - 1) * t.get[n, N_GAP];
            set mn += (k - 1) * t.get[n, N_GAP];
        };
    };
    set fit += ins;
    set mn += ins;
    if[t.get[n, N_WMODE] == FIXED] {
        set fit = t.get[n, N_WVAL];
        set mn  = fit;
    };
    t.put[n, N_FITW, fit];
    t.put[n, N_MINW, min[mn, fit]];
}

// fit and minimum heights, bottom up (widths are known: text wraps to them)
private func fit_height[t: noescape ptr[tree], n: i64] {
    mut c = t.get[n, N_FIRST];
    limit[c >= 0] {
        fit_height[t, c];
        set c = t.get[c, N_NEXT];
    };
    expr ins     = inset_y[t, n];
    mut fit: i64 = 0;
    mut mn: i64  = 0;
    if[t.get[n, N_TOFF] >= 0] {
        mut wrap_w: i64 = 0 - 1;
        if[t.get[n, N_WRAP] != 0] {
            set wrap_w = max[t.get[n, N_W] - inset_x[t, n], 1];
        };
        set fit = line_count[t.text_of[n], wrap_w];
        set mn  = fit;
    } else {
        expr col = t.get[n, N_DIR] == COLUMN;
        expr k   = child_count[t, n];
        set c    = t.get[n, N_FIRST];
        limit[c >= 0] {
            mut cf = t.get[c, N_FITH];
            mut cm = t.get[c, N_MINH];
            if[t.get[c, N_HMODE] == PERCENT] {
                set cf = 0;
                set cm = 0;
            };
            if[col] {
                set fit += cf;
                set mn += cm;
            } else {
                set fit = max[fit, cf];
                set mn  = max[mn, cm];
            };
            set c = t.get[c, N_NEXT];
        };
        if[col && k > 1] {
            set fit += (k - 1) * t.get[n, N_GAP];
            set mn += (k - 1) * t.get[n, N_GAP];
        };
        if[t.get[n, N_SCROLL] >= 0] {
            // a scrolling element can be as short as its insets
            set mn = 0;
        };
    };
    set fit += ins;
    set mn += ins;
    if[t.get[n, N_HMODE] == FIXED] {
        set fit = t.get[n, N_HVAL];
        set mn  = fit;
    };
    t.put[n, N_FITH, fit];
    t.put[n, N_MINH, min[mn, fit]];
}

/*
 * Sizes n's children on one axis (x: widths, else heights), then theirs,
 * top down. Along the flow axis leftover space goes to GROW children by
 * weight, a shortfall comes out of the largest shrinkable children; across
 * it, GROW fills and FIT is capped.
 */
private func size_children[t: noescape ptr[tree], n: i64, x: bool] {
    mut size_f = N_W;
    mut mode_f = N_WMODE;
    mut val_f  = N_WVAL;
    mut fit_f  = N_FITW;
    mut min_f  = N_MINW;
    mut inner  = t.get[n, N_W] - inset_x[t, n];
    mut main   = t.get[n, N_DIR] == ROW;
    if[!x] {
        set size_f = N_H;
        set mode_f = N_HMODE;
        set val_f  = N_HVAL;
        set fit_f  = N_FITH;
        set min_f  = N_MINH;
        set inner  = t.get[n, N_H] - inset_y[t, n];
        set main   = t.get[n, N_DIR] == COLUMN;
    };
    set inner = max[inner, 0];
    expr k    = child_count[t, n];
    if[k == 0] {
        return;
    };
    // first sizes
    mut used: i64    = 0;
    mut weights: i64 = 0;
    mut c            = t.get[n, N_FIRST];
    limit[c >= 0] {
        expr mode = t.get[c, mode_f];
        mut s     = t.get[c, fit_f];
        if[mode == FIXED] {
            set s = t.get[c, val_f];
        } elif[mode == PERCENT] {
            set s = inner * t.get[c, val_f] / 100;
        } elif[!main && mode == GROW] {
            set s = inner;
        } elif[!main] {
            set s = min[s, inner];
        };
        if[mode == GROW] {
            set weights += max[t.get[c, val_f], 1];
        };
        t.put[c, size_f, max[s, 0]];
        set used += max[s, 0];
        set c = t.get[c, N_NEXT];
    };
    if[main] {
        set used += (k - 1) * t.get[n, N_GAP];
        mut left = inner - used;
        if[left > 0 && weights > 0] {
            // grow, by weight; the remainder one cell at a time from the first
            expr total = left;
            set c      = t.get[n, N_FIRST];
            limit[c >= 0] {
                if[t.get[c, mode_f] == GROW] {
                    expr share = total * max[t.get[c, val_f], 1] / weights;
                    t.put[c, size_f, t.get[c, size_f] + share];
                    set left -= share;
                };
                set c = t.get[c, N_NEXT];
            };
            set c = t.get[n, N_FIRST];
            limit[c >= 0 && left > 0] {
                if[t.get[c, mode_f] == GROW] {
                    t.put[c, size_f, t.get[c, size_f] + 1];
                    set left -= 1;
                };
                set c = t.get[c, N_NEXT];
            };
        };
        // too much: the largest shrinkable child gives a cell, until it fits
        // (a scrolling element's content keeps its height)
        expr scrolls = !x && t.get[n, N_SCROLL] >= 0;
        if[scrolls] {
            t.put[n, N_CONTENT, used];
        };
        // first down to each child's minimum, then, still too much, below it
        // (what no longer fits is clipped)
        mut floor = true;
        limit[left < 0 && !scrolls] {
            mut best: i64   = 0 - 1;
            mut best_s: i64 = 0;
            set c           = t.get[n, N_FIRST];
            limit[c >= 0] {
                mut lowest: i64 = 0;
                if[floor] {
                    set lowest = t.get[c, min_f];
                };
                if[t.get[c, mode_f] != FIXED && t.get[c, size_f] > lowest && t.get[c, size_f] > best_s] {
                    set best   = c;
                    set best_s = t.get[c, size_f];
                };
                set c = t.get[c, N_NEXT];
            };
            if[best < 0 && floor] {
                set floor = false;
                continue;
            };
            if[best < 0] {
                break;
            };
            t.put[best, size_f, best_s - 1];
            set left += 1;
        };
    };
    set c = t.get[n, N_FIRST];
    limit[c >= 0] {
        size_children[t, c, x];
        set c = t.get[c, N_NEXT];
    };
}

// positions, top down
private func place[t: noescape ptr[tree], n: i64] {
    expr b   = has_border[t, n];
    expr ix  = t.get[n, N_X] + t.get[n, N_PADL] + b;
    mut iy   = t.get[n, N_Y] + t.get[n, N_PADT] + b;
    expr iw  = max[t.get[n, N_W] - inset_x[t, n], 0];
    expr ih  = max[t.get[n, N_H] - inset_y[t, n], 0];
    expr row = t.get[n, N_DIR] == ROW;
    expr gap = t.get[n, N_GAP];
    // the flow axis: what the children take, and where leftover space goes
    mut used: i64 = 0;
    mut k: i64    = 0;
    mut c         = t.get[n, N_FIRST];
    limit[c >= 0] {
        if[row] {
            set used += t.get[c, N_W];
        } else {
            set used += t.get[c, N_H];
        };
        set k += 1;
        set c = t.get[c, N_NEXT];
    };
    if[k > 1] {
        set used += (k - 1) * gap;
    };
    if[t.get[n, N_SCROLL] >= 0] {
        // clamp the offset to the content
        expr most = max[t.get[n, N_CONTENT] - ih, 0];
        t.put[n, N_SCROLL, min[t.get[n, N_SCROLL], most]];
        set iy -= t.get[n, N_SCROLL];
    };
    mut pos: i64 = 0;
    mut free     = ih - used;
    mut align    = t.get[n, N_AY];
    if[row] {
        set free  = iw - used;
        set align = t.get[n, N_AX];
    };
    if[free > 0 && align == CENTER] {
        set pos = free / 2;
    } elif[free > 0 && align == END] {
        set pos = free;
    };
    set c = t.get[n, N_FIRST];
    limit[c >= 0] {
        if[row] {
            t.put[c, N_X, ix + pos];
            expr room    = ih - t.get[c, N_H];
            mut off: i64 = 0;
            if[room > 0 && t.get[n, N_AY] == CENTER] {
                set off = room / 2;
            } elif[room > 0 && t.get[n, N_AY] == END] {
                set off = room;
            };
            t.put[c, N_Y, iy + off];
            set pos += t.get[c, N_W] + gap;
        } else {
            t.put[c, N_Y, iy + pos];
            expr room    = iw - t.get[c, N_W];
            mut off: i64 = 0;
            if[room > 0 && t.get[n, N_AX] == CENTER] {
                set off = room / 2;
            } elif[room > 0 && t.get[n, N_AX] == END] {
                set off = room;
            };
            t.put[c, N_X, ix + off];
            set pos += t.get[c, N_H] + gap;
        };
        place[t, c];
        set c = t.get[c, N_NEXT];
    };
}

// ---- painting --------------------------------------------------------------------------------------------

func paint_node[t: noescape ptr[tree], n: i64, b: noescape ptr[screen::buffer]] {
    expr x = t.get[n, N_X];
    expr y = t.get[n, N_Y];
    expr w = t.get[n, N_W];
    expr h = t.get[n, N_H];
    if[w <= 0 || h <= 0] {
        return;
    };
    expr bg = t.get[n, N_BG];
    if[screen::alpha[bg] > 0] {
        b.fill_rect[x, y, w, h, bg];
    };
    expr border = t.get[n, N_BORDER];
    if[border >= 0] {
        b.draw_box[x, y, w, h, border, t.get[n, N_BFG], bg, false, t.str_at[t.get[n, N_TITOFF], t.get[n, N_TITLEN]]];
    };
    expr bw = has_border[t, n];
    expr ix = x + t.get[n, N_PADL] + bw;
    expr iy = y + t.get[n, N_PADT] + bw;
    expr iw = w - inset_x[t, n];
    expr ih = h - inset_y[t, n];
    if[t.get[n, N_IMAGE] != 0] {
        @unsafe {
            b.draw_image[ix, iy, iw, ih, bitcast[t.get[n, N_IMAGE], ptr[screen::image]]];
        };
        return;
    };
    if[t.get[n, N_BAR] > 0] {
        paint_bar[t, n, b, ix, iy, iw, ih];
        return;
    };
    if[t.get[n, N_TOFF] >= 0] {
        b.push_scissor[ix, iy, max[iw, 0], max[ih, 0]];
        paint_text[t, n, b, ix, iy, iw, ih];
        b.pop_scissor[];
        return;
    };
    // children never paint outside their parent's content box
    expr clip = true;
    if[clip] {
        b.push_scissor[ix, iy, max[iw, 0], max[ih, 0]];
    };
    mut c = t.get[n, N_FIRST];
    limit[c >= 0] {
        paint_node[t, c, b];
        set c = t.get[c, N_NEXT];
    };
    if[clip] {
        b.pop_scissor[];
    };
}

private func paint_text[
    t: noescape ptr[tree],
    n: i64,
    b: noescape ptr[screen::buffer],
    ix: i64,
    iy: i64,
    iw: i64,
    ih: i64,
] {
    expr s          = t.text_of[n];
    expr len        = s.len as i64;
    mut wrap_w: i64 = 0 - 1;
    if[t.get[n, N_WRAP] != 0] {
        set wrap_w = max[iw, 1];
    };
    expr fg      = t.get[n, N_FG];
    expr attr    = t.get[n, N_ATTR];
    expr ta      = t.get[n, N_TALIGN];
    mut at: i64  = 0;
    mut row: i64 = 0;
    limit[at < len && row < ih] {
        expr e       = line_end[s, at, wrap_w];
        expr line    = s[(at as u64) until ((e & 4294967295) as u64)];
        expr lw      = text::width[line];
        mut off: i64 = 0;
        if[ta == CENTER && iw > lw] {
            set off = (iw - lw) / 2;
        } elif[ta == END && iw > lw] {
            set off = iw - lw;
        };
        b.draw_text[ix + off, iy + row, line, fg, screen::TRANSPARENT, attr];
        set row += 1;
        set at = e >> 32;
    };
}

// eighths of a cell, left-aligned: ▏▎▍▌▋▊▉█
expr EIGHTHS: array[i64, 8] = [9615, 9614, 9613, 9612, 9611, 9610, 9609, 9608];

private func paint_bar[
    t: noescape ptr[tree],
    n: i64,
    b: noescape ptr[screen::buffer],
    ix: i64,
    iy: i64,
    iw: i64,
    ih: i64,
] {
    expr fill  = (t.get[n, N_BAR] - 1) * iw * 8 / 1000;
    expr fg    = t.get[n, N_FG];
    expr bg    = t.get[n, N_BG];
    mut r: i64 = 0;
    limit[r < ih][r += 1] {
        mut k: i64 = 0;
        limit[k < iw][k += 1] {
            expr e = fill - k * 8;
            if[e >= 8] {
                b.cell[ix + k, iy + r, EIGHTHS[7], fg, bg, 0];
            } elif[e > 0] {
                b.cell[ix + k, iy + r, EIGHTHS[e - 1], fg, bg, 0];
            };
        };
    };
}
