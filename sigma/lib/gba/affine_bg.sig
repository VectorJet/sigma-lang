/*
 * gba/affine_bg — rotating and scaling backgrounds (video modes 1 and 2).
 *
 * BG2 (modes 1, 2) and BG3 (mode 2) can be affine: 8-bit tiles, one byte per map
 * cell, square maps of 128..1024 pixels, no flips or palette banks (gba-pack's
 * `affine = true` backgrounds). For every screen pixel (x, y) the hardware
 * looks up the texture point
 *
 *     tx = X + pa * x + pb * y        ty = Y + pc * x + pd * y        (8.8 fixed point)
 *
 * where X, Y is the texture point at the screen's top-left (24.8). A texture
 * point outside the map is transparent unless the background wraps.
 */

use[gba::regs];
use[gba::fixed];
use[bits_of from gba::packed];

const BG2PA: u32 = 67108896; // 0x04000020; BG3 registers are 0x10 higher

func reg[bg: u32] return[u32] {
    return BG2PA + (bg - 2) * 16;
}

// pa..pd are 8.8 fixed point (256 = 1.0): pa = pd = 128 shows the texture twice as big
func set_matrix[bg: u32, pa: i32, pb: i32, pc: i32, pd: i32] {
    expr r: u32 = reg[bg];
    regs::write16[r, (pa & 65535) as u16];
    regs::write16[r + 2, (pb & 65535) as u16];
    regs::write16[r + 4, (pc & 65535) as u16];
    regs::write16[r + 6, (pd & 65535) as u16];
}

// the texture point (24.8 fixed point, in pixels * 256) at the screen's top-left
func set_origin[bg: u32, x: i32, y: i32] {
    expr r: u32 = reg[bg];
    regs::write32[r + 8, bits_of[x]];
    regs::write32[r + 12, bits_of[y]];
}

// no rotation, texture pixel (tx, ty) at the screen's top-left
func scroll[bg: u32, tx: i32, ty: i32] {
    set_matrix[bg, 256, 0, 0, 256];
    set_origin[bg, tx * 256, ty * 256];
}

// general form: screen point (cx, cy) shows texture point (tx, ty), through the matrix
func transform[bg: u32, pa: i32, pb: i32, pc: i32, pd: i32, cx: i32, cy: i32, tx: i32, ty: i32] {
    set_matrix[bg, pa, pb, pc, pd];
    set_origin[bg, tx * 256 - (pa * cx + pb * cy), ty * 256 - (pc * cx + pd * cy)];
}

// turn the picture counterclockwise by `angle` (256ths of a turn) and magnify it by
// `zoom` (256 = 1x) around screen point (cx, cy), which shows texture point (tx, ty)
func rotate_scale[bg: u32, angle: u32, zoom: i32, cx: i32, cy: i32, tx: i32, ty: i32] {
    expr c: i32 = fixed::cos[angle] * 256 / zoom;
    expr s: i32 = fixed::sin[angle] * 256 / zoom;
    transform[bg, c, s, 0 - s, c, cx, cy, tx, ty];
}
