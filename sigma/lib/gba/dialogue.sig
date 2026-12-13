/*
 * gba/dialogue — tiled-background message windows, wrapped pages and choices.
 *
 * This renderer is designed for mode 0 RPG maps. It allocates one BG character
 * block, one screen block and one BG palette bank from gba::vram, then
 * builds a small 4bpp font and three solid UI tiles. The caller chooses an
 * unused BG layer; the map can keep using the other BGs and OBJ sprites.
 *
 * Text is byte-oriented ASCII (the font folds lowercase to uppercase). The
 * game owns the message string, page offset, selected option and story logic.
 *
 *   expr box = dialogue::open[8, 104, 224, 48, 3, 0,
 *       border, fill, accent, foreground];
 *   dialogue::draw_window[box];
 *   expr next = dialogue::draw_page[box, message, 0];
 *   dialogue::draw_choices[box, "TALK\\nLEAVE\\nLOOK", 3, selected];
 */

use[gba::regs];
use[gba::tile];
use[gba::vram];
use[gba::input];
use[gba::font8];

const GLYPH_FIRST: u32 = 1;
const BORDER_TILE: u32 = 65;
const FILL_TILE: u32   = 66;
const ACCENT_TILE: u32 = 67;
const ARROW_TILE: u32  = 68;

store window {
    x:            u32;
    y:            u32;
    width:        u32;
    height:       u32;
    bg:           u32;
    priority:     u16;
    char_first:   u32;
    map_first:    u32;
    char_block:   u32;
    screen_block: u32;
    palette_bank: u32;
    valid:        bool;
}

func empty_window[x: u32, y: u32, width: u32, height: u32, bg: u32, priority: u16] return[window] {
    return window[
        x = x,
        y = y,
        width = width,
        height = height,
        bg = bg,
        priority = priority,
        char_first = 0,
        map_first = 0,
        char_block = 0,
        screen_block = 0,
        palette_bank = 0,
        valid = false,
    ];
}

func solid_tile[tile_addr: u32, tile_id: u32, colour: u32] {
    expr pixels: u32 = colour * 286331153;
    limit[row = 0][row < 8][row += 1] {
        regs::write32[tile_addr + tile_id * 32 + (row as u32) * 4, pixels];
    };
}

func load_font[tile_addr: u32] {
    limit[g = 0][g < 64][g += 1] {
        limit[row = 0][row < 8][row += 1] {
            expr bits: u32  = font8::data[(g as u32) * 8 + (row as u32)] as u32;
            mut pixels: u32 = 0;
            limit[col = 0][col < 8][col += 1] {
                mut colour: u32 = 2; // opaque window fill
                if[((bits >> (col as u32)) & 1) != 0] {
                    set colour = 4; // text foreground
                };
                set pixels = pixels | (colour << ((col as u32) * 4));
            };
            regs::write32[tile_addr + (GLYPH_FIRST + (g as u32)) * 32 + (row as u32) * 4, pixels];
        };
    };
}

func load_arrow[tile_addr: u32] {
    // ASCII '>' is glyph 62, index 30 in the 32..95 font table.
    limit[row = 0][row < 8][row += 1] {
        expr bits: u32  = font8::data[30 * 8 + (row as u32)] as u32;
        mut pixels: u32 = 0;
        limit[col = 0][col < 8][col += 1] {
            mut colour: u32 = 2;
            if[((bits >> (col as u32)) & 1) != 0] {
                set colour = 3;
            };
            set pixels = pixels | (colour << ((col as u32) * 4));
        };
        regs::write32[tile_addr + ARROW_TILE * 32 + (row as u32) * 4, pixels];
    };
}

func palette_entry[w: window, colour: u32] return[u16] {
    return tile::entry[colour, w.palette_bank as u16, false, false];
}

func put_cell[w: window, x: u32, y: u32, tile_id: u32] {
    tile::put_at[tile::screen_block[w.screen_block], 32, 32, x, y, palette_entry[w, tile_id]];
}

func fill_cells[w: window, x: u32, y: u32, width: u32, height: u32, tile_id: u32] {
    limit[row = 0][row < height as i64][row += 1] {
        limit[col = 0][col < width as i64][col += 1] {
            put_cell[w, x + (col as u32), y + (row as u32), tile_id];
        };
    };
}

