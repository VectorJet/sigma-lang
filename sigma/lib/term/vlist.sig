/*
 * term/vlist — a scrolling list of items of any height that declares only the
 * ones near the view: a long transcript costs what shows. It follows the end
 * while you are there (a streaming answer), and otherwise holds the item at
 * the top in place while things above and below change.
 *
 *   mut list = vlist::new[];
 *   ...each frame:
 *   vlist::begin[a, ui::id["log"], addr[list], count, layout::style[].grow[]];
 *   mut i = list.first;
 *   limit[i < list.stop][i += 1] {
 *       vlist::item[a, addr[list], i];
 *       ... the widgets of item i ...
 *       a.close[];
 *   };
 *   vlist::end[a, addr[list]];
 *
 * The wheel scrolls it, and while it has the focus Up, Down, PageUp,
 * PageDown, Home and End. Widgets inside items need ids of their own.
 */

mode[functional];

use[max, min from std::core::order];
use[term::input];
use[term::layout];
use[term::screen];
use[term::ui];
use[Block, alloc, grow, next_cap, put, word from term::heapbuf];

const WHEEL: i64 = 3;
const HUGE: i64  = 1000000000;

store List {
    mut first:   i64;  // the items to declare this frame: first .. stop - 1
    mut stop:    i64;
    mut top:     i64;  // the item at the top of the view
    mut offset:  i64;  // the rows of it above the top edge
    mut follow:  bool; // keep the end in view
    mut count:   i64;
    mut id:      i64;
    mut node:    i64;   // the scrolling element of the open frame
    mut heights: Block; // rows each item took when last shown, 0: not yet
    mut cap:     i64;
    mut width:   i64;   // the width those were taken at
    mut down:    bool;  // the last movement was towards the end

    // show item i at the top
    op jump[self: noescape ptr[List], i: i64] {
        set self.top    = max[i, 0];
        set self.offset = 0;
        set self.follow = false;
        set self.first  = 0;
        set self.stop   = 0; // the last frame's rows no longer say where we are
    }

    // back to the end, and stay there
    op to_end[self: noescape ptr[List]] {
        set self.follow = true;
    }

    op following[self: noescape ptr[List]] return[bool] {
        return self.follow;
    }

    // n items were put before the others (older history): keep the view still
    op prepended[self: noescape ptr[List], n: i64] {
        if[n <= 0] {
            return;
        };
        set self.top += n;
        set self.cap   = 0; // every index moved: measure again
        set self.first = 0;
        set self.stop  = 0;
    }
}

func new[] return[List] {
    return List[
        first = 0,
        stop = 0,
        top = 0,
        offset = 0,
        follow = true,
        count = 0,
        id = 0,
        node = 0 - 1,
        heights = alloc[64 * 8],
        cap = 0,
        width = 0,
        down = false,
    ];
}

private func item_id[list: i64, i: i64] return[i64] {
    expr h = (list ^^ (i + 11)) *% 1099511628211;
    if[h == 0] {
        return 1;
    };
    return h;
}

private func height[l: noescape ptr[List], i: i64] return[i64] {
    if[i >= l.cap || word[l.heights, i] <= 0] {
        return 1;
    };
    return word[l.heights, i];
}

// Learn from the frame on screen: how tall each item was, which is at the
// top, and whether the end showed.
private func observe[a: noescape ptr[ui::app], l: noescape ptr[List]] {
    expr y0 = a.rect_y[l.id];
    expr h0 = a.rect_h[l.id];
    if[y0 < 0] {
        return;
    };
    if[a.rect_w[l.id] != l.width] {
        set l.width = a.rect_w[l.id];
        set l.cap   = 0;
    };
    mut found = false;
    mut i     = l.first;
    limit[i < l.stop && i < l.count][i += 1] {
        expr id = item_id[l.id, i];
        expr y  = a.rect_y[id];
        if[y == 0 - 1 && a.rect_h[id] < 0] {
            continue;
        };
        expr h = a.rect_h[id];
        if[i >= l.cap] {
            expr more     = next_cap[max[l.cap, 64], i + 1];
            set l.heights = grow[l.heights, l.cap * 8, more * 8];
            mut k         = l.cap;
            limit[k < more][k += 1] {
                put[l.heights, k, 0];
            };
            set l.cap = more;
        };
        put[l.heights, i, h];
        if[!found && y + h > y0] {
            set found    = true;
            set l.top    = i;
            set l.offset = y0 - y;
        };
        // moving down until the last item's end shows takes up following
        if[i == l.count - 1 && l.down && y + h <= y0 + h0] {
            set l.follow = true;
        };
    };
}

