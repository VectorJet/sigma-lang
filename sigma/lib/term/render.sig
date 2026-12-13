/*
 * term/render — draws a term::screen buffer on the terminal by writing only
 * what changed since the last frame (a port of the frame encoder of
 * opentui's CliRenderer, opentui/packages/native/src/renderer.zig,
 * prepareRenderFrameWithWriter).
 *
 * The renderer owns two buffers: `next`, which the program draws into, and
 * `current`, what the terminal shows. A frame compares them row by row, then
 * cell by cell, and writes runs of changed cells: a cursor move and one
 * style per run, a reset when the style changes or a run ends. An unchanged
 * frame writes nothing at all. Frames are wrapped in synchronized output
 * (DEC mode 2026) when the terminal supports it, so they never tear.
 *
 *   mut r = render::renderer_new[80, 24, terminal::COLOR_TRUE];
 *   expr rp = addr[r];
 *   expr np = rp.next[];             // draw into this
 *   ...
 *   eval rp.frame[];                 // the escape codes, in rp's output buffer
 *   rp.write_to[1];                  // to stdout
 *
 * Colors go out as the terminal's color level allows (term::color): RGB,
 * indexed, the 16 base colors, or none. Hyperlinks (attribute bits 8 and
 * up) go out as OSC 8 unless set_links[false]. Image placements
 * (screen::draw_image) also go out as real images with set_images[true] (the
 * Kitty graphics protocol, cropped to what shows) or set_sixel (scaled to the
 * cell size; cells under a sixel are not written over it), over their
 * half-block cells.
 */

mode[functional];

use[std::alloc::heap];
use[min from std::core::order];
use[std::platform::syscall::calls];
use[std::io::terminal];
use[term::color];
use[term::screen];

private func alloc[n: i64] return[i64] {
    @unsafe {
        match heap::malloc[n] {
            Ok[p] => { return bitcast[p, i64]; },
            Err[e] => { return 0; },
        };
    };
}

private func put[a: i64, i: i64, v: i64] {
    @unsafe {
        set deref[bitcast[a + i, rawptr], u8] = (v & 255) as u8;
    };
}

// cursor shapes (DECSCUSR)
const CURSOR_DEFAULT: i64   = 0;
const CURSOR_BLOCK: i64     = 1;
const CURSOR_LINE: i64      = 2;
const CURSOR_UNDERLINE: i64 = 3;

