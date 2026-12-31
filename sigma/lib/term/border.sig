/*
 * term/border — a box's border drawn on some of its sides and with chosen
 * characters (term::layout's border_sides and border_char).
 */

mode[functional];

use[term::screen];
use[
    CHAR_BOTTOM,
    CHAR_BOTTOM_LEFT,
    CHAR_BOTTOM_RIGHT,
    CHAR_LEFT,
    CHAR_RIGHT,
    CHAR_TOP,
    CHAR_TOP_LEFT,
    CHAR_TOP_RIGHT,
    SIDE_ALL,
    SIDE_BOTTOM,
    SIDE_LEFT,
    SIDE_RIGHT,
    SIDE_TOP,
    from term::boxstyle
];

// what a border's cells are drawn from: chars[k] is the caller's character
// for CHAR_k, or 0 for the border kind's own
store Edge {
    kind:  i64;
    sides: i64;
    chars: array[i64, 8];
    fg:    i64;
    bg:    i64;
}

private func has_chars[e: Edge] return[bool] {
    mut i: i64 = 0;
    limit[i < 8][i += 1] {
        if[e.chars[i] != 0] {
            return true;
        };
    };
    return false;
}

private func glyph[e: Edge, which: i64] return[i64] {
    expr custom = e.chars[which];
    if[custom != 0] {
        return custom;
    };
    mut k = which;
    if[which == CHAR_BOTTOM] {
        set k = 4;
    } elif[which == CHAR_LEFT || which == CHAR_RIGHT] {
        set k = 5;
    };
    return screen::box_char[e.kind, k];
}

// a corner cell: the corner where both its sides show, else the one side that
// does runs into it (ending in the corner character when one was set)
private func corner[
    e: Edge,
    b: noescape ptr[screen::buffer],
    cx: i64,
    cy: i64,
    which: i64,
    flat: i64,
    upright: i64,
] {
    mut horizontal = SIDE_TOP;
    if[flat == CHAR_BOTTOM] {
        set horizontal = SIDE_BOTTOM;
    };
    mut vertical = SIDE_LEFT;
    if[upright == CHAR_RIGHT] {
        set vertical = SIDE_RIGHT;
    };
    expr has_h = (e.sides & horizontal) != 0;
    expr has_v = (e.sides & vertical) != 0;
    if[!has_h && !has_v] {
        return;
    };
    mut ch = glyph[e, which];
    if[!has_v && e.chars[which] == 0] {
        set ch = glyph[e, flat];
    } elif[!has_h && e.chars[which] == 0] {
        set ch = glyph[e, upright];
    };
    b.cell[cx, cy, ch, e.fg, e.bg, 0];
}

// the border of the w x h box at (x, y); the title shows on a top side
func draw[
    b: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    h: i64,
    kind: i64,
    sides: i64,
    chars: array[i64, 8],
    fg: i64,
    bg: i64,
    title: str,
] {
    expr e = Edge[kind = kind, sides = sides, chars = chars, fg = fg, bg = bg];
    if[sides == SIDE_ALL && !has_chars[e]] {
        b.draw_box[x, y, w, h, kind, fg, bg, false, title];
        return;
    };
    // the sides, then the corners over their ends
    mut k: i64 = 0;
    limit[k < w][k += 1] {
        if[(sides & SIDE_TOP) != 0] {
            b.cell[x + k, y, glyph[e, CHAR_TOP], fg, bg, 0];
        };
        if[(sides & SIDE_BOTTOM) != 0] {
            b.cell[x + k, y + h - 1, glyph[e, CHAR_BOTTOM], fg, bg, 0];
        };
    };
    set k = 0;
    limit[k < h][k += 1] {
        if[(sides & SIDE_LEFT) != 0] {
            b.cell[x, y + k, glyph[e, CHAR_LEFT], fg, bg, 0];
        };
        if[(sides & SIDE_RIGHT) != 0] {
            b.cell[x + w - 1, y + k, glyph[e, CHAR_RIGHT], fg, bg, 0];
        };
    };
    // a box one row or one column thick has no corners of its own to choose
    // between: the later corner wins
    corner[e, b, x, y, CHAR_TOP_LEFT, CHAR_TOP, CHAR_LEFT];
    corner[e, b, x + w - 1, y, CHAR_TOP_RIGHT, CHAR_TOP, CHAR_RIGHT];
    corner[e, b, x, y + h - 1, CHAR_BOTTOM_LEFT, CHAR_BOTTOM, CHAR_LEFT];
    corner[e, b, x + w - 1, y + h - 1, CHAR_BOTTOM_RIGHT, CHAR_BOTTOM, CHAR_RIGHT];
    if[(sides & SIDE_TOP) != 0] {
        b.draw_title[x, y, w, title, fg];
    };
}
