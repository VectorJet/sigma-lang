/*
 * gba/sprite — hardware sprites (OBJ). 128 sprites live in OAM; each is an
 * 8-byte entry (attr0 y/shape, attr1 x/size, attr2 tile/palette). Sprite
 * graphics are 4-bit tiles (8x8 pixels, 32 bytes, two pixels per byte, the
 * low nibble is the left pixel) in the OBJ tile area; in the bitmap modes
 * 3-5 that is only 0x06014000.., tile numbers 512 and up. A sprite uses
 * consecutive tiles (1D mapping: call video::objects[true] first).
 *
 * Palette 0 of the OBJ palette holds 16 colours; colour 0 is transparent.
 * OAM is only safely writable in vertical blank: update sprites right after
 * video::flip[] / wait_vblank[].
 */

use[gba::regs];
use[gba::arts];
use[gba::fixed];

const OBJ_TILES: u32   = 100728832; // 0x06010000: tile n is at OBJ_TILES + n * 32
const OBJ_PALETTE: u32 = 83886592;  // 0x05000200
const FIRST_TILE: u32  = 512;       // the first tile that exists in the bitmap modes (3-5)

// shapes (attr0 bits 14-15) and sizes (attr1 bits 14-15); pixels = shape x size
//   square: 8x8 16x16 32x32 64x64      wide: 16x8 32x8 32x16 64x32
//   tall:   8x16 8x32 16x32 32x64
const SQUARE: u16 = 0;
const WIDE: u16   = 1;
const TALL: u16   = 2;

// OBJ palette entry i (0..15 for palette bank 0) becomes colour c
func obj_color[i: u32, c: u16] {
    regs::write16[OBJ_PALETTE + i * 2, c];
}

// one row (8 pixels, 4 bits each, pixel 0 in the lowest nibble) of a tile
func tile_row[tile: u32, row: u32, pixels: u32] {
    regs::write32[OBJ_TILES + tile * 32 + row * 4, pixels];
}

// a tile filled with one palette colour
func tile_fill[tile: u32, colour: u32] {
    expr row: u32 = colour * 286331153; // colour in every nibble (0x11111111 * colour)
    limit[r = 0][r < 8][r += 1] {
        tile_row[tile, r as u32, row];
    };
}

// sprite n (0..127): top-left corner at (x, y), tile, palette bank 0
func place[n: u32, x: u32, y: u32, shape: u16, dim: u16, tile: u32] {
    regs::write16[regs::OAM + n * 8, ((y & 255) as u16) | (shape << 14)];
    regs::write16[regs::OAM + n * 8 + 2, ((x & 511) as u16) | (dim << 14)];
    regs::write16[regs::OAM + n * 8 + 4, tile as u16];
}

// like place[], with an OBJ palette bank (0..15) for 4-bit sprites
func place_bank[n: u32, x: u32, y: u32, shape: u16, dim: u16, tile: u32, bank: u16] {
    place[n, x, y, shape, dim, tile];
    regs::write16[regs::OAM + n * 8 + 4, (tile as u16) | (bank << 12)];
}

// move sprite n, keeping its shape, size and tile
func move_to[n: u32, x: u32, y: u32] {
    expr a0 = regs::read16[regs::OAM + n * 8];
    expr a1 = regs::read16[regs::OAM + n * 8 + 2];
    regs::write16[regs::OAM + n * 8, (a0 & 65280) | ((y & 255) as u16)];
    regs::write16[regs::OAM + n * 8 + 2, (a1 & 65024) | ((x & 511) as u16)];
}

// hide sprite n (attr0 bit 9 with no rotation = disabled)
func hide[n: u32] {
    regs::write16[regs::OAM + n * 8, 512];
}

func hide_all[] {
    limit[n = 0][n < 128][n += 1] {
        hide[n as u32];
    };
}

// change the tile of sprite n (animation: swap between frames)
func set_tile[n: u32, tile: u32] {
    expr a2 = regs::read16[regs::OAM + n * 8 + 4];
    regs::write16[regs::OAM + n * 8 + 4, (a2 & 64512) | (tile as u16)];
}

// mirror sprite n left-right (or not)
func mirror[n: u32, on: bool] {
    expr a1 = regs::read16[regs::OAM + n * 8 + 2];
    if[on] {
        regs::write16[regs::OAM + n * 8 + 2, a1 | 4096];
    } else {
        regs::write16[regs::OAM + n * 8 + 2, a1 & 61439];
    };
}

// pixel art from text into tiles starting at `first`: wt tiles wide, rows of
// wt * 8 characters separated by newlines; '.' is transparent, '1'..'9' are
// palette colours (hex digits a..f for 10..15)
func art[first: u32, wt: u32, s: str] {
    arts::art_to[OBJ_TILES, first, wt, s];
}

/*
 * ── rotation and scaling ───────────────────────────────────────────────
 * A sprite can use one of 32 affine matrices (parameters PA PB PC PD, 8.8
 * fixed point, stored inside OAM). The matrix maps a point of the picture
 * shown on screen back to a point of the tile image, so for a zoom of 2 the
 * parameters are 128 (half). Double-size sprites get a box twice as large so a
 * rotated or zoomed picture is not clipped; place them with the box's corner.
 */

// sprite n uses matrix m (0..31); double: the sprite's box is twice its size
func affine[n: u32, m: u32, double: bool] {
    expr a0    = regs::read16[regs::OAM + n * 8];
    expr a1    = regs::read16[regs::OAM + n * 8 + 2];
    mut v: u16 = (a0 & 64767) | 256; // clear bits 8, 9; set the affine bit
    if[double] {
        set v = v | 512;
    };
    regs::write16[regs::OAM + n * 8, v];
    regs::write16[regs::OAM + n * 8 + 2, (a1 & 49663) | ((m as u16) << 9)];
}

// the four parameters of matrix m (8.8 fixed point, 256 = 1.0)
func set_matrix[m: u32, pa: i32, pb: i32, pc: i32, pd: i32] {
    regs::write16[regs::OAM + (m * 4) * 8 + 6, (pa & 65535) as u16];
    regs::write16[regs::OAM + (m * 4 + 1) * 8 + 6, (pb & 65535) as u16];
    regs::write16[regs::OAM + (m * 4 + 2) * 8 + 6, (pc & 65535) as u16];
    regs::write16[regs::OAM + (m * 4 + 3) * 8 + 6, (pd & 65535) as u16];
}

// matrix m turns the picture by `angle` (0..255 = a full turn, counterclockwise
// on screen) and zooms it by `zoom` (8.8: 256 = normal size, 512 = twice as big)
func rotate_scale[m: u32, angle: u32, zoom: i32] {
    expr c: i32  = fixed::cos[angle];
    expr s: i32  = fixed::sin[angle];
    expr pa: i32 = c * 256 / zoom;
    expr ps: i32 = s * 256 / zoom;
    set_matrix[m, pa, 0 - ps, ps, pa];
}
