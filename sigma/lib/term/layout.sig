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
 *
 * A border can be limited to some sides (border_sides) and drawn with other
 * characters (border_char). A floating element (float_at, float_above,
 * float_below) is out of the flow: it takes no room, is placed against its
 * parent, is not clipped by it, and is painted over everything else.
 */

mode[functional];

use[max, min from std::core::order];
use[term::border];
use[term::paint];
use[term::screen];
use[term::text];
use[widest_line, widest_word from term::wrap];
export use[line_count from term::wrap];
export use[
    CENTER,
    CHAR_BOTTOM,
    CHAR_BOTTOM_LEFT,
    CHAR_BOTTOM_RIGHT,
    CHAR_LEFT,
    CHAR_RIGHT,
    CHAR_TOP,
    CHAR_TOP_LEFT,
    CHAR_TOP_RIGHT,
    COLUMN,
    END,
    FIT,
    FIXED,
    FLOAT_ABOVE,
    FLOAT_AT,
    FLOAT_BELOW,
    GROW,
    NO_BORDER,
    NO_FLOAT,
    PERCENT,
    ROW,
    SIDE_ALL,
    SIDE_BOTTOM,
    SIDE_LEFT,
    SIDE_RIGHT,
    SIDE_TOP,
    START,
    Style,
    style,
    from term::boxstyle
];
use[Block, alloc, grow, next_cap, put, put_byte, text_at, word from term::heapbuf];

// ---- the tree --------------------------------------------------------------------------------------------

const NODE_CAP: i64  = 512; // room to start with; both grow as needed
const TEXT_CAP: i64  = 16384;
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
const N_SIDES: i64   = 41;
const N_FLOAT: i64   = 42; // NO_FLOAT or FLOAT_*
const N_FLOATX: i64  = 43;
const N_FLOATY: i64  = 44;
const N_LAYER: i64   = 45; // 0 in the flow; else the paint layer of its float
const N_CHARS: i64   = 46; // eight words: the border characters
const N_STATE: i64   = 54; // a custom element: its state,
const N_PAINT: i64   = 55; // how to paint it (0: not custom)
const N_MEASURE: i64 = 56; // and how tall it is at a width
const N_ANCHOR: i64  = 57; // a scrolling element: the child it scrolls to (+1),
const N_ASHIFT: i64  = 58; // and how many rows past that child's top
const N_WORDS: i64   = 59;

const LAYER_SHIFT: i64 = 4294967296;

