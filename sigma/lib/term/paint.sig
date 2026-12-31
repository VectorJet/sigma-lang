/*
 * term/paint — how term::layout draws what is inside an element: its wrapped,
 * aligned text and its progress bar.
 */

mode[functional];

use[max from std::core::order];
use[CENTER, END from term::boxstyle];
use[term::screen];
use[term::text];
use[line_end from term::wrap];

// s from (ix, iy), at most ih rows of iw cells, wrapped at iw when `wrap`
func wrapped[
    b: noescape ptr[screen::buffer],
    s: str,
    ix: i64,
    iy: i64,
    iw: i64,
    ih: i64,
    wrap: bool,
    talign: i64,
    fg: i64,
    attr: i64,
] {
    expr len        = s.len as i64;
    mut wrap_w: i64 = 0 - 1;
    if[wrap] {
        set wrap_w = max[iw, 1];
    };
    mut at: i64  = 0;
    mut row: i64 = 0;
    limit[at < len && row < ih] {
        expr e       = line_end[s, at, wrap_w];
        expr line    = s[(at as u64) until ((e & 4294967295) as u64)];
        expr lw      = text::width[line];
        mut off: i64 = 0;
        if[talign == CENTER && iw > lw] {
            set off = (iw - lw) / 2;
        } elif[talign == END && iw > lw] {
            set off = iw - lw;
        };
        b.draw_text[ix + off, iy + row, line, fg, screen::TRANSPARENT, attr];
        set row += 1;
        set at = e >> 32;
    };
}

// eighths of a cell, left-aligned: ▏▎▍▌▋▊▉█
expr EIGHTHS: array[i64, 8] = [9615, 9614, 9613, 9612, 9611, 9610, 9609, 9608];

// `thousandths` of iw cells filled
func bar[
    b: noescape ptr[screen::buffer],
    ix: i64,
    iy: i64,
    iw: i64,
    ih: i64,
    thousandths: i64,
    fg: i64,
    bg: i64,
] {
    expr fill  = thousandths * iw * 8 / 1000;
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