/*
 * Allocate a tiled UI window. Coordinates and dimensions are pixels and must
 * be multiples of eight. The window must fit inside the 256x256 screen block.
 * The selected BG is configured at the requested priority; enable its bit in
 * video::mode0[] after opening. Returns valid=false if any pool is exhausted.
 */
func open[
    x: u32,
    y: u32,
    width: u32,
    height: u32,
    bg: u32,
    priority: u16,
    border: u16,
    fill: u16,
    accent: u16,
    foreground: u16,
] return[window] {
    if[(x & 7) != 0 || (y & 7) != 0 || (width & 7) != 0 || (height & 7) != 0 ||
        x > 256 || y > 256 || width > 256 || height > 256 ||
        width < 40 || height < 40 || x + width > 256 || y + height > 256 ||
        bg > 3 || priority > 3] {
        return empty_window[x, y, width, height, bg, priority];
    };

    expr chars: i32 = vram::alloc_bg[512, 512];
    if[chars < 0] {
        return empty_window[x, y, width, height, bg, priority];
    };
    expr map: i32 = vram::alloc_bg[64, 64];
    if[map < 0] {
        vram::free_bg[chars as u32, 512];
        return empty_window[x, y, width, height, bg, priority];
    };
    expr bank: i32 = vram::alloc_pal_bg[];
    if[bank < 0] {
        vram::free_bg[map as u32, 64];
        vram::free_bg[chars as u32, 512];
        return empty_window[x, y, width, height, bg, priority];
    };

    expr char_first: u32   = chars as u32;
    expr map_first: u32    = map as u32;
    expr char_block: u32   = char_first / 512;
    expr screen_block: u32 = map_first / 64;
    expr w = window[
        x = x,
        y = y,
        width = width,
        height = height,
        bg = bg,
        priority = priority,
        char_first = char_first,
        map_first = map_first,
        char_block = char_block,
        screen_block = screen_block,
        palette_bank = bank as u32,
        valid = true,
    ];

    tile::configure[bg, priority, char_block, screen_block, tile::SIZE_32X32, tile::BPP_4];
    tile::color[(bank as u32) * 16 + 1, border];
    tile::color[(bank as u32) * 16 + 2, fill];
    tile::color[(bank as u32) * 16 + 3, accent];
    tile::color[(bank as u32) * 16 + 4, foreground];

    expr char_base: u32 = regs::VRAM + char_first * 32;
    solid_tile[char_base, 0, 0];
    load_font[char_base];
    solid_tile[char_base, BORDER_TILE, 1];
    solid_tile[char_base, FILL_TILE, 2];
    solid_tile[char_base, ACCENT_TILE, 3];
    load_arrow[char_base];
    tile::fill_at[tile::screen_block[screen_block], 32, 32, palette_entry[w, 0]];
    return w;
}

func close[w: window] {
    if[w.valid] {
        // Stop the BG before returning its character/screen blocks to the
        // shared allocator; the game owns this layer while the window is open.
        expr bg_mask: u16 = (1 as u16) << (8 + w.bg);
        regs::write16[regs::REG_DISPCNT, regs::read16[regs::REG_DISPCNT] & (bg_mask ^^ 65535)];
        vram::free_bg[w.char_first, 512];
        vram::free_bg[w.map_first, 64];
        vram::free_pal_bg[w.palette_bank];
    };
}

// Draw a one-tile frame, filled interior and accent rule.
func draw_window[w: window] {
    if[w.valid] {
        expr tx: u32 = w.x / 8;
        expr ty: u32 = w.y / 8;
        expr tw: u32 = w.width / 8;
        expr th: u32 = w.height / 8;
        fill_cells[w, tx, ty, tw, th, BORDER_TILE];
        fill_cells[w, tx + 1, ty + 1, tw - 2, th - 2, FILL_TILE];
        fill_cells[w, tx + 1, ty + 1, tw - 2, 1, ACCENT_TILE];
    };
}

func clear_content[w: window] {
    if[w.valid] {
        expr tx: u32 = w.x / 8;
        expr ty: u32 = w.y / 8;
        expr tw: u32 = w.width / 8;
        expr th: u32 = w.height / 8;
        fill_cells[w, tx + 1, ty + 2, tw - 2, th - 3, FILL_TILE];
    };
}

func glyph_tile[ch: u8] return[u32] {
    mut c: u32 = ch as u32;
    if[c >= 97 && c <= 122] {
        set c = c - 32;
    };
    if[c < 32 || c > 95] {
        set c = 63;
    };
    return GLYPH_FIRST + c - 32;
}