store renderer {
    mut cur:     screen::buffer;
    mut nxt:     screen::buffer;
    mut width:   i64;
    mut height:  i64;
    mut level:   i64;  // terminal::COLOR_*
    mut sync:    bool; // wrap frames in DEC 2026
    mut links:   bool; // write hyperlinks (OSC 8)
    mut images:  i64;  // how images go out: IMAGES_NONE (half blocks only), _KITTY, _SIXEL
    mut cell_w:  i64;  // a cell's size in pixels (sixel scales images to it)
    mut cell_h:  i64;
    mut scratch: i64;  // sixel encoding's pixel rows
    mut scr_cap: i64;
    mut shown:   i64;  // the placements on the terminal (screen::P_WORDS words each)
    mut nshown:  i64;
    mut sent:    i64;  // image ids the terminal holds
    mut nsent:   i64;
    mut force:   bool; // repaint every cell next frame
    mut bg:      i64;  // what `next` starts each frame as
    mut out:     i64;  // the frame's bytes
    mut out_cap: i64;
    mut out_len: i64;
    // the cursor the program asked for, and what the terminal has
    mut cur_visible:   bool;
    mut cur_x:         i64;
    mut cur_y:         i64;
    mut cur_style:     i64;
    mut cur_blink:     bool;
    mut last_known:    bool; // the last_* fields are valid
    mut last_visible:  bool;
    mut last_x:        i64;
    mut last_y:        i64;
    mut last_style:    i64;
    mut last_blink:    bool;
    mut cells_updated: i64;

    // the buffer to draw this frame into
    op next[self: noescape ptr[renderer]] return[ptr[screen::buffer]] {
        @unsafe {
            return addr[self.nxt];
        };
    }

    op current[self: noescape ptr[renderer]] return[ptr[screen::buffer]] {
        @unsafe {
            return addr[self.cur];
        };
    }

    // the color `next` is cleared to after each frame
    op set_background[self: noescape ptr[renderer], bg: i64] {
        @unsafe {
            set self.bg = bg;
            expr np     = addr[self.nxt];
            np.clear[bg];
        };
    }

    op set_sync[self: noescape ptr[renderer], on: bool] {
        @unsafe {
            set self.sync = on;
        };
    }

    // whether images go out with the Kitty graphics protocol (else only their
    // half-block cells show)
    op set_images[self: noescape ptr[renderer], on: bool] {
        @unsafe {
            if[on] {
                set self.images = IMAGES_KITTY;
            } else {
                set self.images = IMAGES_NONE;
            };
            set self.force = true;
        };
    }

    // images go out as sixels, scaled to cells of cw x ch pixels
    op set_sixel[self: noescape ptr[renderer], cw: i64, ch: i64] {
        @unsafe {
            set self.images = IMAGES_SIXEL;
            if[cw > 0 && ch > 0] {
                set self.cell_w = cw;
                set self.cell_h = ch;
            };
            set self.force = true;
        };
    }

    // whether hyperlinks are written (OSC 8); terminals without them show the text

    op set_links[self: noescape ptr[renderer], on: bool] {
        @unsafe {
            set self.links = on;
            set self.force = true;
        };
    }

    op set_level[self: noescape ptr[renderer], level: i64] {
        @unsafe {
            set self.level = level;
            set self.force = true;
        };
    }

    // show the cursor at (x, y) (0-based) with a shape, or hide it
    op set_cursor[self: noescape ptr[renderer], visible: bool, x: i64, y: i64, style: i64, blink: bool] {
        @unsafe {
            set self.cur_visible = visible;
            set self.cur_x       = x;
            set self.cur_y       = y;
            set self.cur_style   = style;
            set self.cur_blink   = blink;
        };
    }

    // new terminal size: both buffers are reallocated and the next frame repaints everything
    op resize[self: noescape ptr[renderer], w: i64, h: i64] {
        @unsafe {
            set self.width  = w;
            set self.height = h;
            expr cp         = addr[self.cur];
            expr np         = addr[self.nxt];
            cp.resize[w, h, screen::rgb[0, 0, 0]];
            np.resize[w, h, self.bg];
            set self.force = true;
        };
    }

    // forget what the terminal shows (after it was cleared or written by someone else)
    op invalidate[self: noescape ptr[renderer]] {
        @unsafe {
            set self.force      = true;
            set self.last_known = false;
        };
    }

    // encode a frame into the output buffer; its length (0: nothing changed)
    op frame[self: noescape ptr[renderer]] return[i64] {
        return encode_frame[self];
    }

    // rows 0 until `rows` of `next` as plain lines for scrollback (no cursor
    // moves, no alternate screen): each line ends in a reset and a newline,
    // trailing blank cells are dropped, and `next` is cleared
    op lines[self: noescape ptr[renderer], rows: i64] return[i64] {
        return encode_lines[self, rows];
    }

    op output_at[self: noescape ptr[renderer]] return[i64] {
        @unsafe {
            return self.out;
        };
    }

    op output_len[self: noescape ptr[renderer]] return[i64] {
        @unsafe {
            return self.out_len;
        };
    }

    // the frame's bytes as text (valid until the next frame)
    op output[self: noescape ptr[renderer]] return[str] {
        @unsafe {
            return view[bitcast[self.out, ptr[u8]], self.out_len] as str;
        };
    }

    // write the frame's bytes to fd
    op write_to[self: noescape ptr[renderer], fd: i64] {
        @unsafe {
            mut off: i64 = 0;
            limit[off < self.out_len] {
                expr k = calls::sys_write[fd, self.out + off, self.out_len - off];
                if[k <= 0] {
                    break;
                };
                set off += k;
            };
        };
    }
}

func renderer_new[w: i64, h: i64, level: i64] return[renderer] {
    return renderer[
        cur = screen::buffer_new[w, h],
        nxt = screen::buffer_new[w, h],
        width = w,
        height = h,
        level = level,
        sync = true,
        links = true,
        images = IMAGES_NONE,
        cell_w = 10,
        cell_h = 20,
        scratch = 0,
        scr_cap = 0,
        shown = alloc[screen::PLACE_MAX * screen::P_WORDS * 8],
        nshown = 0,
        sent = alloc[SENT_MAX * 8],
        nsent = 0,
        force = true,
        bg = screen::TRANSPARENT,
        out = alloc[65536],
        out_cap = 65536,
        out_len = 0,
        cur_visible = false,
        cur_x = 0,
        cur_y = 0,
        cur_style = CURSOR_DEFAULT,
        cur_blink = false,
        last_known = false,
        last_visible = false,
        last_x = 0,
        last_y = 0,
        last_style = 0,
        last_blink = false,
        cells_updated = 0,
    ];
}

// ---- output ----------------------------------------------------------------------------------------------

private func ensure[r: noescape ptr[renderer], extra: i64] {
    @unsafe {
        if[r.out_len + extra <= r.out_cap] {
            return;
        };
        mut cap = r.out_cap * 2;
        limit[cap < r.out_len + extra] {
            set cap = cap * 2;
        };
        expr nb    = alloc[cap];
        mut i: i64 = 0;
        limit[i < r.out_len][i += 1] {
            put[nb, i, deref[bitcast[r.out + i, rawptr], u8] as i64];
        };
        heap::free[bitcast[r.out, voidptr]];
        set r.out     = nb;
        set r.out_cap = cap;
    };
}

