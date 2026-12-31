/*
 * term/boxstyle — how an element of term::layout looks and sizes. Use it
 * through term::layout, which re-exports every name here.
 */

mode[functional];

use[max from std::core::order];
use[term::screen];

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

// border sides (border_sides)
const SIDE_TOP: i64    = 1;
const SIDE_RIGHT: i64  = 2;
const SIDE_BOTTOM: i64 = 4;
const SIDE_LEFT: i64   = 8;
const SIDE_ALL: i64    = 15;

// border characters (border_char): the corners, then the sides
const CHAR_TOP_LEFT: i64     = 0;
const CHAR_TOP_RIGHT: i64    = 1;
const CHAR_BOTTOM_LEFT: i64  = 2;
const CHAR_BOTTOM_RIGHT: i64 = 3;
const CHAR_TOP: i64          = 4;
const CHAR_BOTTOM: i64       = 5;
const CHAR_LEFT: i64         = 6;
const CHAR_RIGHT: i64        = 7;

// where a floating element goes, against its parent
const NO_FLOAT: i64    = 0;
const FLOAT_AT: i64    = 1; // its top left corner at (x, y) from the parent's
const FLOAT_ABOVE: i64 = 2; // its bottom edge on the parent's top edge
const FLOAT_BELOW: i64 = 3; // its top edge under the parent's bottom edge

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
    mut sides:       i64;
    mut chars:       array[i64, 8]; // 0: the border kind's own
    mut float_mode:  i64;
    mut float_x:     i64;
    mut float_y:     i64;
    mut z_index:     i64;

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
    // which sides of the border show (SIDE_* added together)
    op border_sides[self: Style, sides: i64] return[Style] { mut s = self; set s.sides = sides & SIDE_ALL; return s; }
    // one border character (CHAR_*) as a code point one cell wide. Where only
    // one of a corner's two sides shows, a corner character set here ends that
    // side; else the side runs through the corner.
    op border_char[self: Style, which: i64, ch: i64] return[Style] {
        mut s = self;
        if[which >= 0 && which < 8] {
            set s.chars[which] = ch;
        };
        return s;
    }
    // out of the flow, x and y cells from the parent's top left corner (either
    // may be negative); GROW and PERCENT are of the parent's whole size
    op float_at[self: Style, x: i64, y: i64] return[Style] {
        mut s            = self;
        set s.float_mode = FLOAT_AT;
        set s.float_x    = x;
        set s.float_y    = y;
        return s;
    }
    // out of the flow, sitting on the parent's top edge, x cells in: a popup
    // over an input field
    op float_above[self: Style, x: i64] return[Style] {
        mut s            = self.float_at[x, 0];
        set s.float_mode = FLOAT_ABOVE;
        return s;
    }
    // out of the flow, hanging under the parent's bottom edge, x cells in
    op float_below[self: Style, x: i64] return[Style] {
        mut s            = self.float_at[x, 0];
        set s.float_mode = FLOAT_BELOW;
        return s;
    }
    // among floating elements, a higher z is painted over a lower one; equal
    // ones in the order declared
    op z[self: Style, n: i64] return[Style] { mut s = self; set s.z_index = max[n, 0]; return s; }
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
        sides = SIDE_ALL,
        chars = [0, 0, 0, 0, 0, 0, 0, 0],
        float_mode = NO_FLOAT,
        float_x = 0,
        float_y = 0,
        z_index = 0,
    ];
}
