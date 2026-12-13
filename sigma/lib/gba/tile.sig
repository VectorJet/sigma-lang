/*
 * gba/tile — the low-level tiled-background hardware layer (video mode 0).
 *
 * The GBA draws up to four text backgrounds. Each one is configured by its
 * BGnCNT register: a 2-bit priority, a 16 KiB "character block" of 4-bit (or
 * 8-bit) 8x8 tile graphics, a 2 KiB "screen block" holding 16-bit map entries
 * (tile number, mirror bits, palette bank), and one of four screen sizes:
 * 32x32, 64x32, 32x64 or 64x64 tiles (256x256 .. 512x512 pixels). A 64-wide
 * or 64-high map uses two (or four) adjacent screen blocks, arranged exactly
 * as the hardware expects.
 *
 * This module is deliberately only the hardware layer: it knows tiles, map
 * entries, screen blocks, screen sizes and scrolling. The game-facing map
 * model (tilesets, 16x16 metatiles, attributes, layers, camera, streaming and
 * events) lives above it in gba::tileset, gba::camera and
 * gba::map.
 *
 * The default layout kept for existing programs is: layer 0's map in screen
 * block 28, layer 1's in 29, layer 2's in 30, layer 3's in 31. New code can
 * put any layer in any character/screen block and choose its screen size with
 * configure[].
 */

use[gba::regs];
use[gba::dma];
use[gba::arts];
use[gba::font8];

const BG_TILES: u32    = 100663296; // 0x06000000: character block 0
const BG_PALETTE: u32  = 83886080;  // 0x05000000
const MAPS: u32        = 100720640; // 0x0600E000: screen block 28
const REG_BG0CNT: u32  = 67108872;  // 0x04000008; BGnCNT = +2n
const REG_BG0HOFS: u32 = 67108880;  // 0x04000010; per layer: HOFS +4n, VOFS +4n+2

// The offset registers are write-only on the GBA, so keep the last written
// values: useful to a camera and to code that needs to query its scroll.
mut scroll_x: array[u32, 4];
mut scroll_y: array[u32, 4];

// BGnCNT screen-size field (bits 14-15)
const SIZE_32X32: u16 = 0;
const SIZE_64X32: u16 = 1;
const SIZE_32X64: u16 = 2;
const SIZE_64X64: u16 = 3;

// BGnCNT colour-depth bit: 4 bits per pixel (16 colours) or 8 bits (256)
const BPP_4: u16 = 4;
const BPP_8: u16 = 8;

// map-entry bits
const TILE_MASK: u16    = 1023;  // tile number, bits 0-9
const HFLIP: u16        = 1024;  // bit 10: mirror left-right
const VFLIP: u16        = 2048;  // bit 11: mirror top-bottom
const PALETTE_MASK: u16 = 61440; // bits 12-15: palette bank

// the address of character block n (0..3): 16 KiB each of 4-bit tiles
func char_block[n: u32] return[u32] {
    return BG_TILES + n * 16384;
}

// the address of screen block n (0..31): 2 KiB each, 32x32 entries
func screen_block[n: u32] return[u32] {
    return BG_TILES + n * 2048;
}

// screen-size field for a width/height in tiles
func size_bits[w: u32, h: u32] return[u16] {
    if[w > 32 && h > 32] {
        return SIZE_64X64;
    };
    if[w > 32] {
        return SIZE_64X32;
    };
    if[h > 32] {
        return SIZE_32X64;
    };
    return SIZE_32X32;
}

func tiles_wide[screen_size: u16] return[u32] {
    if[screen_size == SIZE_64X32 || screen_size == SIZE_64X64] {
        return 64;
    };
    return 32;
}

func tiles_high[screen_size: u16] return[u32] {
    if[screen_size == SIZE_32X64 || screen_size == SIZE_64X64] {
        return 64;
    };
    return 32;
}

// pixels covered by a screen size
func pixels_wide[screen_size: u16] return[u32] {
    return tiles_wide[screen_size] * 8;
}

func pixels_high[screen_size: u16] return[u32] {
    return tiles_high[screen_size] * 8;
}

// the BGnCNT value: priority 0 (front) .. 3, character/screen block numbers,
// screen size and colour depth (4 or 8 bits per pixel)
func control[priority: u16, char_block_no: u32, screen_block_no: u32, screen_size: u16, bpp: u16] return[u16] {
    mut v: u16 = priority & 3;
    set v      = v | (((char_block_no & 3) as u16) << 2);
    if[bpp == BPP_8] {
        set v = v | 128;
    };
    set v = v | (((screen_block_no & 31) as u16) << 8);
    set v = v | ((screen_size & 3) << 14);
    return v;
}