private func emit_byte[r: noescape ptr[renderer], b: i64] {
    @unsafe {
        ensure[r, 1];
        put[r.out, r.out_len, b];
        set r.out_len += 1;
    };
}

private func emit[r: noescape ptr[renderer], s: str] {
    mut i: i64 = 0;
    limit[i < (s.len as i64)][i += 1] {
        emit_byte[r, s[i] as i64];
    };
}

private func emit_int[r: noescape ptr[renderer], v: i64] {
    if[v >= 10] {
        emit_int[r, v / 10];
    };
    emit_byte[r, 48 + v % 10];
}

private func emit_cp[r: noescape ptr[renderer], cp: i64] {
    if[cp < 128] {
        emit_byte[r, cp];
    } elif[cp < 2048] {
        emit_byte[r, 192 | (cp >> 6)];
        emit_byte[r, 128 | (cp & 63)];
    } elif[cp < 65536] {
        emit_byte[r, 224 | (cp >> 12)];
        emit_byte[r, 128 | ((cp >> 6) & 63)];
        emit_byte[r, 128 | (cp & 63)];
    } else {
        emit_byte[r, 240 | (cp >> 18)];
        emit_byte[r, 128 | ((cp >> 12) & 63)];
        emit_byte[r, 128 | ((cp >> 6) & 63)];
        emit_byte[r, 128 | (cp & 63)];
    };
}

// ESC [ row ; col H, 1-based
private func move_to[r: noescape ptr[renderer], x: i64, y: i64] {
    emit[r, "\x1b["];
    emit_int[r, y];
    emit_byte[r, 59];
    emit_int[r, x];
    emit_byte[r, 72];
}

// one color as the terminal's level allows (opentui's emitColor)
private func emit_color[r: noescape ptr[renderer], c: i64, bg: bool] {
    @unsafe {
        expr level = r.level;
        if[level <= terminal::COLOR_NONE] {
            return;
        };
        if[screen::intent[c] == screen::INTENT_DEFAULT || (bg && screen::alpha[c] == 0)] {
            if[bg] {
                emit[r, "\x1b[49m"];
            } else {
                emit[r, "\x1b[39m"];
            };
            return;
        };
        mut base: i64 = 38;
        if[bg] {
            set base = 48;
        };
        mut idx: i64 = 0 - 1;
        if[screen::intent[c] == screen::INTENT_INDEXED && level >= terminal::COLOR_256] {
            set idx = screen::slot[c];
        } elif[level == terminal::COLOR_256] {
            set idx = color::rgb_to_xterm[(screen::red[c] << 16) | (screen::green[c] << 8) | screen::blue[c]];
        };
        if[idx >= 0] {
            emit[r, "\x1b["];
            emit_int[r, base];
            emit[r, ";5;"];
            emit_int[r, idx];
            emit_byte[r, 109];
            return;
        };
        if[level == terminal::COLOR_BASIC] {
            mut k = 0;
            if[screen::intent[c] == screen::INTENT_INDEXED] {
                set k = color::xterm_to_basic[screen::slot[c]];
            } else {
                set k = color::xterm_to_basic[color::rgb_to_xterm[(screen::red[c] << 16) | (screen::green[c] << 8) | screen::blue[c]]];
            };
            emit[r, "\x1b["];
            if[k < 8] {
                emit_int[r, base - 8 + k];
            } else {
                emit_int[r, base - 8 + 60 + k - 8];
            };
            emit_byte[r, 109];
            return;
        };
        emit[r, "\x1b["];
        emit_int[r, base];
        emit[r, ";2;"];
        emit_int[r, screen::red[c]];
        emit_byte[r, 59];
        emit_int[r, screen::green[c]];
        emit_byte[r, 59];
        emit_int[r, screen::blue[c]];
        emit_byte[r, 109];
    };
}

private func emit_attrs[r: noescape ptr[renderer], a: i64] {
    if[(a & screen::ATTR_BOLD) != 0] { emit[r, "\x1b[1m"]; };
    if[(a & screen::ATTR_DIM) != 0] { emit[r, "\x1b[2m"]; };
    if[(a & screen::ATTR_ITALIC) != 0] { emit[r, "\x1b[3m"]; };
    if[(a & screen::ATTR_UNDERLINE) != 0] { emit[r, "\x1b[4m"]; };
    if[(a & screen::ATTR_BLINK) != 0] { emit[r, "\x1b[5m"]; };
    if[(a & screen::ATTR_INVERSE) != 0] { emit[r, "\x1b[7m"]; };
    if[(a & screen::ATTR_HIDDEN) != 0] { emit[r, "\x1b[8m"]; };
    if[(a & screen::ATTR_STRIKE) != 0] { emit[r, "\x1b[9m"]; };
}

