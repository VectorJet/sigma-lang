/*
 * term/widgets — compact, allocation-free data and shape widgets.
 *
 * Inspired by Ratatui's Sparkline / Gauge / BarChart / Chart / Canvas. Every
 * routine paints into an existing term::screen buffer: widgets can be clipped,
 * layered, animated, and rendered by the same diff renderer as the rest of term.
 *
 * Data arrays are caller-owned. `sparkline` and `bar_chart` use -1 for a
 * missing sample; a non-positive maximum means infer it from the samples.
 * `chart` takes interleaved x/y f64 pairs and explicit axis bounds.
 */
mode[functional];
use[max, min from std::core::order];
use[std::core::math];
use[term::screen];
use[term::text];

const LEFT_TO_RIGHT: i64 = 0;
const RIGHT_TO_LEFT: i64 = 1;
const SCATTER: i64       = 0;
const LINE: i64          = 1;

// U+258F..U+2588: left-to-right partial horizontal blocks.
expr H_BLOCK: array[i64, 8] = [0, 0x258F, 0x258E, 0x258D, 0x258C, 0x258B, 0x258A, 0x2589];
// U+2581..U+2588: bottom-to-top partial vertical blocks.
expr V_BLOCK: array[i64, 8] = [0, 0x2581, 0x2582, 0x2583, 0x2584, 0x2585, 0x2586, 0x2587];

private func clamp[v: i64, lo: i64, hi: i64] return[i64] {
    return min[max[v, lo], hi];
}

// A horizontally filled gauge with eighth-cell precision and an optional
// centered label. `total <= 0` is treated as an empty gauge.
func gauge[
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    h: i64,
    value: i64,
    total: i64,
    fg: i64,
    bg: i64,
    label: str,
] {
    if[w <= 0 || h <= 0] { return; };
    mut eighths: i64 = 0;
    if[total > 0] {
        set eighths = clamp[value, 0, total] * w * 8 / total;
    };
    expr full = eighths / 8;
    expr part = eighths % 8;
    over[row = 0 until h] {
        over[col = 0 until w] {
            mut ch: i64 = 32;
            if[col < full] { set ch = 0x2588; }
            else if[col == full && part > 0] { set ch = H_BLOCK[part]; };
            dst.cell[x + col, y + row, ch, fg, bg, 0];
        };
    };
    if[label.len > 0 && w > 0] {
        expr tw = min[text::width[label], w];
        expr tx = x + (w - tw) / 2;
        expr ty = y + h / 2;
        dst.draw_text[tx, ty, label, bg, fg, screen::ATTR_BOLD];
    };
}

// A thin line gauge. `value` is clamped to [0,total].
func line_gauge[
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    value: i64,
    total: i64,
    fg: i64,
    bg: i64,
] {
    if[w <= 0] { return; };
    mut filled: i64 = 0;
    if[total > 0] { set filled = clamp[value, 0, total] * w / total; };
    over[col = 0 until w] {
        if[col < filled] {
            dst.cell[x + col, y, 0x2501, fg, bg, 0];
        } else {
            dst.cell[x + col, y, 0x2500, bg, screen::TRANSPARENT, 0];
        };
    };
}

// A vertical multi-row sparkline. Each sample occupies one column; bars grow
// from the bottom. Values below zero leave a gap. `direction` reverses order.
func sparkline[
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    h: i64,
    values: slice[i64],
    maximum: i64,
    direction: i64,
    fg: i64,
    bg: i64,
] {
    if[w <= 0 || h <= 0 || values.len == 0] { return; };
    mut top: i64 = maximum;
    if[top <= 0] {
        set top = 0;
        over[i = 0 until values.len] { if[values[i] > top] { set top = values[i]; }; };
    };
    if[top <= 0] { set top = 1; };
    expr count = min[w, values.len as i64];
    over[col = 0 until count] {
        mut at = col;
        if[direction == RIGHT_TO_LEFT] { set at = count - 1 - col; };
        expr v         = values[at as u64];
        mut level: i64 = 0;
        if[v >= 0] { set level = clamp[v, 0, top] * h * 8 / top; };
        over[row = 0 until h] {
            expr base   = (h - row - 1) * 8;
            expr part   = clamp[level - base, 0, 8];
            mut ch: i64 = 32;
            if[part == 8] { set ch = 0x2588; }
            else if[part > 0] { set ch = V_BLOCK[part]; };
            dst.cell[x + col, y + row, ch, fg, bg, 0];
        };
    };
}