func draw_glyph[w: window, x: u32, y: u32, ch: u8] {
    put_cell[w, x, y, glyph_tile[ch]];
}

// Draw one word-wrapped page at byte offset start. Returns the first byte not
// shown; pass it back after the player confirms to draw the next page.
func draw_page[w: window, s: str, start: u32] return[u32] {
    if[!w.valid] {
        return start;
    };
    clear_content[w];
    expr tw: u32   = w.width / 8;
    expr th: u32   = w.height / 8;
    expr cols: i64 = (tw - 3) as i64; // one cell reserved for the page arrow
    expr rows: i64 = (th - 3) as i64;
    expr left: u32 = w.x / 8 + 1;
    expr top: u32  = w.y / 8 + 2;
    mut i: i64     = start as i64;
    mut col: i64   = 0;
    mut row: i64   = 0;
    limit[(i < len[s] as i64) && (row < rows)] {
        expr ch: u8 = s[i];
        if[ch == 10] {
            set i   = i + 1;
            set col = 0;
            set row = row + 1;
        } elif[ch == 13] {
            set i = i + 1;
        } elif[ch == 32 && col == 0] {
            set i = i + 1;
        } elif[ch == 32] {
            mut run_len: i64 = 0;
            limit[(i + 1 + run_len < len[s] as i64) && (s[i + 1 + run_len] != 32) && (s[i + 1 + run_len] != 10) && (s[i + 1 + run_len] != 13)][run_len += 1] {};
            if[(run_len <= cols) && (col + 1 + run_len > cols)] {
                set col = 0;
                set row = row + 1;
                set i   = i + 1;
            } else {
                set col = col + 1;
                set i   = i + 1;
                if[col >= cols] {
                    set col = 0;
                    set row = row + 1;
                };
            };
        } else {
            mut run_len: i64 = 0;
            limit[(i + run_len < len[s] as i64) && (s[i + run_len] != 32) && (s[i + run_len] != 10) && (s[i + run_len] != 13)][run_len += 1] {};
            if[(col > 0) && (run_len <= cols) && (col + run_len > cols)] {
                set col = 0;
                set row = row + 1;
            } else {
                draw_glyph[w, left + (col as u32), top + (row as u32), ch];
                set i   = i + 1;
                set col = col + 1;
                if[col >= cols] {
                    set col = 0;
                    set row = row + 1;
                };
            };
        };
    };
    if[i < len[s] as i64] {
        put_cell[w, w.x / 8 + tw - 2, w.y / 8 + th - 2, ARROW_TILE];
    };
    return i as u32;
}

// Draw newline-separated choice labels. The menu arrow is independent of the
// font glyph so choice highlighting remains readable against the window fill.
func draw_choices[w: window, items: str, count: u32, selected: u32] {
    if[!w.valid || count == 0] {
        return;
    };
    clear_content[w];
    expr tw: u32   = w.width / 8;
    expr th: u32   = w.height / 8;
    expr rows: u32 = th - 3;
    expr cols: u32 = tw - 4;
    mut i: i64     = 0;
    mut row: u32   = 0;
    limit[(i < len[items] as i64) && (row < count) && (row < rows)] {
        if[row == selected] {
            put_cell[w, w.x / 8 + 1, w.y / 8 + 2 + row, ARROW_TILE];
        };
        mut col: u32 = 0;
        limit[(i < len[items] as i64) && (items[i] != 10) && (items[i] != 13)] {
            if[col < cols] {
                draw_glyph[w, w.x / 8 + 2 + col, w.y / 8 + 2 + row, items[i]];
                set col = col + 1;
            };
            set i = i + 1;
        };
        if[i < len[items] as i64 && items[i] == 13] {
            set i = i + 1;
        };
        if[i < len[items] as i64 && items[i] == 10] {
            set i = i + 1;
        };
        set row = row + 1;
    };
}

// Move a zero-based selection with Up/Down. Selection wraps at both ends.
func move_choice[selected: u32, count: u32, keys: u16] return[u32] {
    if[count == 0] {
        return 0;
    };
    mut at: u32 = selected % count;
    if[(keys & input::KEY_UP) != 0] {
        if[at == 0] {
            set at = count - 1;
        } else {
            set at = at - 1;
        };
    } elif[(keys & input::KEY_DOWN) != 0] {
        set at = (at + 1) % count;
    };
    return at;
}