// the frame starts lazily, so a frame with no change writes nothing
private func begin_frame[r: noescape ptr[renderer], started: bool] return[bool] {
    @unsafe {
        if[started] {
            return true;
        };
        if[r.sync] {
            emit[r, "\x1b[?2026h"];
        };
        emit[r, "\x1b[?25l"];
        return true;
    };
}

// ---- the frame -------------------------------------------------------------------------------------------

func encode_frame[r: noescape ptr[renderer]] return[i64] {
    @unsafe {
        set r.out_len       = 0;
        set r.cells_updated = 0;
        expr cp             = addr[r.cur];
        expr np             = addr[r.nxt];
        expr w              = r.width;
        expr h              = r.height;
        // sixels sit in the cells: when they move, everything repaints under the new ones
        mut force  = r.force;
        expr sixel = r.images == IMAGES_SIXEL;
        if[sixel && !same_rects[r, np]] {
            set force = true;
        };
        mut started       = false;
        mut have          = false; // a current style
        mut cfg: i64      = 0;
        mut cbg: i64      = 0;
        mut cat: i64      = 0;
        mut cur_link: i64 = 0; // the hyperlink open on the terminal
        mut use_rows      = !force;
        mut y: i64        = 0;
        limit[y < h][y += 1] {
            if[use_rows && rows_equal[cp, np, y, w]] {
                continue;
            };
            mut run: i64 = 0;
            expr before  = r.cells_updated;
            mut x: i64   = 0;
            limit[x < w][x += 1] {
                expr ch  = np.cell_char[x, y];
                expr fg  = np.cell_fg[x, y];
                expr bg  = np.cell_bg[x, y];
                expr at  = np.cell_attr[x, y];
                expr idx = y * w + x;
                if[sixel && !force && under_image[np, x, y]] {
                    // a sixel covers it: writing the cell would erase the image
                    cp.put_raw[idx, ch, fg, bg, at];
                    continue;
                };
                if[!force && ch == cp.cell_char[x, y] && at == cp.cell_attr[x, y] && fg == cp.cell_fg[x, y] && bg == cp.cell_bg[x, y]] {
                    if[run > 0] {
                        emit[r, "\x1b[0m"];
                        set run = 0;
                    };
                    continue;
                };
                if[screen::is_continuation[ch]] {
                    // nothing to write: starting a run here would land inside the wide character
                    cp.put_raw[idx, ch, fg, bg, at];
                    set r.cells_updated += 1;
                    continue;
                };
                set started = begin_frame[r, started];
                if[r.links] {
                    expr lk = screen::link_of[at];
                    if[lk != cur_link] {
                        if[cur_link != 0] {
                            emit[r, "\x1b]8;;\x1b\\"];
                        };
                        set cur_link = lk;
                        if[lk != 0] {
                            emit[r, "\x1b]8;id="];
                            emit_int[r, lk];
                            emit_byte[r, 59];
                            emit[r, screen::link_url[lk]];
                            emit[r, "\x1b\\"];
                        };
                    };
                };
                expr same = have && fg == cfg && bg == cbg && at == cat;
                if[!same || run == 0] {
                    if[run > 0] {
                        emit[r, "\x1b[0m"];
                    };
                    set run  = 0;
                    set have = true;
                    set cfg  = fg;
                    set cbg  = bg;
                    set cat  = at;
                    move_to[r, x + 1, y + 1];
                    emit_color[r, fg, false];
                    emit_color[r, bg, true];
                    emit_attrs[r, at];
                };
                if[ch >= 32 && ch <= 126] {
                    emit_byte[r, ch];
                } elif[screen::is_grapheme[ch]] {
                    emit[r, screen::grapheme_bytes[ch]];
                } else {
                    emit_cp[r, ch];
                };
                set run += 1;
                cp.put_raw[idx, ch, fg, bg, at];
                set r.cells_updated += 1;
            };
            // a new run sets colors but only turns attributes on, so close an attributed run
            if[run > 0 && (cat & 255) != 0] {
                emit[r, "\x1b[0m"];
            };
            if[r.cells_updated - before == w] {
                set use_rows = false;
            };
        };
        if[cur_link != 0] {
            emit[r, "\x1b]8;;\x1b\\"];
        };
        if[r.images == IMAGES_KITTY] {
            set started = encode_kitty[r, np, force, started];
        } elif[sixel] {
            set started = encode_sixel[r, np, force, started];
        };
        if[started] {
            emit[r, "\x1b[0m"];
        };
        set started = encode_cursor[r, started];
        // only close sync if it was opened: a no-op frame stays empty
        if[started && r.sync] {
            emit[r, "\x1b[?2026l"];
        };
        set r.force = false;
        np.clear[r.bg];
        return r.out_len;
    };
}

