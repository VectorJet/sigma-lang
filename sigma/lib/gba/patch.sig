/*
 * gba/patch — scalable sprite panels (nine-patches drawn with OBJ sprites).
 *
 * A panel cut by gba-pack (`[[patch]]`) is a w x h tile picture with margins; any size at least
 * one tile bigger than the margins can be drawn: corners as they are, edges and middle repeated.
 * The hardware only has fixed sprite shapes, so a panel is built from as few objects as
 * possible: every uniform stretch (the middle, an edge) is covered with the biggest shapes from
 * 8x8 up to 32x32 that fit, each shape having its own pre-repeated copy of the tile in the sheet.
 *
 *   expr n: u32 = assets::box_draw[10, 8, 8, 12, 6];     // OAM entries from 10, at (8, 8), 12 x 6 tiles
 *
 * It writes OAM directly (call it in the vertical blank, or before actor::update starts using
 * those entries). Returns the number of OAM entries used, 0 if the size is too small or OAM ran out.
 */

use[gba::packed];
use[gba::sprite];

// ── one axis: a panel n tiles long made of `lo` near margin cells, `hi` far margin cells and a
// middle that repeats `mid` source cells. A run of identical cells (a middle of one cell) is a
// single span that can use the big shapes; a longer period is one span per cell.

func middle_spans[n: u32, lo: u32, hi: u32, mid: u32] return[u32] {
    if[mid == 1] {
        return 1;
    };
    return n - lo - hi;
}

func span_count[n: u32, lo: u32, hi: u32, mid: u32] return[u32] {
    return lo + middle_spans[n, lo, hi, mid] + hi;
}

// first target cell of span a
func span_start[a: u32, n: u32, lo: u32, hi: u32, mid: u32] return[u32] {
    if[a < lo] {
        return a;
    };
    expr nm: u32 = middle_spans[n, lo, hi, mid];
    if[a < lo + nm] {
        return lo + (a - lo);
    };
    return n - hi + (a - lo - nm);
}

// how many target cells span a covers
func span_len[a: u32, n: u32, lo: u32, hi: u32, mid: u32] return[u32] {
    if[(a >= lo) && (a < lo + middle_spans[n, lo, hi, mid]) && (mid == 1)] {
        return n - lo - hi;
    };
    return 1;
}

// the source cell (of `total`) span a shows
func span_src[a: u32, n: u32, lo: u32, hi: u32, mid: u32, total: u32] return[u32] {
    if[a < lo] {
        return a;
    };
    expr nm: u32 = middle_spans[n, lo, hi, mid];
    if[a < lo + nm] {
        return lo + (a - lo) % mid;
    };
    return total - hi + (a - lo - nm);
}

// the biggest of 4, 2, 1 not above `rest`
func run_of[rest: u32] return[u32] {
    if[rest >= 4] {
        return 4;
    };
    if[rest >= 2] {
        return 2;
    };
    return 1;
}

func size_index[c: u32] return[u32] {
    if[c == 1] {
        return 0;
    };
    if[c == 2] {
        return 1;
    };
    return 2;
}

// OAM shape (0 square, 1 wide, 2 tall) of a wc x hc cell object, and its size number
func shape_of[wc: u32, hc: u32] return[u16] {
    if[wc == hc] {
        return 0;
    };
    if[wc > hc] {
        return 1;
    };
    return 2;
}

// 16x8 -> 0, 32x8 -> 1, 32x16 -> 2; 8x16 -> 0, 8x32 -> 1, 16x32 -> 2
func dim_pair[wc: u32, hc: u32] return[u16] {
    if[wc == hc] {
        return size_index[wc] as u16;
    };
    if[wc > hc] {
        if[hc == 1] {
            if[wc == 2] {
                return 0;
            };
            return 1;
        };
        return 2;
    };
    if[wc == 1] {
        if[hc == 2] {
            return 0;
        };
        return 1;
    };
    return 2;
}

// Draw the panel. `table` is the blob offset of the variant table (u16 per source cell and shape:
// the shape's first tile relative to `first_tile`), gw x gh the source cells with their margins.
func draw[
    table: u32,
    first_tile: u32,
    bank: u16,
    gw: u32,
    gh: u32,
    left: u32,
    right: u32,
    mid_w: u32,
    top: u32,
    bottom: u32,
    mid_h: u32,
    first: u32,
    x: i32,
    y: i32,
    w: u32,
    h: u32,
] return[u32] {
    if[(w < left + right + 1) || (h < top + bottom + 1)] {
        return 0;
    };
    mut count: u32 = 0;
    expr ny: u32   = span_count[h, top, bottom, mid_h];
    expr nx: u32   = span_count[w, left, right, mid_w];
    limit[b = 0][b < ny as i64][b += 1] {
        expr sy: u32   = span_src[b as u32, h, top, bottom, mid_h, gh];
        expr y0: u32   = span_start[b as u32, h, top, bottom, mid_h];
        expr ylen: u32 = span_len[b as u32, h, top, bottom, mid_h];
        limit[a = 0][a < nx as i64][a += 1] {
            expr sx: u32   = span_src[a as u32, w, left, right, mid_w, gw];
            expr x0: u32   = span_start[a as u32, w, left, right, mid_w];
            expr xlen: u32 = span_len[a as u32, w, left, right, mid_w];
            mut ry: u32    = 0;
            limit[ry < ylen] {
                expr hc: u32 = run_of[ylen - ry];
                mut rx: u32  = 0;
                limit[rx < xlen] {
                    expr wc: u32 = run_of[xlen - rx];
                    if[first + count >= 128] {
                        return 0;
                    };
                    expr tile: u32 = first_tile + packed::table16[
                        table,
                        (sy * gw + sx) * 9 + size_index[hc] * 3 + size_index[wc],
                    ];
                    expr px: i32 = x + ((x0 + rx) * 8) as i32;
                    expr py: i32 = y + ((y0 + ry) * 8) as i32;
                    sprite::place_bank[
                        first + count,
                        (px & 511) as u32,
                        (py & 255) as u32,
                        shape_of[wc, hc],
                        dim_pair[wc, hc],
                        tile,
                        bank,
                    ];
                    set count = count + 1;
                    set rx    = rx + wc;
                };
                set ry = ry + hc;
            };
        };
    };
    return count;
}

// hide `count` OAM entries from `first`
func hide[first: u32, count: u32] {
    limit[i = 0][i < count as i64][i += 1] {
        sprite::hide[first + (i as u32)];
    };
}
