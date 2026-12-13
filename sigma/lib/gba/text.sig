// gba/text — 8x8 bitmap text in mode 3. The font (ASCII 32..95, upper
// case; lower case is folded up) is in font8.sig, which
// tools/gba/mkfont.sigs generates.

use[gba::regs];
use[gba::video];

use[gba::font8];

// one 8x8 glyph with its top-left corner at (x, y); `bg` fills the off pixels
// unless it equals `fg` (then they are left alone: transparent)
func glyph[x: u32, y: u32, ch: u8, fg: u16, bg: u16] {
    mut c: u32 = ch as u32;
    if[c >= 97 && c <= 122] {
        set c = c - 32;
    };
    if[c < 32 || c > 95] {
        set c = 63;
    };
    expr goff  = (c - 32) * 8;
    expr mode4 = video::is_mode4[];
    // mode 4, even x, opaque background: whole 16-bit words (two pixels each)
    if[video::is_mode4[] && (x & 1) == 0 && bg != fg] {
        expr dst: u32 = video::back_page[] + y * 240 + x;
        expr f: u16   = fg & 255;
        expr g: u16   = bg & 255;
        limit[row = 0][row < 8][row += 1] {
            expr b: u32    = font8::data[goff + row as u32] as u32;
            expr rowp: u32 = dst + (row as u32) * 240;
            limit[k = 0][k < 4][k += 1] {
                mut lo: u16 = g;
                mut hi: u16 = g;
                if[((b >> (k as u32 * 2)) & 1) == 1] {
                    set lo = f;
                };
                if[((b >> (k as u32 * 2 + 1)) & 1) == 1] {
                    set hi = f;
                };
                regs::write16[rowp + (k as u32) * 2, lo | (hi << 8)];
            };
        };
        return;
    };
    limit[row = 0][row < 8][row += 1] {
        expr bits: u32 = font8::data[goff + row as u32] as u32;
        limit[col = 0][col < 8][col += 1] {
            mut color: u16 = bg;
            if[((bits >> (col as u32)) & 1) == 1] {
                set color = fg;
            } elif[bg == fg] {
                continue;
            };
            if[mode4] {
                video::pixel[x + col as u32, y + row as u32, color];
            } else {
                @unsafe {
                    expr px = regs::VRAM + ((y + row as u32) * 240 + x + col as u32) * 2;
                    volatile_store[bitcast[px, ptr[u16]], color];
                };
            };
        };
    };
}

// a string, one glyph per byte, 8 pixels apart; '\n' starts a new line
func draw[x: u32, y: u32, s: str, fg: u16, bg: u16] {
    mut cx: u32 = x;
    mut cy: u32 = y;
    limit[i = 0][i < len[s] as i64][i += 1] {
        expr ch: u8 = s[i];
        if[ch == 10] {
            set cx = x;
            set cy = cy + 8;
        } else {
            glyph[cx, cy, ch, fg, bg];
            set cx = cx + 8;
        };
    };
}

// an unsigned number in decimal; returns the x just after the last digit
func number[x: u32, y: u32, n: u32, fg: u16, bg: u16] return[u32] {
    mut digits: u32 = 1;
    mut t: u32      = n;
    limit[t >= 10] {
        set t      = t / 10;
        set digits = digits + 1;
    };
    mut v: u32 = n;
    limit[k = 0][k < digits as i64][k += 1] {
        expr pos: u32 = x + (digits - 1 - k as u32) * 8;
        glyph[pos, y, (48 + v % 10) as u8, fg, bg];
        set v = v / 10;
    };
    return x + digits * 8;
}