func encode_lines[r: noescape ptr[renderer], rows: i64] return[i64] {
    @unsafe {
        set r.out_len = 0;
        expr np       = addr[r.nxt];
        expr w        = r.width;
        expr h        = min[rows, r.height];
        mut y: i64    = 0;
        limit[y < h][y += 1] {
            // the last cell that shows something
            mut end: i64 = w;
            limit[end > 0] {
                expr ch = np.cell_char[end - 1, y];
                expr bg = np.cell_bg[end - 1, y];
                expr blank = (ch == 32 || ch == 0) && (screen::alpha[bg] == 0 || screen::intent[bg] == screen::INTENT_DEFAULT) && (np.cell_attr[
                    end - 1,
                    y,
                ] & 255) == 0;
                if[!blank] {
                    break;
                };
                set end -= 1;
            };
            mut have          = false;
            mut cfg: i64      = 0;
            mut cbg: i64      = 0;
            mut cat: i64      = 0;
            mut cur_link: i64 = 0;
            mut x: i64        = 0;
            limit[x < end][x += 1] {
                expr ch = np.cell_char[x, y];
                if[screen::is_continuation[ch]] {
                    continue;
                };
                expr fg = np.cell_fg[x, y];
                expr bg = np.cell_bg[x, y];
                expr at = np.cell_attr[x, y];
                if[r.links] {
                    expr lk = screen::link_of[at];
                    if[lk != cur_link] {
                        if[cur_link != 0] {
                            emit[r, "\x1b]8;;\x1b\\"];
                        };
                        set cur_link = lk;
                        if[lk != 0] {
                            emit[r, "\x1b]8;;"];
                            emit[r, screen::link_url[lk]];
                            emit[r, "\x1b\\"];
                        };
                    };
                };
                if[!have || fg != cfg || bg != cbg || at != cat] {
                    if[have && (cat & 255) != 0] {
                        emit[r, "\x1b[0m"];
                    };
                    set have = true;
                    set cfg  = fg;
                    set cbg  = bg;
                    set cat  = at;
                    emit_color[r, fg, false];
                    emit_color[r, bg, true];
                    emit_attrs[r, at];
                };
                if[ch == 0] {
                    emit_byte[r, 32];
                } elif[ch >= 32 && ch <= 126] {
                    emit_byte[r, ch];
                } elif[screen::is_grapheme[ch]] {
                    emit[r, screen::grapheme_bytes[ch]];
                } else {
                    emit_cp[r, ch];
                };
            };
            if[cur_link != 0] {
                emit[r, "\x1b]8;;\x1b\\"];
            };
            emit[r, "\x1b[0m\n"];
        };
        np.clear[r.bg];
        return r.out_len;
    };
}

private func rows_equal[
    cp: noescape ptr[screen::buffer],
    np: noescape ptr[screen::buffer],
    y: i64,
    w: i64,
] return[bool] {
    mut x: i64 = 0;
    limit[x < w][x += 1] {
        if[cp.cell_char[x, y] != np.cell_char[x, y] || cp.cell_fg[x, y] != np.cell_fg[x, y] || cp.cell_bg[x, y] != np.cell_bg[x, y] || cp.cell_attr[x, y] != np.cell_attr[x, y]] {
            return false;
        };
    };
    return true;
}

// restore the cursor when the frame wrote anything or the cursor changed;
// whether the frame has started now
private func encode_cursor[r: noescape ptr[renderer], started0: bool] return[bool] {
    @unsafe {
        mut started = started0;
        if[r.cur_visible] {
            expr known         = r.last_known;
            expr style_changed = !known || r.last_style != r.cur_style || r.last_blink != r.cur_blink;
            expr pos_changed   = !known || r.last_x != r.cur_x || r.last_y != r.cur_y;
            expr vis_changed   = !known || !r.last_visible;
            if[started || style_changed || pos_changed || vis_changed] {
                set started = begin_frame[r, started];
                if[style_changed] {
                    emit_cursor_style[r, r.cur_style, r.cur_blink];
                };
                move_to[r, r.cur_x + 1, r.cur_y + 1];
                emit[r, "\x1b[?25h"];
            };
            set r.last_known   = true;
            set r.last_visible = true;
            set r.last_x       = r.cur_x;
            set r.last_y       = r.cur_y;
            set r.last_style   = r.cur_style;
            set r.last_blink   = r.cur_blink;
        } else {
            if[!started && (!r.last_known || r.last_visible)] {
                set started = begin_frame[r, started];
            };
            set r.last_known   = true;
            set r.last_visible = false;
        };
        return started;
    };
}