// A Ratatui-style vertical bar chart. Samples occupy consecutive columns;
// missing values (-1) are blank. Bars use full and fractional block cells.
func bar_chart[
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    h: i64,
    values: slice[i64],
    maximum: i64,
    fg: i64,
    bg: i64,
] {
    sparkline[dst, x, y, w, h, values, maximum, LEFT_TO_RIGHT, fg, bg];
}

// Horizontal bars, one sample per row. Missing values (-1) leave an empty row.
func bar_chart_horizontal[
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    h: i64,
    values: slice[i64],
    maximum: i64,
    fg: i64,
    bg: i64,
] {
    if[w <= 0 || h <= 0 || values.len == 0] { return; };
    mut top: i64 = maximum;
    if[top <= 0] {
        set top = 0;
        over[i = 0 until values.len] { if[values[i] > top] { set top = values[i]; }; };
    };
    if[top <= 0] { set top = 1; };
    expr count = min[h, values.len as i64];
    over[row = 0 until count] {
        expr v = values[row as u64];
        if[v < 0] {
            over[col = 0 until w] { dst.cell[x + col, y + row, 32, fg, bg, 0]; };
        } else {
            gauge[dst, x, y + row, w, 1, v, top, fg, bg, ""];
        };
    };
}

// Named scatter helper for callers that do not need connected segments.
func scatter[
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    h: i64,
    points: slice[f64],
    x_min: f64,
    x_max: f64,
    y_min: f64,
    y_max: f64,
    ch: i64,
    fg: i64,
    bg: i64,
] {
    chart[dst, x, y, w, h, points, x_min, x_max, y_min, y_max, SCATTER, ch, fg, bg];
}

private func map_x[v: f64, lo: f64, hi: f64, x: i64, w: i64] return[i64] {
    if[w <= 1 || hi <= lo] { return x; };
    expr q = (v - lo) / (hi - lo);
    expr c = math::floor[q * (w - 1) + 0.5] as i64;
    return x + clamp[c, 0, w - 1];
}

private func map_y[v: f64, lo: f64, hi: f64, y: i64, h: i64] return[i64] {
    if[h <= 1 || hi <= lo] { return y + h - 1; };
    expr q = (v - lo) / (hi - lo);
    expr r = math::floor[q * (h - 1) + 0.5] as i64;
    return y + h - 1 - clamp[r, 0, h - 1];
}

private func abs_i[v: i64] return[i64] { if[v < 0] { return 0 - v; }; return v; }

// Bresenham line in cell coordinates; endpoints are clipped by buffer.cell.
func canvas_line[
    dst: noescape ptr[screen::buffer],
    x0: i64,
    y0: i64,
    x1: i64,
    y1: i64,
    ch: i64,
    fg: i64,
    bg: i64,
    attr: i64,
] {
    mut xx      = x0;
    mut yy      = y0;
    expr dx     = abs_i[x1 - x0];
    mut sx: i64 = 1;
    if[x0 >= x1] { set sx = 0 - 1; };
    expr ay     = abs_i[y1 - y0];
    expr dy     = 0 - ay;
    mut sy: i64 = 1;
    if[y0 >= y1] { set sy = 0 - 1; };
    mut err = dx + dy;
    limit[true] {
        dst.cell[xx, yy, ch, fg, bg, attr];
        if[xx == x1 && yy == y1] { break; };
        expr e2 = 2 * err;
        if[e2 >= dy] { set err += dy; set xx += sx; };
        if[e2 <= dx] { set err += dx; set yy += sy; };
    };
}

// Cartesian chart over interleaved [x0,y0,x1,y1,...] samples. Points outside
// the supplied bounds are skipped; LINE joins consecutive in-range points.
func chart[
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    h: i64,
    points: slice[f64],
    x_min: f64,
    x_max: f64,
    y_min: f64,
    y_max: f64,
    kind: i64,
    ch: i64,
    fg: i64,
    bg: i64,
] {
    if[w <= 0 || h <= 0 || points.len < 2 || x_max <= x_min || y_max <= y_min] { return; };
    mut have_prev = false;
    mut px: i64   = 0;
    mut py: i64   = 0;
    expr n        = points.len / 2;
    over[i = 0 until n] {
        expr vx = points[(i * 2) as u64];
        expr vy = points[(i * 2 + 1) as u64];
        if[vx < x_min || vx > x_max || vy < y_min || vy > y_max] { set have_prev = false; continue; };
        expr cx = map_x[vx, x_min, x_max, x, w];
        expr cy = map_y[vy, y_min, y_max, y, h];
        if[kind == LINE && have_prev] {
            canvas_line[dst, px, py, cx, cy, ch, fg, bg, 0];
        } else {
            dst.cell[cx, cy, ch, fg, bg, 0];
        };
        set px        = cx;
        set py        = cy;
        set have_prev = true;
    };
}