private func wanted[a: noescape ptr[ui::app], l: noescape ptr[List], view: i64] return[i64] {
    mut d = a.wheeled[l.id] * WHEEL;
    if[a.focused[l.id]] {
        limit[a.key[input::KEY_UP, 0]] { set d -= 1; };
        limit[a.key[input::KEY_DOWN, 0]] { set d += 1; };
        limit[a.key[input::KEY_PAGE_UP, 0]] { set d -= max[view - 1, 1]; };
        limit[a.key[input::KEY_PAGE_DOWN, 0]] { set d += max[view - 1, 1]; };
        if[a.key[input::KEY_HOME, 0]] {
            l.jump[0];
            set d = 0;
        };
        if[a.key[input::KEY_END, 0]] {
            l.to_end[];
            set d = 0;
        };
    };
    return d;
}

private func paint_bar[state: i64, buf: i64, x: i64, y: i64, w: i64, h: i64] {
    @unsafe {
        expr l = bitcast[state, ptr[List]];
        expr b = bitcast[buf, ptr[screen::buffer]];
        if[l.count <= 0 || h <= 0] {
            return;
        };
        expr shown = l.stop - l.first;
        if[shown >= l.count] {
            return;
        };
        // by items, not rows: the rows of items never shown are not known
        expr size = max[1, h * shown / l.count];
        mut at    = h * l.top / l.count;
        if[l.follow || at > h - size] {
            set at = h - size;
        };
        mut r: i64 = 0;
        limit[r < h][r += 1] {
            mut ch: i64 = 9474; // │
            if[r >= at && r < at + size] {
                set ch = 9475; // ┃
            };
            b.cell[x, y + r, ch, screen::indexed[8], screen::TRANSPARENT, 0];
        };
    };
}

private func no_height[state: i64, w: i64] return[i64] {
    return 0;
}

// Opens the list: a scrolling column and a scrollbar, in an element sized by
// s (give it a height, or grow). Declare items first .. stop - 1, then end.
func begin[a: noescape ptr[ui::app], i: i64, l: noescape ptr[List], count: i64, s: layout::Style] {
    set l.id    = i;
    set l.count = max[count, 0];
    a.add_focus[i];
    observe[a, l];
    mut view = a.rect_h[i];
    if[view <= 0] {
        set view = a.height[];
    };
    expr d = wanted[a, l, view];
    if[d != 0] {
        set l.down = d > 0;
        if[d < 0] {
            set l.follow = false;
        };
        if[!l.follow] {
            set l.offset += d;
        };
    } else {
        set l.down = false;
    };
    set l.top = max[0, min[l.top, l.count - 1]];
    if[l.follow] {
        // back from the end until the view is full
        mut rows: i64 = 0;
        mut k         = l.count;
        limit[k > 0 && rows < view][rows += height[l, k]] {
            set k -= 1;
        };
        set l.first = k;
        set l.stop  = l.count;
    } else {
        // a margin above for upward movement, then enough below to fill
        mut k          = l.top;
        mut above: i64 = 0 - l.offset;
        limit[k > 0 && above > 0][above -= height[l, k]] {
            set k -= 1;
        };
        set l.first   = k;
        mut rows: i64 = 0 - max[l.offset, 0];
        mut j         = l.top;
        limit[j < l.count && rows < view][rows += height[l, j]] {
            set j += 1;
        };
        // one more, so a step down has somewhere to go
        set l.stop = min[j + 1, l.count];
    };
    a.open[0, s.row[]];
    set l.node      = a.open[i, layout::style[].column[].grow[]];
    expr tp         = addr[a.tree];
    mut scroll: i64 = 0;
    if[l.follow] {
        set scroll = HUGE;
    };
    tp.scroll[l.node, scroll];
}

// opens item i's element; close it with a.close[]
func item[a: noescape ptr[ui::app], l: noescape ptr[List], i: i64] {
    expr n = a.open[item_id[l.id, i], layout::style[].column[].grow_x[1]];
    if[!l.follow && i == l.top] {
        expr tp = addr[a.tree];
        tp.scroll_to_child[l.node, n, l.offset];
    };
}

func end[a: noescape ptr[ui::app], l: noescape ptr[List]] {
    a.close[];
    @unsafe {
        a.custom[0, layout::style[].width[1].grow_y[1], bitcast[l, i64], paint_bar, no_height];
    };
    a.close[];
}