private func emit_cursor_style[r: noescape ptr[renderer], style: i64, blink: bool] {
    if[style == CURSOR_BLOCK] {
        if[blink] {
            emit[r, "\x1b[1 q"];
        } else {
            emit[r, "\x1b[2 q"];
        };
    } elif[style == CURSOR_LINE] {
        if[blink] {
            emit[r, "\x1b[5 q"];
        } else {
            emit[r, "\x1b[6 q"];
        };
    } elif[style == CURSOR_UNDERLINE] {
        if[blink] {
            emit[r, "\x1b[3 q"];
        } else {
            emit[r, "\x1b[4 q"];
        };
    } else {
        emit[r, "\x1b[0 q"];
    };
}

// ---- images ----------------------------------------------------------------------------------------------

const IMAGES_NONE: i64  = 0;
const IMAGES_KITTY: i64 = 1;
const IMAGES_SIXEL: i64 = 2;
const SENT_MAX: i64     = 256;

expr B64: str = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

private func shown_word[r: noescape ptr[renderer], k: i64, f: i64] return[i64] {
    @unsafe {
        return deref[bitcast[r.shown + (k * screen::P_WORDS + f) * 8, rawptr], i64];
    };
}

// this frame's placements, as on the terminal from now on
private func remember[r: noescape ptr[renderer], np: noescape ptr[screen::buffer]] {
    @unsafe {
        mut k: i64 = 0;
        limit[k < np.placements[]][k += 1] {
            mut f: i64 = 0;
            limit[f < screen::P_WORDS][f += 1] {
                set deref[bitcast[r.shown + (k * screen::P_WORDS + f) * 8, rawptr], i64] = np.placement[k, f];
            };
        };
        set r.nshown = np.placements[];
    };
}

// whether this frame's placements are the ones on the terminal (ids and crops too)
private func same_places[r: noescape ptr[renderer], np: noescape ptr[screen::buffer]] return[bool] {
    if[np.placements[] != r.nshown] {
        return false;
    };
    mut k: i64 = 0;
    limit[k < np.placements[]][k += 1] {
        mut f: i64 = 0;
        limit[f < screen::P_WORDS][f += 1] {
            if[f != screen::PL_IMG && np.placement[k, f] != shown_word[r, k, f]] {
                return false;
            };
        };
    };
    return true;
}

// whether the placements cover the same cells as those on the terminal
private func same_rects[r: noescape ptr[renderer], np: noescape ptr[screen::buffer]] return[bool] {
    if[np.placements[] != r.nshown] {
        return false;
    };
    mut k: i64 = 0;
    limit[k < np.placements[]][k += 1] {
        mut f = screen::PL_X;
        limit[f <= screen::PL_ROWS][f += 1] {
            if[np.placement[k, f] != shown_word[r, k, f]] {
                return false;
            };
        };
    };
    return true;
}

private func under_image[np: noescape ptr[screen::buffer], x: i64, y: i64] return[bool] {
    mut k: i64 = 0;
    limit[k < np.placements[]][k += 1] {
        expr px = np.placement[k, screen::PL_X];
        expr py = np.placement[k, screen::PL_Y];
        if[x >= px && y >= py && x < px + np.placement[k, screen::PL_COLS] && y < py + np.placement[k, screen::PL_ROWS]] {
            return true;
        };
    };
    return false;
}

// ---- the Kitty graphics protocol ----

// base64 of n bytes at a
private func emit_b64[r: noescape ptr[renderer], a: i64, n: i64] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < n][i += 3] {
            expr b0     = deref[bitcast[a + i, rawptr], u8] as i64;
            mut b1: i64 = 0;
            mut b2: i64 = 0;
            if[i + 1 < n] {
                set b1 = deref[bitcast[a + i + 1, rawptr], u8] as i64;
            };
            if[i + 2 < n] {
                set b2 = deref[bitcast[a + i + 2, rawptr], u8] as i64;
            };
            expr v = (b0 << 16) | (b1 << 8) | b2;
            emit_byte[r, B64[(v >> 18) & 63] as i64];
            emit_byte[r, B64[(v >> 12) & 63] as i64];
            if[i + 1 < n] {
                emit_byte[r, B64[(v >> 6) & 63] as i64];
            } else {
                emit_byte[r, 61];
            };
            if[i + 2 < n] {
                emit_byte[r, B64[v & 63] as i64];
            } else {
                emit_byte[r, 61];
            };
        };
    };
}

private func sent_at[r: noescape ptr[renderer], id: i64] return[i64] {
    @unsafe {
        mut k: i64 = 0;
        limit[k < r.nsent][k += 1] {
            if[deref[bitcast[r.sent + k * 8, rawptr], i64] == id] {
                return k;
            };
        };
        return 0 - 1;
    };
}