// Canvas primitives. Rectangles are outline-only; use screen.fill_rect for fills.
func canvas_point[dst: noescape ptr[screen::buffer], x: i64, y: i64, ch: i64, fg: i64] {
    dst.cell[x, y, ch, fg, screen::TRANSPARENT, 0];
}

func canvas_rect[
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    h: i64,
    fg: i64,
    border: i64,
] {
    if[w <= 0 || h <= 0] { return; };
    mut ch_h: i64 = 0x2500;
    mut ch_v: i64 = 0x2502;
    mut tl: i64   = 0x250C;
    mut tr: i64   = 0x2510;
    mut bl: i64   = 0x2514;
    mut br: i64   = 0x2518;
    if[border == screen::BORDER_DOUBLE] {
        set ch_h = 0x2550; set ch_v = 0x2551;
        set tl   = 0x2554; set tr = 0x2557; set bl = 0x255A; set br = 0x255D;
    } else if[border == screen::BORDER_HEAVY] {
        set ch_h = 0x2501; set ch_v = 0x2503;
        set tl   = 0x250F; set tr = 0x2513; set bl = 0x2517; set br = 0x251B;
    } else if[border == screen::BORDER_ASCII] {
        set ch_h = 45; set ch_v = 124;
        set tl   = 43; set tr = 43; set bl = 43; set br = 43;
    } else if[border == screen::BORDER_ROUNDED] {
        set tl = 0x256D; set tr = 0x256E; set bl = 0x2570; set br = 0x256F;
    };
    over[i = 1 until w - 1] {
        dst.cell[x + i, y, ch_h, fg, screen::TRANSPARENT, 0];
        if[h > 1] { dst.cell[x + i, y + h - 1, ch_h, fg, screen::TRANSPARENT, 0]; };
    };
    over[i = 1 until h - 1] {
        dst.cell[x, y + i, ch_v, fg, screen::TRANSPARENT, 0];
        if[w > 1] { dst.cell[x + w - 1, y + i, ch_v, fg, screen::TRANSPARENT, 0]; };
    };
    dst.cell[x, y, tl, fg, screen::TRANSPARENT, 0];
    if[w > 1] { dst.cell[x + w - 1, y, tr, fg, screen::TRANSPARENT, 0]; };
    if[h > 1] {
        dst.cell[x, y + h - 1, bl, fg, screen::TRANSPARENT, 0];
        if[w > 1] { dst.cell[x + w - 1, y + h - 1, br, fg, screen::TRANSPARENT, 0]; };
    };
}

// Midpoint circle outline.
func canvas_circle[
    dst: noescape ptr[screen::buffer],
    cx: i64,
    cy: i64,
    radius: i64,
    ch: i64,
    fg: i64,
] {
    if[radius < 0] { return; };
    mut xx      = radius;
    mut yy: i64 = 0;
    mut err     = 1 - radius;
    limit[xx >= yy] {
        dst.cell[cx + xx, cy + yy, ch, fg, screen::TRANSPARENT, 0];
        dst.cell[cx + yy, cy + xx, ch, fg, screen::TRANSPARENT, 0];
        dst.cell[cx - yy, cy + xx, ch, fg, screen::TRANSPARENT, 0];
        dst.cell[cx - xx, cy + yy, ch, fg, screen::TRANSPARENT, 0];
        dst.cell[cx - xx, cy - yy, ch, fg, screen::TRANSPARENT, 0];
        dst.cell[cx - yy, cy - xx, ch, fg, screen::TRANSPARENT, 0];
        dst.cell[cx + yy, cy - xx, ch, fg, screen::TRANSPARENT, 0];
        dst.cell[cx + xx, cy - yy, ch, fg, screen::TRANSPARENT, 0];
        set yy += 1;
        if[err < 0] { set err += 2 * yy + 1; }
        else { set xx -= 1; set err += 2 * (yy - xx) + 1; };
    };
}