store tree {
    mut nodes:    Block;
    mut count:    i64;
    mut stack:    Block;
    mut depth:    i64;
    mut text:     Block; // this frame's strings
    mut text_len: i64;
    mut width:    i64;
    mut height:   i64;
    mut node_cap: i64; // nodes and bytes the blocks hold
    mut text_cap: i64;

    // a new frame on a w x h screen; node 0 is the root, a column filling it
    op begin[self: noescape ptr[tree], w: i64, h: i64] {
        set self.count    = 0;
        set self.depth    = 0;
        set self.text_len = 0;
        set self.width    = w;
        set self.height   = h;
        self.open[0, style[].column[].width[w].height[h]];
    }

    // a node's word
    op get[self: noescape ptr[tree], n: i64, f: i64] return[i64] {
        return word[self.nodes, n * N_WORDS + f];
    }

    op put[self: noescape ptr[tree], n: i64, f: i64, v: i64] {
        put[self.nodes, n * N_WORDS + f, v];
    }

    // the node index of an element opened now, as a child of the open one
    op add[self: noescape ptr[tree], id: i64, s: Style] return[i64] {
        if[self.count >= self.node_cap] {
            expr more         = next_cap[self.node_cap, self.count + 1];
            set self.nodes    = grow[self.nodes, self.count * N_WORDS * 8, more * N_WORDS * 8];
            set self.node_cap = more;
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
        self.put[n, N_SIDES, s.sides];
        self.put[n, N_FLOAT, s.float_mode];
        self.put[n, N_FLOATX, s.float_x];
        self.put[n, N_FLOATY, s.float_y];
        set i = 0;
        limit[i < 8][i += 1] {
            self.put[n, N_CHARS + i, s.chars[i]];
        };
        // a float starts a layer; its descendants are in it
        if[s.float_mode != NO_FLOAT] {
            self.put[n, N_LAYER, (s.z_index + 1) * LAYER_SHIFT + n];
        } elif[parent >= 0] {
            self.put[n, N_LAYER, self.get[parent, N_LAYER]];
        };
        return n;
    }

    // open an element; its children follow until close
    op open[self: noescape ptr[tree], id: i64, s: Style] return[i64] {
        expr n = self.add[id, s];
        if[n >= 0 && self.depth < STACK_MAX] {
            put[self.stack, self.depth, n];
            set self.depth += 1;
        };
        return n;
    }

    op close[self: noescape ptr[tree]] {
        if[self.depth > 1] {
            set self.depth -= 1;
        };
    }

    // the element open now
    op top[self: noescape ptr[tree]] return[i64] {
        return word[self.stack, self.depth - 1];
    }

    // a text element (no children)
    op leaf_text[self: noescape ptr[tree], id: i64, s: Style, t: str] return[i64] {
        expr n = self.add[id, s];
        if[n >= 0] {
            expr off = self.keep[t];
            self.put[n, N_TOFF, off];
            self.put[n, N_TLEN, t.len as i64];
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

    /*
     * An element the program draws itself. paint[state, buffer, x, y, w, h]
     * gets the cell buffer's address (bitcast it to ptr[screen::buffer]) and
     * the content box, already clipped; measure[state, width] says how many
     * rows it wants when its height is FIT. A FIT width grows instead.
     */
    op custom[
        self: noescape ptr[tree],
        id: i64,
        s: Style,
        state: i64,
        paint: func[i64, i64, i64, i64, i64, i64] return[void],
        measure: func[i64, i64] return[i64],
    ] return[i64] {
        mut style = s;
        if[style.wmode == FIT] {
            set style = style.grow_x[1];
        };
        expr n = self.add[id, style];
        if[n >= 0] {
            self.put[n, N_STATE, state];
            @unsafe {
                self.put[n, N_PAINT, bitcast[paint, i64]];
                self.put[n, N_MEASURE, bitcast[measure, i64]];
            };
        };
        return n;
    }

    // a title on node n's top border
    op title[self: noescape ptr[tree], n: i64, t: str] {
        if[n >= 0] {
            expr off = self.keep[t];
            self.put[n, N_TITOFF, off];
            self.put[n, N_TITLEN, t.len as i64];
        };
    }

    // node n scrolls its content by `offset` rows (clamped by layout)
    op scroll[self: noescape ptr[tree], n: i64, offset: i64] {
        if[n >= 0] {
            self.put[n, N_SCROLL, max[offset, 0]];
            self.put[n, N_CLIP, 1];
        };
    }

    // Scrolling node n puts its child `child` `shift` rows above the top
    // edge (negative: below it), whatever the rows before the child come to;
    // the content still does not leave a gap at either end.
    op scroll_to_child[self: noescape ptr[tree], n: i64, child: i64, shift: i64] {
        if[n >= 0 && child >= 0] {
            self.put[n, N_ANCHOR, child + 1];
            self.put[n, N_ASHIFT, shift];
        };
    }

    // copy t into this frame's text; its offset
    op keep[self: noescape ptr[tree], t: str] return[i64] {
        expr off = self.text_len;
        expr n   = t.len as i64;
        if[off + n > self.text_cap] {
            expr more         = next_cap[self.text_cap, off + n];
            set self.text     = grow[self.text, off, more];
            set self.text_cap = more;
        };
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            put_byte[self.text, off + i, t[i] as i64];
        };
        set self.text_len += n;
        return off;
    }

    op str_at[self: noescape ptr[tree], off: i64, n: i64] return[str] {
        return text_at[self.text.from[off], n];
    }

    op text_of[self: noescape ptr[tree], n: i64] return[str] {
        return self.str_at[self.get[n, N_TOFF], self.get[n, N_TLEN]];
    }

    // lay out the frame
    op end[self: noescape ptr[tree]] {
        lay_out[self];
    }

    // the flow first, then the floating elements, lowest layer first
    op paint[self: noescape ptr[tree], b: noescape ptr[screen::buffer]] {
        paint_node[self, 0, b];
        mut n = self.next_float[0];
        limit[n >= 0] {
            paint_node[self, n, b];
            set n = self.next_float[self.get[n, N_LAYER]];
        };
    }

    // the floating element with the lowest layer above `layer`, or -1
    op next_float[self: noescape ptr[tree], layer: i64] return[i64] {
        mut best: i64 = 0 - 1;
        mut low: i64  = 0;
        mut n: i64    = 0;
        limit[n < self.count][n += 1] {
            expr l = self.get[n, N_LAYER];
            if[self.get[n, N_FLOAT] != NO_FLOAT && l > layer && (best < 0 || l < low)] {
                set best = n;
                set low  = l;
            };
        };
        return best;
    }

    // whether node n is painted over node m
    op above[self: noescape ptr[tree], n: i64, m: i64] return[bool] {
        expr a = self.get[n, N_LAYER];
        expr c = self.get[m, N_LAYER];
        return a > c || (a == c && n > m);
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
        nodes = alloc[NODE_CAP * N_WORDS * 8],
        count = 0,
        stack = alloc[STACK_MAX * 8],
        depth = 0,
        text = alloc[TEXT_CAP],
        text_len = 0,
        width = 0,
        height = 0,
        node_cap = NODE_CAP,
        text_cap = TEXT_CAP,
    ];
}

// ---- layout ----------------------------------------------------------------------------------------------

// the cells (0 or 1) node n's border takes on one side (SIDE_*)
func border_on[t: noescape ptr[tree], n: i64, side: i64] return[i64] {
    if[t.get[n, N_BORDER] >= 0 && (t.get[n, N_SIDES] & side) != 0] {
        return 1;
    };
    return 0;
}

// where the content box starts, from the node's left and top edges
func lead_x[t: noescape ptr[tree], n: i64] return[i64] {
    return t.get[n, N_PADL] + border_on[t, n, SIDE_LEFT];
}

func lead_y[t: noescape ptr[tree], n: i64] return[i64] {
    return t.get[n, N_PADT] + border_on[t, n, SIDE_TOP];
}

func inset_x[t: noescape ptr[tree], n: i64] return[i64] {
    return lead_x[t, n] + t.get[n, N_PADR] + border_on[t, n, SIDE_RIGHT];
}

func inset_y[t: noescape ptr[tree], n: i64] return[i64] {
    return lead_y[t, n] + t.get[n, N_PADB] + border_on[t, n, SIDE_BOTTOM];
}

private func child_count[t: noescape ptr[tree], n: i64] return[i64] {
    mut k: i64 = 0;
    mut c      = t.get[n, N_FIRST];
    limit[c >= 0] {
        if[t.get[c, N_FLOAT] == NO_FLOAT] {
            set k += 1;
        };
        set c = t.get[c, N_NEXT];
    };
    return k;
}

func lay_out[t: noescape ptr[tree]] {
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
            if[t.get[c, N_FLOAT] != NO_FLOAT] {
                set c = t.get[c, N_NEXT];
                continue;
            };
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
    } elif[t.get[n, N_PAINT] != 0] {
        @unsafe {
            expr measure = bitcast[t.get[n, N_MEASURE], func[i64, i64] return[i64]];
            set fit      = max[measure[t.get[n, N_STATE], max[t.get[n, N_W] - inset_x[t, n], 0]], 0];
        };
    } else {
        expr col = t.get[n, N_DIR] == COLUMN;
        expr k   = child_count[t, n];
        set c    = t.get[n, N_FIRST];
        limit[c >= 0] {
            if[t.get[c, N_FLOAT] != NO_FLOAT] {
                set c = t.get[c, N_NEXT];
                continue;
            };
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
    // first sizes
    mut used: i64    = 0;
    mut weights: i64 = 0;
    mut c            = t.get[n, N_FIRST];
    limit[c >= 0] {
        if[t.get[c, N_FLOAT] != NO_FLOAT] {
            size_float[t, n, c, x];
            set c = t.get[c, N_NEXT];
            continue;
        };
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
    if[main && k > 0] {
        set used += (k - 1) * t.get[n, N_GAP];
        mut left = inner - used;
        if[left > 0 && weights > 0] {
            // grow, by weight; the remainder one cell at a time from the first
            expr total = left;
            set c      = t.get[n, N_FIRST];
            limit[c >= 0] {
                if[t.get[c, N_FLOAT] == NO_FLOAT && t.get[c, mode_f] == GROW] {
                    expr share = total * max[t.get[c, val_f], 1] / weights;
                    t.put[c, size_f, t.get[c, size_f] + share];
                    set left -= share;
                };
                set c = t.get[c, N_NEXT];
            };
            set c = t.get[n, N_FIRST];
            limit[c >= 0 && left > 0] {
                if[t.get[c, N_FLOAT] == NO_FLOAT && t.get[c, mode_f] == GROW] {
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
                if[t.get[c, N_FLOAT] == NO_FLOAT && t.get[c, mode_f] != FIXED && t.get[c, size_f] > lowest && t.get[c, size_f] > best_s] {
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

// a floating child's size on one axis: against its parent's whole box, a FIT
// one no larger than the screen
private func size_float[t: noescape ptr[tree], n: i64, c: i64, x: bool] {
    mut mode   = t.get[c, N_HMODE];
    mut value  = t.get[c, N_HVAL];
    mut fit    = t.get[c, N_FITH];
    mut outer  = t.get[n, N_H];
    mut most   = t.height;
    mut size_f = N_H;
    if[x] {
        set mode   = t.get[c, N_WMODE];
        set value  = t.get[c, N_WVAL];
        set fit    = t.get[c, N_FITW];
        set outer  = t.get[n, N_W];
        set most   = t.width;
        set size_f = N_W;
    };
    mut s = min[fit, most];
    if[mode == FIXED] {
        set s = value;
    } elif[mode == PERCENT] {
        set s = outer * value / 100;
    } elif[mode == GROW] {
        set s = outer;
    };
    t.put[c, size_f, max[s, 0]];
}

private func place_float[t: noescape ptr[tree], n: i64, c: i64] {
    expr mode = t.get[c, N_FLOAT];
    mut y     = t.get[n, N_Y] + t.get[c, N_FLOATY];
    if[mode == FLOAT_ABOVE] {
        set y = t.get[n, N_Y] - t.get[c, N_H];
    } elif[mode == FLOAT_BELOW] {
        set y = t.get[n, N_Y] + t.get[n, N_H];
    };
    t.put[c, N_X, t.get[n, N_X] + t.get[c, N_FLOATX]];
    t.put[c, N_Y, y];
}

// positions, top down
private func place[t: noescape ptr[tree], n: i64] {
    expr ix  = t.get[n, N_X] + lead_x[t, n];
    mut iy   = t.get[n, N_Y] + lead_y[t, n];
    expr iw  = max[t.get[n, N_W] - inset_x[t, n], 0];
    expr ih  = max[t.get[n, N_H] - inset_y[t, n], 0];
    expr row = t.get[n, N_DIR] == ROW;
    expr gap = t.get[n, N_GAP];
    // the flow axis: what the children take, and where leftover space goes
    mut used: i64 = 0;
    mut k: i64    = 0;
    mut c         = t.get[n, N_FIRST];
    limit[c >= 0] {
        if[t.get[c, N_FLOAT] != NO_FLOAT] {
            set c = t.get[c, N_NEXT];
            continue;
        };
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
    if[t.get[n, N_SCROLL] >= 0 && t.get[n, N_ANCHOR] > 0] {
        expr anchor = t.get[n, N_ANCHOR] - 1;
        mut before  = t.get[n, N_ASHIFT];
        mut a       = t.get[n, N_FIRST];
        limit[a >= 0 && a != anchor] {
            if[t.get[a, N_FLOAT] == NO_FLOAT] {
                set before += t.get[a, N_H] + gap;
            };
            set a = t.get[a, N_NEXT];
        };
        t.put[n, N_SCROLL, max[before, 0]];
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
        if[t.get[c, N_FLOAT] != NO_FLOAT] {
            place_float[t, n, c];
            place[t, c];
            set c = t.get[c, N_NEXT];
            continue;
        };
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
        paint_border[t, n, b];
    };
    expr ix = x + lead_x[t, n];
    expr iy = y + lead_y[t, n];
    expr iw = w - inset_x[t, n];
    expr ih = h - inset_y[t, n];
    if[t.get[n, N_IMAGE] != 0] {
        @unsafe {
            b.draw_image[ix, iy, iw, ih, bitcast[t.get[n, N_IMAGE], ptr[screen::image]]];
        };
        return;
    };
    if[t.get[n, N_BAR] > 0] {
        paint::bar[
            b,
            ix,
            iy,
            iw,
            ih,
            t.get[n, N_BAR] - 1,
            t.get[n, N_FG],
            t.get[n, N_BG],
        ];
        return;
    };
    if[t.get[n, N_PAINT] != 0] {
        @unsafe {
            expr paint = bitcast[t.get[n, N_PAINT], func[i64, i64, i64, i64, i64, i64] return[void]];
            b.push_scissor[ix, iy, max[iw, 0], max[ih, 0]];
            paint[t.get[n, N_STATE], bitcast[b, i64], ix, iy, iw, ih];
            b.pop_scissor[];
        };
        return;
    };
    if[t.get[n, N_TOFF] >= 0] {
        b.push_scissor[ix, iy, max[iw, 0], max[ih, 0]];
        paint::wrapped[
            b,
            t.text_of[n],
            ix,
            iy,
            iw,
            ih,
            t.get[n, N_WRAP] != 0,
            t.get[n, N_TALIGN],
            t.get[n, N_FG],
            t.get[n, N_ATTR],
        ];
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
        // floats are painted after the flow (tree.paint)
        if[t.get[c, N_FLOAT] == NO_FLOAT] {
            paint_node[t, c, b];
        };
        set c = t.get[c, N_NEXT];
    };
    if[clip] {
        b.pop_scissor[];
    };
}

private func paint_border[t: noescape ptr[tree], n: i64, b: noescape ptr[screen::buffer]] {
    mut chars: array[i64, 8];
    mut i: i64 = 0;
    limit[i < 8][i += 1] {
        set chars[i] = t.get[n, N_CHARS + i];
    };
    border::draw[
        b,
        t.get[n, N_X],
        t.get[n, N_Y],
        t.get[n, N_W],
        t.get[n, N_H],
        t.get[n, N_BORDER],
        t.get[n, N_SIDES],
        chars,
        t.get[n, N_BFG],
        t.get[n, N_BG],
        t.str_at[t.get[n, N_TITOFF], t.get[n, N_TITLEN]],
    ];
}