// the image's pixels to the terminal, as id (3072-byte chunks, 4096 in base64)
private func transmit[r: noescape ptr[renderer], id: i64, img: noescape ptr[screen::image]] {
    @unsafe {
        expr total  = img.width * img.height * 4;
        mut at: i64 = 0;
        mut first   = true;
        limit[first || at < total] {
            expr chunk = min[3072, total - at];
            emit[r, "\x1b_G"];
            if[first] {
                emit[r, "a=t,f=32,q=2,s="];
                emit_int[r, img.width];
                emit[r, ",v="];
                emit_int[r, img.height];
                emit[r, ",i="];
                emit_int[r, id];
                emit_byte[r, 44];
            };
            if[at + chunk < total] {
                emit[r, "m=1;"];
            } else {
                emit[r, "m=0;"];
            };
            emit_b64[r, img.px + at, chunk];
            emit[r, "\x1b\\"];
            set at += chunk;
            set first = false;
        };
        if[r.nsent < SENT_MAX] {
            set deref[bitcast[r.sent + r.nsent * 8, rawptr], i64] = id;
            set r.nsent += 1;
        };
    };
}

private func placed[np: noescape ptr[screen::buffer], id: i64] return[bool] {
    mut k: i64 = 0;
    limit[k < np.placements[]][k += 1] {
        if[np.placement[k, screen::PL_ID] == id] {
            return true;
        };
    };
    return false;
}

// When the placements changed (or everything repaints): delete the old
// placements, free the images no longer shown, send images the terminal does
// not hold, and place this frame's, each cropped to its visible part.
func encode_kitty[
    r: noescape ptr[renderer],
    np: noescape ptr[screen::buffer],
    force: bool,
    started0: bool,
] return[bool] {
    @unsafe {
        mut started = started0;
        if[!force && same_places[r, np]] {
            return started;
        };
        set started = begin_frame[r, started];
        if[r.nshown > 0 || force] {
            emit[r, "\x1b_Ga=d,d=a,q=2\x1b\\"];
        };
        // images not shown any more: their data goes too (d=I)
        mut k = r.nsent - 1;
        limit[k >= 0][k -= 1] {
            expr id = deref[bitcast[r.sent + k * 8, rawptr], i64];
            if[!placed[np, id]] {
                emit[r, "\x1b_Ga=d,d=I,q=2,i="];
                emit_int[r, id];
                emit[r, "\x1b\\"];
                set r.nsent -= 1;
                set deref[
                    bitcast[
                        r.sent + k * 8,
                        rawptr,
                    ],
                    i64,
                ] = deref[bitcast[r.sent + r.nsent * 8, rawptr], i64];
            };
        };
        set k = 0;
        limit[k < np.placements[]][k += 1] {
            expr id  = np.placement[k, screen::PL_ID];
            expr img = bitcast[np.placement[k, screen::PL_IMG], ptr[screen::image]];
            if[sent_at[r, id] < 0] {
                transmit[r, id, img];
            };
            move_to[r, np.placement[k, screen::PL_X] + 1, np.placement[k, screen::PL_Y] + 1];
            emit[r, "\x1b_Ga=p,q=2,C=1,i="];
            emit_int[r, id];
            emit[r, ",p="];
            emit_int[r, k + 1];
            emit[r, ",c="];
            emit_int[r, np.placement[k, screen::PL_COLS]];
            emit[r, ",r="];
            emit_int[r, np.placement[k, screen::PL_ROWS]];
            if[np.placement[k, screen::PL_SX] != 0 || np.placement[k, screen::PL_SY] != 0 || np.placement[k, screen::PL_SW] != img.width || np.placement[k, screen::PL_SH] != img.height] {
                // only part of it shows: the source rectangle
                emit[r, ",x="];
                emit_int[r, np.placement[k, screen::PL_SX]];
                emit[r, ",y="];
                emit_int[r, np.placement[k, screen::PL_SY]];
                emit[r, ",w="];
                emit_int[r, np.placement[k, screen::PL_SW]];
                emit[r, ",h="];
                emit_int[r, np.placement[k, screen::PL_SH]];
            };
            emit[r, "\x1b\\"];
        };
        remember[r, np];
        return started;
    };
}

// ---- sixel ----

// the 6x6x6 color cube entry of a pixel, or -1 when it is transparent
private func cube_of[c: i64] return[i64] {
    if[((c >> 24) & 255) < 128] {
        return 0 - 1;
    };
    return ((c & 255) * 6 / 256) * 36 + (((c >> 8) & 255) * 6 / 256) * 6 + ((c >> 16) & 255) * 6 / 256;
}