// configure layer n fully: priority, character block, screen block, screen
// size and colour depth
func configure[n: u32, priority: u16, char_block_no: u32, screen_block_no: u32, screen_size: u16, bpp: u16] {
    regs::write16[REG_BG0CNT + n * 2, control[priority, char_block_no, screen_block_no, screen_size, bpp]];
}

// layer n (0..3): drawn at priority 0 (front) .. 3, 32x32 tiles, 4-bit colour.
// Kept for existing programs; configure[] exposes the full hardware layout.
func layer[n: u32, priority: u16] {
    configure[n, priority, 0, 28 + n, SIZE_32X32, BPP_4];
}

// layer n's character block becomes the reusable 8x8 graphics starting at
// `first` tile (used by the map model to load a tileset)
func load_graphics[char_block_no: u32, src: u32, tiles: u32, bpp: u16] {
    mut bytes: u32 = tiles * 32;
    if[bpp == BPP_8] {
        set bytes = tiles * 64;
    };
    dma::copy32[char_block[char_block_no], src, bytes / 4];
}

// scroll layer n by (x, y) pixels. The hardware wraps at the configured screen
// size, so values 0..(size-1) are enough; both are masked to 9 bits here.
func scroll[n: u32, x: u32, y: u32] {
    expr sx: u16    = (x & 511) as u16;
    expr sy: u16    = (y & 511) as u16;
    set scroll_x[n] = sx as u32;
    set scroll_y[n] = sy as u32;
    regs::write16[REG_BG0HOFS + n * 4, sx];
    regs::write16[REG_BG0HOFS + n * 4 + 2, sy];
}

// the last horizontal/vertical scroll written to layer n (the hardware
// registers themselves are write-only)
func get_scroll_x[n: u32] return[u32] {
    return scroll_x[n];
}

func get_scroll_y[n: u32] return[u32] {
    return scroll_y[n];
}

// background palette entry i (0..255)
func color[i: u32, c: u16] {
    regs::write16[BG_PALETTE + i * 2, c];
}

// one row (8 pixels, 4 bits each, pixel 0 in the lowest nibble) of a tile
func tile_row[t: u32, row: u32, pixels: u32] {
    regs::write32[BG_TILES + t * 32 + row * 4, pixels];
}

// tile t filled with one palette colour
func tile_fill[t: u32, colour: u32] {
    limit[r = 0][r < 8][r += 1] {
        tile_row[t, r as u32, colour * 286331153];
    };
}

// pixel art (see gba/arts) into background tiles
func art[first: u32, wt: u32, s: str] {
    arts::art_to[BG_TILES, first, wt, s];
}

// a map entry from a tile number, mirror bits and palette bank
func entry[t: u32, palette: u16, hflip: bool, vflip: bool] return[u16] {
    mut e: u16 = ((t & (TILE_MASK as u32)) as u16) | (((palette & 15) << 12) as u16);
    if[hflip] {
        set e = e | HFLIP;
    };
    if[vflip] {
        set e = e | VFLIP;
    };
    return e;
}

func entry_tile[e: u16] return[u32] {
    return (e & TILE_MASK) as u32;
}

func entry_palette[e: u16] return[u16] {
    return (e & PALETTE_MASK) >> 12;
}

func entry_hflip[e: u16] return[bool] {
    return (e & HFLIP) != 0;
}

func entry_vflip[e: u16] return[bool] {
    return (e & VFLIP) != 0;
}

// byte offset of tile (x, y) in a screen made of w x h tiles. A 64-wide map
// is two 32x32 screen blocks side by side; a 64x64 map is four blocks in a
// 2x2 arrangement, exactly the GBA's layout.
func map_offset[w: u32, h: u32, x: u32, y: u32] return[u32] {
    expr blocks_per_row: u32 = w / 32;
    expr block: u32          = (y / 32) * blocks_per_row + (x / 32);
    return block * 2048 + ((y % 32) * 32 + (x % 32)) * 2;
}

// the map entry at (x, y) in a screen of w x h tiles starting at `base`
func get_at[map_base: u32, w: u32, h: u32, x: u32, y: u32] return[u16] {
    return regs::read16[map_base + map_offset[w, h, x, y]];
}

func put_at[map_base: u32, w: u32, h: u32, x: u32, y: u32, e: u16] {
    regs::write16[map_base + map_offset[w, h, x, y], e];
}

// every cell of a w x h screen at `base` becomes `entry`
func fill_at[map_base: u32, w: u32, h: u32, e: u16] {
    expr fill_word: u32 = (e as u32) | ((e as u32) << 16);
    dma::fill32[map_base, fill_word, (w * h) / 2];
}

// ── the original 32x32 fixed layout (backwards compatible) ────────────────

// the map entry at (x, y) (0..31) of layer n
func put[n: u32, x: u32, y: u32, e: u16] {
    regs::write16[MAPS + n * 2048 + (y * 32 + x) * 2, e];
}

// every cell of layer n becomes `entry` (tile | mirror bits | palette bank << 12)
func fill[n: u32, e: u16] {
    expr w: u32 = (e as u32) | ((e as u32) << 16);
    dma::fill32[MAPS + n * 2048, w, 512];
}

// the 64 font glyphs (ASCII 32..95) as tiles first..first+63 in colour 1 of
// whatever palette bank the text uses
func load_font[first: u32] {
    limit[g = 0][g < 64][g += 1] {
        limit[r = 0][r < 8][r += 1] {
            expr b: u32 = font8::data[g * 8 + r] as u32;
            mut px: u32 = 0;
            limit[x = 0][x < 8][x += 1] {
                if[((b >> (x as u32)) & 1) == 1] {
                    set px = px | (1 << ((x as u32) * 4));
                };
            };
            tile_row[first + (g as u32), r as u32, px];
        };
    };
}

// text at (x, y) in a w x h screen at `base`: glyph tiles start at `first`,
// palette bank `bank`; '\n' starts a new line; lower case is folded up
func text_at[map_base: u32, w: u32, h: u32, x: u32, y: u32, s: str, first: u32, bank: u16] {
    mut cx: u32 = x;
    mut cy: u32 = y;
    limit[i = 0][i < len[s] as i64][i += 1] {
        mut c: u32 = s[i] as u32;
        if[c == 10] {
            set cx = x;
            set cy = cy + 1;
        } else {
            if[c >= 97 && c <= 122] {
                set c = c - 32;
            };
            if[c < 32 || c > 95] {
                set c = 63;
            };
            put_at[map_base, w, h, cx % w, cy % h, ((first + c - 32) as u16) | (bank << 12)];
            set cx = cx + 1;
        };
    };
}

// a number in a w x h screen at `base`; returns the cell after the last digit
func number_at[map_base: u32, w: u32, h: u32, x: u32, y: u32, v: u32, first: u32, bank: u16] return[u32] {
    mut digits: u32 = 1;
    mut t: u32      = v;
    limit[t >= 10] {
        set t      = t / 10;
        set digits = digits + 1;
    };
    mut r: u32 = v;
    limit[k = 0][k < digits as i64][k += 1] {
        put_at[
            map_base,
            w,
            h,
            (x + digits - 1 - (k as u32)) % w,
            y % h,
            ((first + 16 + r % 10) as u16) | (bank << 12),
        ];
        set r = r / 10;
    };
    return x + digits;
}

// text on layer n at map cell (x, y): glyph tiles start at `first`, palette
// bank `bank`; '\n' starts a new line; lower case is folded up
func text[n: u32, x: u32, y: u32, s: str, first: u32, bank: u16] {
    mut cx: u32 = x;
    mut cy: u32 = y;
    limit[i = 0][i < len[s] as i64][i += 1] {
        mut c: u32 = s[i] as u32;
        if[c == 10] {
            set cx = x;
            set cy = cy + 1;
        } else {
            if[c >= 97 && c <= 122] {
                set c = c - 32;
            };
            if[c < 32 || c > 95] {
                set c = 63;
            };
            put[n, cx, cy, ((first + c - 32) as u16) | (bank << 12)];
            set cx = cx + 1;
        };
    };
}

// an unsigned number in decimal at (x, y); returns the cell after the last digit
func number[n: u32, x: u32, y: u32, v: u32, first: u32, bank: u16] return[u32] {
    mut digits: u32 = 1;
    mut t: u32      = v;
    limit[t >= 10] {
        set t      = t / 10;
        set digits = digits + 1;
    };
    mut r: u32 = v;
    limit[k = 0][k < digits as i64][k += 1] {
        put[n, x + digits - 1 - (k as u32), y, ((first + 16 + r % 10) as u16) | (bank << 12)];
        set r = r / 10;
    };
    return x + digits;
}