// a sixel character: 63 + the six bits
private func emit_sixel_run[r: noescape ptr[renderer], bits: i64, n: i64] {
    if[n > 3] {
        emit_byte[r, 33];
        emit_int[r, n];
        emit_byte[r, 63 + bits];
        return;
    };
    mut k: i64 = 0;
    limit[k < n][k += 1] {
        emit_byte[r, 63 + bits];
    };
}

// the placement's pixels scaled to its cells, as one sixel image at the cursor
private func emit_sixel[r: noescape ptr[renderer], np: noescape ptr[screen::buffer], k: i64] {
    @unsafe {
        expr img = bitcast[np.placement[k, screen::PL_IMG], ptr[screen::image]];
        expr sx  = np.placement[k, screen::PL_SX];
        expr sy  = np.placement[k, screen::PL_SY];
        expr sw  = np.placement[k, screen::PL_SW];
        expr sh  = np.placement[k, screen::PL_SH];
        expr pw  = np.placement[k, screen::PL_COLS] * r.cell_w;
        expr ph  = np.placement[k, screen::PL_ROWS] * r.cell_h;
        // room for six rows of cube indexes
        if[r.scr_cap < pw * 6 * 8] {
            if[r.scratch != 0] {
                heap::free[bitcast[r.scratch, voidptr]];
            };
            set r.scr_cap = pw * 6 * 8;
            set r.scratch = alloc[r.scr_cap];
        };
        expr band = r.scratch;
        // P2 = 1: unset pixels stay transparent; then the raster size and the cube palette
        emit[r, "\x1bP0;1;0q\"1;1;"];
        emit_int[r, pw];
        emit_byte[r, 59];
        emit_int[r, ph];
        mut c: i64 = 0;
        limit[c < 216][c += 1] {
            emit_byte[r, 35];
            emit_int[r, c];
            emit[r, ";2;"];
            emit_int[r, (c / 36) * 20];
            emit_byte[r, 59];
            emit_int[r, ((c / 6) % 6) * 20];
            emit_byte[r, 59];
            emit_int[r, (c % 6) * 20];
        };
        mut y0: i64 = 0;
        limit[y0 < ph][y0 += 6] {
            // this band's colors
            mut used: array[i64, 4] = [0, 0, 0, 0];
            mut dy: i64             = 0;
            limit[dy < 6][dy += 1] {
                mut x: i64 = 0;
                limit[x < pw][x += 1] {
                    mut ci: i64 = 0 - 1;
                    if[y0 + dy < ph] {
                        set ci = cube_of[img.pixel[sx + x * sw / pw, sy + (y0 + dy) * sh / ph]];
                    };
                    set deref[bitcast[band + (dy * pw + x) * 8, rawptr], i64] = ci;
                    if[ci >= 0] {
                        set used[ci / 64] = used[ci / 64] | (1 << (ci % 64));
                    };
                };
            };
            // one pass per color, back to the band's start with $
            set c = 0;
            limit[c < 216][c += 1] {
                if[(used[c / 64] & (1 << (c % 64))) == 0] {
                    continue;
                };
                emit_byte[r, 35];
                emit_int[r, c];
                mut run_bits: i64 = 0 - 1;
                mut run: i64      = 0;
                mut x: i64        = 0;
                limit[x < pw][x += 1] {
                    mut bits: i64 = 0;
                    set dy        = 0;
                    limit[dy < 6][dy += 1] {
                        if[deref[bitcast[band + (dy * pw + x) * 8, rawptr], i64] == c] {
                            set bits = bits | (1 << dy);
                        };
                    };
                    if[bits == run_bits] {
                        set run += 1;
                    } else {
                        if[run > 0] {
                            emit_sixel_run[r, run_bits, run];
                        };
                        set run_bits = bits;
                        set run      = 1;
                    };
                };
                if[run > 0 && run_bits != 0] {
                    emit_sixel_run[r, run_bits, run];
                };
                emit_byte[r, 36];
            };
            emit_byte[r, 45];
        };
        emit[r, "\x1b\\"];
    };
}

// Sixels when placements changed (the frame already repainted the cells under
// moved ones) or everything repainted.
func encode_sixel[
    r: noescape ptr[renderer],
    np: noescape ptr[screen::buffer],
    force: bool,
    started0: bool,
] return[bool] {
    mut started = started0;
    if[!force && same_places[r, np]] {
        return started;
    };
    if[np.placements[] > 0] {
        set started = begin_frame[r, started];
    };
    mut k: i64 = 0;
    limit[k < np.placements[]][k += 1] {
        move_to[r, np.placement[k, screen::PL_X] + 1, np.placement[k, screen::PL_Y] + 1];
        emit_sixel[r, np, k];
    };
    remember[r, np];
    return started;
}
