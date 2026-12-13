/*
 * term/screen — a grid of terminal cells to draw into (a port of the core of
 * opentui's OptimizedBuffer, opentui/packages/native/src/buffer.zig).
 *
 * A cell is a code point, a foreground and background color, and attribute
 * bits. A wide character (two columns) is followed by a continuation cell.
 * Drawing clips to the buffer and to the innermost scissor rectangle, and
 * blends colors with alpha and the opacity stack. term::render turns the
 * difference between two buffers into terminal output.
 *
 *   mut b = screen::buffer_new[80, 24];
 *   expr bp = addr[b];
 *   bp.clear[screen::rgb[0, 0, 40]];
 *   bp.draw_text[2, 1, "hello", screen::rgb[255, 255, 255], screen::TRANSPARENT, screen::ATTR_BOLD];
 *   bp.fill_rect[0, 3, 80, 1, screen::rgba[255, 255, 255, 40]];
 *
 * Colors are opentui's packed form: r | g << 8 | b << 16 | a << 24, and in
 * bits 32-41 the intent (RGB, an indexed palette slot, or the terminal's
 * default color), which decides the escape sequence the renderer writes.
 *
 * Attribute bits 8 and up carry a hyperlink (link[url] interns a URL; a
 * blended cell takes the link of what is drawn over it, as in opentui).
 */

mode[functional];

use[max, min from std::core::order];
use[std::core::strings];
use[term::text];
use[alloc, put, release, word from term::heapbuf];

// ---- colors -----------------------------------------------------------------------------------------------

const INTENT_RGB: i64     = 0;
const INTENT_INDEXED: i64 = 1;
const INTENT_DEFAULT: i64 = 2;

const TRANSPARENT: i64 = 0; // rgba[0, 0, 0, 0]

func rgba[r: i64, g: i64, b: i64, a: i64] return[i64] {
    return (r & 255) | ((g & 255) << 8) | ((b & 255) << 16) | ((a & 255) << 24);
}

func rgb[r: i64, g: i64, b: i64] return[i64] {
    return rgba[r, g, b, 255];
}

// 0xRRGGBB, opaque
func hex[v: i64] return[i64] {
    return rgb[(v >> 16) & 255, (v >> 8) & 255, v & 255];
}

// the terminal's own foreground / background (SGR 39 / 49); the RGB is what
// blending uses
func default_fg[] return[i64] {
    return rgba[255, 255, 255, 255] | (INTENT_DEFAULT << 40);
}

func default_bg[] return[i64] {
    return rgba[0, 0, 0, 255] | (INTENT_DEFAULT << 40);
}

// the xterm palette entry i (SGR 38;5;i), with its usual RGB for blending
func indexed[i: i64] return[i64] {
    expr c = palette_rgb[i & 255];
    return rgb[(c >> 16) & 255, (c >> 8) & 255, c & 255] | ((i & 255) << 32) | (INTENT_INDEXED << 40);
}

func red[c: i64] return[i64] { return c & 255; }
func green[c: i64] return[i64] { return (c >> 8) & 255; }
func blue[c: i64] return[i64] { return (c >> 16) & 255; }
func alpha[c: i64] return[i64] { return (c >> 24) & 255; }
func intent[c: i64] return[i64] { return (c >> 40) & 3; }
func slot[c: i64] return[i64] { return (c >> 32) & 255; }

private func meta[c: i64] return[i64] {
    return c >> 32;
}

private func with_alpha[c: i64, a: i64] return[i64] {
    return (c & (0 - 1 - (255 << 24))) | ((a & 255) << 24);
}

// 0xRRGGBB of an xterm palette entry (opentui's OT_COLOR_ANSI_n, cube and ramp)
func palette_rgb[i: i64] return[i64] {
    expr ANSI16: array[i64, 16] = [
        0,
        8388608,
        32768,
        8421376,
        128,
        8388736,
        32896,
        12632256,
        8421504,
        16711680,
        65280,
        16776960,
        255,
        16711935,
        65535,
        16777215,
    ];
    if[i < 16] {
        return ANSI16[i];
    };
    if[i < 232] {
        expr k = i - 16;
        return (cube[(k / 36) % 6] << 16) | (cube[(k / 6) % 6] << 8) | cube[k % 6];
    };
    expr v = 8 + (i - 232) * 10;
    return (v << 16) | (v << 8) | v;
}

private func cube[n: i64] return[i64] {
    if[n == 0] {
        return 0;
    };
    return 55 + 40 * n;
}

private func mul_div255[a: i64, b: i64] return[i64] {
    return (a * b + 127) / 255;
}

private func round_div[n: i64, d: i64] return[i64] {
    return (n + d / 2) / d;
}

// src over dst; a transparent dst blends with the backdrop when there is one (>= 0)
func blend_colors[src: i64, dst0: i64, backdrop: i64] return[i64] {
    expr sa = alpha[src];
    if[sa == 0] {
        return dst0;
    };
    mut dst = dst0;
    if[alpha[dst0] == 0 && backdrop >= 0] {
        set dst = backdrop;
    };
    if[sa == 255] {
        return rgb[red[src], green[src], blue[src]];
    };
    expr da    = alpha[dst];
    expr inv   = 255 - sa;
    expr out_a = sa + mul_div255[da, inv];
    if[out_a == 0] {
        return TRANSPARENT;
    };
    if[da == 255] {
        return rgb[
            (red[src] * sa + red[dst] * inv + 127) / 255,
            (green[src] * sa + green[dst] * inv + 127) / 255,
            (blue[src] * sa + blue[dst] * inv + 127) / 255,
        ];
    };
    return rgba[
        round_div[
            red[src] * sa + mul_div255[red[dst] * da, inv],
            out_a,
        ],
        round_div[
            green[src] * sa + mul_div255[green[dst] * da, inv],
            out_a,
        ],
        round_div[blue[src] * sa + mul_div255[blue[dst] * da, inv], out_a],
        out_a,
    ];
}

private func apply_opacity[c: i64, opacity: i64] return[i64] {
    return with_alpha[c, mul_div255[alpha[c], opacity]];
}

// ---- cells ------------------------------------------------------------------------------------------------

// attribute bits (opentui's OT_ATTR_*)
const ATTR_BOLD: i64      = 1;
const ATTR_DIM: i64       = 2;
const ATTR_ITALIC: i64    = 4;
const ATTR_UNDERLINE: i64 = 8;
const ATTR_BLINK: i64     = 16;
const ATTR_INVERSE: i64   = 32;
const ATTR_HIDDEN: i64    = 64;
const ATTR_STRIKE: i64    = 128;
const ATTR_BASE: i64      = 255;

// bits 8 and up of the attributes: a hyperlink's id (link[url]), 0 for none
const LINK_SHIFT: i64 = 8;

func link_of[attr: i64] return[i64] {
    return attr >> LINK_SHIFT;
}

func with_link[attr: i64, id: i64] return[i64] {
    return (attr & ATTR_BASE) | (id << LINK_SHIFT);
}

// ---- grapheme clusters ------------------------------------------------------------------------------------

// Clusters of several code points, interned (the same cluster is always the
// same char, so buffers compare by value): bytes and width per id.
const GRAPHEME_MAX: i64   = 65536;
const GRAPHEME_SLOTS: i64 = 131072;

mut G_gr: i64       = 0; // GRAPHEME_MAX of offset, length, width
mut G_gr_slots: i64 = 0; // hash slots: id + 1, or 0
mut G_gr_text: i64  = 0;
mut G_gr_len: i64   = 0;
mut G_gr_cap: i64   = 0;
mut G_ngr: i64      = 0;

private func bytes_hash[a: i64, n: i64] return[i64] {
    @unsafe {
        mut h: i64 = 0 - 3750763034362895579;
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            set h = (h ^^ (deref[bitcast[a + i, rawptr], u8] as i64)) *% 1099511628211;
        };
        return h;
    };
}

private func bytes_equal[a: i64, b: i64, n: i64] return[bool] {
    @unsafe {
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            if[deref[bitcast[a + i, rawptr], u8] != deref[bitcast[b + i, rawptr], u8]] {
                return false;
            };
        };
        return true;
    };
}

// the cell char for the cluster s[i until end] (a plain code point when it is one)
func grapheme[s: str, i: i64, end: i64] return[i64] {
    @unsafe {
        if[end - i == text::utf8_len[s[i] as i64]] {
            return text::code_point_at[s, i];
        };
        if[G_gr == 0] {
            set G_gr       = alloc[GRAPHEME_MAX * 24];
            set G_gr_slots = alloc[GRAPHEME_SLOTS * 8];
            mut k: i64     = 0;
            limit[k < GRAPHEME_SLOTS][k += 1] {
                put[G_gr_slots, k, 0];
            };
            set G_gr_cap  = 1048576;
            set G_gr_text = alloc[G_gr_cap];
        };
        expr at  = bitcast[s.data, i64] + i;
        expr n   = end - i;
        mut slot = ((bytes_hash[at, n] >> 7) & (GRAPHEME_SLOTS - 1));
        limit[word[G_gr_slots, slot] != 0] {
            expr id = word[G_gr_slots, slot] - 1;
            if[word[G_gr, id * 3 + 1] == n && bytes_equal[G_gr_text + word[G_gr, id * 3], at, n]] {
                return GRAPHEME + id;
            };
            set slot = (slot + 1) & (GRAPHEME_SLOTS - 1);
        };
        if[G_ngr >= GRAPHEME_MAX || G_gr_len + n > G_gr_cap] {
            // the pool is full: the cluster's first code point stands in
            return text::code_point_at[s, i];
        };
        expr id    = G_ngr;
        mut k: i64 = 0;
        limit[k < n][k += 1] {
            set deref[bitcast[G_gr_text + G_gr_len + k, rawptr], u8] = deref[bitcast[at + k, rawptr], u8];
        };
        put[G_gr, id * 3, G_gr_len];
        put[G_gr, id * 3 + 1, n];
        put[G_gr, id * 3 + 2, text::cluster_width[s, i, end]];
        put[G_gr_slots, slot, id + 1];
        set G_gr_len += n;
        set G_ngr += 1;
        return GRAPHEME + id;
    };
}

// a grapheme char's bytes and width
func grapheme_bytes[ch: i64] return[str] {
    @unsafe {
        expr id = ch - GRAPHEME;
        return view[bitcast[G_gr_text + word[G_gr, id * 3], ptr[u8]], word[G_gr, id * 3 + 1]] as str;
    };
}

func grapheme_width[ch: i64] return[i64] {
    @unsafe {
        return word[G_gr, (ch - GRAPHEME) * 3 + 2];
    };
}

// ---- hyperlinks -------------------------------------------------------------------------------------------

// URLs, interned: the same URL is always the same id (1 and up)
const LINK_MAX: i64 = 4096;

mut G_links: i64     = 0; // LINK_MAX of offset, length
mut G_link_text: i64 = 0;
mut G_link_len: i64  = 0;
mut G_link_cap: i64  = 0;
mut G_nlinks: i64    = 0;

// the id of url (0 when the table is full); draw with attr | id << LINK_SHIFT
func link[url: str] return[i64] {
    @unsafe {
        if[G_links == 0] {
            set G_links     = alloc[LINK_MAX * 16];
            set G_link_cap  = 65536;
            set G_link_text = alloc[G_link_cap];
        };
        expr n     = url.len as i64;
        mut i: i64 = 0;
        limit[i < G_nlinks][i += 1] {
            if[strings::equal[link_url[i + 1], url]] {
                return i + 1;
            };
        };
        if[G_nlinks >= LINK_MAX || G_link_len + n > G_link_cap] {
            return 0;
        };
        set i = 0;
        limit[i < n][i += 1] {
            set deref[bitcast[G_link_text + G_link_len + i, rawptr], u8] = url[i];
        };
        put[G_links, G_nlinks * 2, G_link_len];
        put[G_links, G_nlinks * 2 + 1, n];
        set G_link_len += n;
        set G_nlinks += 1;
        return G_nlinks;
    };
}

// the URL of link id (1 and up)
func link_url[id: i64] return[str] {
    @unsafe {
        if[id < 1 || id > G_nlinks] {
            return "";
        };
        return view[
            bitcast[G_link_text + word[G_links, (id - 1) * 2], ptr[u8]],
            word[G_links, (id - 1) * 2 + 1],
        ] as str;
    };
}

const SPACE: i64 = 32;

// the char of the cell `left` columns right of a wide character's start
const CONTINUATION: i64 = 4294967296;

func is_continuation[ch: i64] return[bool] {
    return (ch >> 32) == 1;
}

// a grapheme cluster of several code points: GRAPHEME + its id in the pool
const GRAPHEME: i64 = 8589934592;

func is_grapheme[ch: i64] return[bool] {
    return (ch >> 33) == 1;
}

// columns a cell's char takes: 2 for a wide start, else 1
func char_cells[ch: i64] return[i64] {
    if[is_grapheme[ch]] {
        return max[grapheme_width[ch], 1];
    };
    if[ch >= CONTINUATION || ch < 0] {
        return 1;
    };
    if[text::char_width[ch] == 2] {
        return 2;
    };
    return 1;
}

// a cell is four words: char, fg, bg, attributes
const C_CHAR: i64  = 0;
const C_FG: i64    = 1;
const C_BG: i64    = 2;
const C_ATTR: i64  = 3;
const C_WORDS: i64 = 4;

const SCISSOR_MAX: i64 = 32;
const OPACITY_MAX: i64 = 32;

// ---- images -----------------------------------------------------------------------------------------------

const PLACE_MAX: i64 = 64;
const P_WORDS: i64   = 10;

// a placement's words
const PL_ID: i64   = 0; // the image's id
const PL_IMG: i64  = 1; // its address
const PL_X: i64    = 2; // the visible part, in cells
const PL_Y: i64    = 3;
const PL_COLS: i64 = 4;
const PL_ROWS: i64 = 5;
const PL_SX: i64   = 6; // the pixels it shows: a rectangle of the image
const PL_SY: i64   = 7;
const PL_SW: i64   = 8;
const PL_SH: i64   = 9;

mut G_image_ids: i64 = 0;

// RGBA pixels, row by row. The id names its contents for terminals that keep
// images: call changed[] after changing pixels of an image already shown.
store image {
    mut width:  i64;
    mut height: i64;
    mut px:     i64;
    mut id:     i64;

    op pixel[self: noescape ptr[image], x: i64, y: i64] return[i64] {
        @unsafe {
            expr at = self.px + (y * self.width + x) * 4;
            return (deref[
                bitcast[
                    at,
                    rawptr,
                ],
                u8,
            ] as i64) | ((deref[
                bitcast[
                    at + 1,
                    rawptr,
                ],
                u8,
            ] as i64) << 8) | ((deref[
                bitcast[at + 2, rawptr],
                u8,
            ] as i64) << 16) | ((deref[bitcast[at + 3, rawptr], u8] as i64) << 24);
        };
    }

    // set a pixel to a color (rgba[...])
    op set_pixel[self: noescape ptr[image], x: i64, y: i64, c: i64] {
        @unsafe {
            if[x < 0 || y < 0 || x >= self.width || y >= self.height] {
                return;
            };
            expr at                                = self.px + (y * self.width + x) * 4;
            set deref[bitcast[at, rawptr], u8]     = (c & 255) as u8;
            set deref[bitcast[at + 1, rawptr], u8] = ((c >> 8) & 255) as u8;
            set deref[bitcast[at + 2, rawptr], u8] = ((c >> 16) & 255) as u8;
            set deref[bitcast[at + 3, rawptr], u8] = ((c >> 24) & 255) as u8;
        };
    }

    // the pixels changed: a new id, so terminals holding the old ones get these
    op changed[self: noescape ptr[image]] {
        @unsafe {
            set G_image_ids += 1;
            set self.id = G_image_ids;
        };
    }
}

// a w x h image, all transparent
func image_new[w: i64, h: i64] return[image] {
    @unsafe {
        set G_image_ids += 1;
        expr px    = alloc[max[w * h * 4, 1]];
        mut i: i64 = 0;
        limit[i < w * h * 4][i += 1] {
            set deref[bitcast[px + i, rawptr], u8] = 0;
        };
        return image[width = w, height = h, px = px, id = G_image_ids];
    };
}

store buffer {
    mut width:     i64;
    mut height:    i64;
    mut cells:     i64; // width * height cells of C_WORDS words
    mut scissors:  i64; // SCISSOR_MAX rects of x, y, w, h
    mut nscissor:  i64;
    mut opacities: i64; // OPACITY_MAX levels, 0-255, each the product of those below
    mut nopacity:  i64;
    mut backdrop:  i64; // what a transparent destination blends with, or -1
    mut places:    i64; // PLACE_MAX image placements (P_WORDS words each)
    mut nplace:    i64;

    // ---- size and contents ----

    // every cell a space on bg with the default-white foreground
    op clear[self: noescape ptr[buffer], bg: i64] {
        @unsafe {
            set self.nplace = 0;
            expr n          = self.width * self.height;
            mut i: i64      = 0;
            limit[i < n][i += 1] {
                self.put_raw[i, SPACE, rgb[255, 255, 255], bg, 0];
            };
        };
    }

    // new size; the contents are cleared to bg
    op resize[self: noescape ptr[buffer], w: i64, h: i64, bg: i64] {
        @unsafe {
            release[self.cells];
            set self.width  = max[w, 0];
            set self.height = max[h, 0];
            set self.cells  = alloc[max[w * h, 1] * C_WORDS * 8];
            self.clear[bg];
        };
    }

    op cell_char[self: noescape ptr[buffer], x: i64, y: i64] return[i64] { return self.word_at[x, y, C_CHAR]; }
    op cell_fg[self: noescape ptr[buffer], x: i64, y: i64] return[i64] { return self.word_at[x, y, C_FG]; }
    op cell_bg[self: noescape ptr[buffer], x: i64, y: i64] return[i64] { return self.word_at[x, y, C_BG]; }
    op cell_attr[self: noescape ptr[buffer], x: i64, y: i64] return[i64] { return self.word_at[x, y, C_ATTR]; }

    op word_at[self: noescape ptr[buffer], x: i64, y: i64, f: i64] return[i64] {
        @unsafe {
            return word[self.cells, (y * self.width + x) * C_WORDS + f];
        };
    }

    // cell i as given, nothing else touched (the renderer's sync)
    op put_raw[self: noescape ptr[buffer], i: i64, ch: i64, fg: i64, bg: i64, attr: i64] {
        @unsafe {
            expr a = self.cells + i * C_WORDS * 8;
            put[a, C_CHAR, ch];
            put[a, C_FG, fg];
            put[a, C_BG, bg];
            put[a, C_ATTR, attr];
        };
    }

    // ---- scissor and opacity ----

    // clip drawing to a rectangle, intersected with the current one
    op push_scissor[self: noescape ptr[buffer], x: i64, y: i64, w: i64, h: i64] {
        @unsafe {
            if[self.nscissor >= SCISSOR_MAX] {
                return;
            };
            mut rx = x;
            mut ry = y;
            mut rw = max[w, 0];
            mut rh = max[h, 0];
            if[self.nscissor > 0] {
                expr s  = self.scissors + (self.nscissor - 1) * 32;
                expr ix = max[rx, word[s, 0]];
                expr iy = max[ry, word[s, 1]];
                expr ex = min[rx + rw, word[s, 0] + word[s, 2]];
                expr ey = min[ry + rh, word[s, 1] + word[s, 3]];
                if[ix >= ex || iy >= ey] {
                    // completely outside: a degenerate rect so nothing renders
                    set rx = 0;
                    set ry = 0;
                    set rw = 0;
                    set rh = 0;
                } else {
                    set rx = ix;
                    set ry = iy;
                    set rw = ex - ix;
                    set rh = ey - iy;
                };
            };
            expr d = self.scissors + self.nscissor * 32;
            put[d, 0, rx];
            put[d, 1, ry];
            put[d, 2, rw];
            put[d, 3, rh];
            set self.nscissor += 1;
        };
    }

    op pop_scissor[self: noescape ptr[buffer]] {
        @unsafe {
            if[self.nscissor > 0] {
                set self.nscissor -= 1;
            };
        };
    }

    // multiply the opacity of what is drawn by o (0-255) until the matching pop
    op push_opacity[self: noescape ptr[buffer], o: i64] {
        @unsafe {
            if[self.nopacity >= OPACITY_MAX] {
                return;
            };
            expr eff = mul_div255[self.opacity[], max[0, min[o, 255]]];
            put[self.opacities, self.nopacity, eff];
            set self.nopacity += 1;
        };
    }

    op pop_opacity[self: noescape ptr[buffer]] {
        @unsafe {
            if[self.nopacity > 0] {
                set self.nopacity -= 1;
            };
        };
    }

    op opacity[self: noescape ptr[buffer]] return[i64] {
        @unsafe {
            if[self.nopacity == 0] {
                return 255;
            };
            return word[self.opacities, self.nopacity - 1];
        };
    }

    // what a transparent destination blends with: a color, or -1 for none
    op set_backdrop[self: noescape ptr[buffer], c: i64] {
        @unsafe {
            set self.backdrop = c;
        };
    }

    op in_bounds[self: noescape ptr[buffer], x: i64, y: i64] return[bool] {
        @unsafe {
            if[x < 0 || y < 0 || x >= self.width || y >= self.height] {
                return false;
            };
            if[self.nscissor == 0] {
                return true;
            };
            expr s = self.scissors + (self.nscissor - 1) * 32;
            return x >= word[s, 0] && x < word[s, 0] + word[s, 2] && y >= word[s, 1] && y < word[s, 1] + word[s, 3];
        };
    }

    // ---- cells ----

    /*
     * Writes a cell, keeping wide characters whole: overwriting part of one
     * clears the rest of it, a wide character writes its continuation, and
     * one that does not fit before the right edge fills the rest of the row
     * with spaces in its colors instead.
     */
    op put[self: noescape ptr[buffer], x: i64, y: i64, ch: i64, fg: i64, bg: i64, attr: i64] {
        @unsafe {
            if[!self.in_bounds[x, y]] {
                return;
            };
            expr w    = self.width;
            expr row  = y * w;
            expr i    = row + x;
            expr prev = self.word_at[x, y, C_CHAR];
            if[prev != ch && (is_continuation[prev] || char_cells[prev] == 2)] {
                // clear the wide span being overwritten
                mut start = x;
                if[is_continuation[prev]] {
                    set start = x - (prev - CONTINUATION);
                };
                self.blank_span[row, max[start, 0], w];
            };
            if[char_cells[ch] == 2] {
                if[x + 2 > w] {
                    mut k = i;
                    limit[k < row + w][k += 1] {
                        self.put_raw[k, SPACE, fg, bg, attr];
                    };
                    return;
                };
                self.put_raw[i, ch, fg, bg, attr];
                // a wide character starting under our continuation loses its own
                expr nxt = self.word_at[x + 1, y, C_CHAR];
                if[!is_continuation[nxt] && char_cells[nxt] == 2] {
                    self.blank_span[row, x + 1, w];
                };
                self.put_raw[i + 1, CONTINUATION + 1, fg, bg, attr];
                return;
            };
            self.put_raw[i, ch, fg, bg, attr];
        };
    }

    // the wide character starting at row + start becomes spaces (colors kept)
    op blank_span[self: noescape ptr[buffer], row: i64, start: i64, w: i64] {
        @unsafe {
            mut k: i64 = 0;
            limit[k < 2 && start + k < w][k += 1] {
                expr a = self.cells + (row + start + k) * C_WORDS * 8;
                expr c = word[a, C_CHAR];
                if[k == 0 || c == CONTINUATION + k] {
                    put[a, C_CHAR, SPACE];
                    put[a, C_ATTR, 0];
                };
            };
        };
    }

    // overlay over dest (opentui's blendCells): a transparent space keeps the
    // glyph below, tinted by the overlay's background
    op set_blended[self: noescape ptr[buffer], x: i64, y: i64, ch: i64, fg0: i64, bg0: i64, attr: i64] {
        @unsafe {
            if[!self.in_bounds[x, y]] {
                return;
            };
            expr opacity = self.opacity[];
            if[opacity == 0 || (alpha[fg0] == 0 && alpha[bg0] == 0)] {
                return;
            };
            if[opacity == 255 && alpha[fg0] == 255 && alpha[bg0] == 255] {
                self.put[x, y, ch, fg0, bg0, attr];
                return;
            };
            expr fg       = apply_opacity[fg0, opacity];
            expr bg       = apply_opacity[bg0, opacity];
            expr dch      = self.word_at[x, y, C_CHAR];
            expr dfg      = self.word_at[x, y, C_FG];
            expr dbg      = self.word_at[x, y, C_BG];
            expr dattr    = self.word_at[x, y, C_ATTR];
            expr bd       = self.backdrop;
            expr bg_alpha = alpha[bg] < 255;
            expr fg_alpha = alpha[fg] < 255;
            if[!bg_alpha && !fg_alpha] {
                self.put[x, y, ch, fg, bg, attr];
                return;
            };
            mut out_bg = bg;
            if[bg_alpha] {
                set out_bg = blend_colors[bg, dbg, bd];
            };
            expr keep = ch == SPACE && dch != 0 && dch != SPACE && !is_continuation[dch] && char_cells[dch] == 1;
            if[keep] {
                self.put[x, y, dch, blend_colors[bg, dfg, bd], out_bg, with_link[dattr, link_of[attr]]];
                return;
            };
            mut out_fg = fg;
            if[fg_alpha] {
                set out_fg = blend_colors[fg, out_bg, bd];
            };
            self.put[x, y, ch, out_fg, out_bg, attr];
        };
    }

    // ---- drawing ----

    // a w x h rectangle of spaces on bg (blended when bg or the opacity is translucent)
    op fill_rect[self: noescape ptr[buffer], x: i64, y: i64, w: i64, h: i64, bg: i64] {
        @unsafe {
            if[alpha[bg] == 0 || self.opacity[] == 0] {
                return;
            };
            expr x0 = max[x, 0];
            expr y0 = max[y, 0];
            expr x1 = min[x + w, self.width];
            expr y1 = min[y + h, self.height];
            mut yy  = y0;
            limit[yy < y1][yy += 1] {
                mut xx = x0;
                limit[xx < x1][xx += 1] {
                    self.set_blended[xx, yy, SPACE, rgb[255, 255, 255], bg, 0];
                };
            };
        };
    }

    /*
     * One row of UTF-8 text from column x, a grapheme cluster per cell (two
     * for a wide one); how many columns it took. A tab is two spaces;
     * control characters and clusters of no width are skipped.
     * A transparent bg keeps the background below.
     */
    op draw_text[self: noescape ptr[buffer], x: i64, y: i64, s: str, fg: i64, bg: i64, attr: i64] return[i64] {
        @unsafe {
            mut col    = x;
            mut i: i64 = 0;
            expr n     = s.len as i64;
            limit[i < n] {
                expr end = text::cluster_end[s, i];
                expr cp  = text::code_point_at[s, i];
                if[cp == 9] {
                    self.cell[col, y, SPACE, fg, bg, attr];
                    self.cell[col + 1, y, SPACE, fg, bg, attr];
                    set col += 2;
                    set i = end;
                    continue;
                };
                expr cw = text::cluster_width[s, i, end];
                if[cw == 0] {
                    set i = end;
                    continue;
                };
                self.cell[col, y, grapheme[s, i, end], fg, bg, attr];
                set col += cw;
                set i = end;
            };
            return col - x;
        };
    }

    // one glyph: blended unless both colors are opaque at full opacity
    op cell[self: noescape ptr[buffer], x: i64, y: i64, ch: i64, fg: i64, bg: i64, attr: i64] {
        if[self.opacity[] == 255 && alpha[fg] == 255 && alpha[bg] == 255] {
            self.put[x, y, ch, fg, bg, attr];
        } else {
            self.set_blended[x, y, ch, fg, bg, attr];
        };
    }

    // a border of box-drawing characters (BORDER_*) around a w x h rectangle,
    // filled with bg when fill, and title on the top edge (from column 2,
    // with a space either side) if not ""
    op draw_box[
        self: noescape ptr[buffer],
        x: i64,
        y: i64,
        w: i64,
        h: i64,
        border: i64,
        fg: i64,
        bg: i64,
        fill: bool,
        title: str,
    ] {
        @unsafe {
            if[w < 2 || h < 2] {
                return;
            };
            if[fill] {
                self.fill_rect[x + 1, y + 1, w - 2, h - 2, bg];
            };
            expr g     = border * 6;
            mut k: i64 = 1;
            limit[k < w - 1][k += 1] {
                self.cell[x + k, y, BOX[g + 4], fg, bg, 0];
                self.cell[x + k, y + h - 1, BOX[g + 4], fg, bg, 0];
            };
            set k = 1;
            limit[k < h - 1][k += 1] {
                self.cell[x, y + k, BOX[g + 5], fg, bg, 0];
                self.cell[x + w - 1, y + k, BOX[g + 5], fg, bg, 0];
            };
            self.cell[x, y, BOX[g], fg, bg, 0];
            self.cell[x + w - 1, y, BOX[g + 1], fg, bg, 0];
            self.cell[x, y + h - 1, BOX[g + 2], fg, bg, 0];
            self.cell[x + w - 1, y + h - 1, BOX[g + 3], fg, bg, 0];
            if[title.len > 0 && w > 4] {
                // the title replaces the border under it, spaces included,
                // keeping each cell's background
                self.push_scissor[x + 1, y, w - 2, 1];
                // a space either side keeps the title off the border
                if[self.in_bounds[x + 2, y]] {
                    self.put[x + 2, y, SPACE, fg, self.cell_bg[x + 2, y], 0];
                };
                mut col    = x + 3;
                mut i: i64 = 0;
                limit[i < (title.len as i64)] {
                    expr cp = text::code_point_at[title, i];
                    set i += text::utf8_len[title[i] as i64];
                    expr cw = text::char_width[cp];
                    if[cw > 0 && self.in_bounds[col, y]] {
                        self.put[col, y, cp, fg, self.cell_bg[col, y], 0];
                    };
                    set col += cw;
                };
                if[self.in_bounds[col, y]] {
                    self.put[col, y, SPACE, fg, self.cell_bg[col, y], 0];
                };
                self.pop_scissor[];
            };
        };
    }

    /*
     * An image in the cols x rows cells at (x, y): drawn as half blocks (two
     * pixels a cell, ▀ with the top as foreground and the bottom as
     * background; a transparent pixel keeps what is below), and recorded as
     * a placement for terminals that show real images (term::render).
     */
    op draw_image[self: noescape ptr[buffer], x: i64, y: i64, cols: i64, rows: i64, img: noescape ptr[image]] {
        @unsafe {
            expr iw = img.width;
            expr ih = img.height;
            if[cols <= 0 || rows <= 0 || iw <= 0 || ih <= 0] {
                return;
            };
            mut cy: i64 = 0;
            limit[cy < rows][cy += 1] {
                mut cx: i64 = 0;
                limit[cx < cols][cx += 1] {
                    expr px  = cx * iw / cols;
                    expr top = img.pixel[px, (2 * cy) * ih / (2 * rows)];
                    expr bot = img.pixel[px, (2 * cy + 1) * ih / (2 * rows)];
                    expr tx  = x + cx;
                    expr ty  = y + cy;
                    if[!self.in_bounds[tx, ty]] {
                        continue;
                    };
                    expr t_on = alpha[top] >= 128;
                    expr b_on = alpha[bot] >= 128;
                    if[t_on && b_on] {
                        self.put[tx, ty, 9600, with_alpha[top, 255], with_alpha[bot, 255], 0];
                    } elif[t_on] {
                        self.put[tx, ty, 9600, with_alpha[top, 255], self.cell_bg[tx, ty], 0];
                    } elif[b_on] {
                        self.put[tx, ty, 9604, with_alpha[bot, 255], self.cell_bg[tx, ty], 0];
                    };
                };
            };
            // the placement: the part inside the buffer and the scissor, and the
            // image pixels that part shows
            mut x0 = max[x, 0];
            mut y0 = max[y, 0];
            mut x1 = min[x + cols, self.width];
            mut y1 = min[y + rows, self.height];
            if[self.nscissor > 0] {
                expr sc = self.scissors + (self.nscissor - 1) * 32;
                set x0  = max[x0, word[sc, 0]];
                set y0  = max[y0, word[sc, 1]];
                set x1  = min[x1, word[sc, 0] + word[sc, 2]];
                set y1  = min[y1, word[sc, 1] + word[sc, 3]];
            };
            if[self.nplace < PLACE_MAX && x0 < x1 && y0 < y1] {
                expr p = self.places + self.nplace * P_WORDS * 8;
                put[p, PL_ID, img.id];
                put[p, PL_IMG, bitcast[img, i64]];
                put[p, PL_X, x0];
                put[p, PL_Y, y0];
                put[p, PL_COLS, x1 - x0];
                put[p, PL_ROWS, y1 - y0];
                expr sx = (x0 - x) * iw / cols;
                expr sy = (y0 - y) * ih / rows;
                put[p, PL_SX, sx];
                put[p, PL_SY, sy];
                put[p, PL_SW, max[(x1 - x) * iw / cols - sx, 1]];
                put[p, PL_SH, max[(y1 - y) * ih / rows - sy, 1]];
                set self.nplace += 1;
            };
        };
    }

    // placement k's word f (PL_*)
    op placement[self: noescape ptr[buffer], k: i64, f: i64] return[i64] {
        @unsafe {
            return word[self.places, k * P_WORDS + f];
        };
    }

    op placements[self: noescape ptr[buffer]] return[i64] {
        @unsafe {
            return self.nplace;
        };
    }

    // src's cells over this buffer at (x, y), blended; continuation cells come with their start
    op draw_buffer[self: noescape ptr[buffer], x: i64, y: i64, src: noescape ptr[buffer]] {
        @unsafe {
            mut sy: i64 = 0;
            limit[sy < src.height][sy += 1] {
                mut sx: i64 = 0;
                limit[sx < src.width][sx += 1] {
                    expr ch = src.cell_char[sx, sy];
                    if[!is_continuation[ch]] {
                        self.set_blended[
                            x + sx,
                            y + sy,
                            ch,
                            src.cell_fg[sx, sy],
                            src.cell_bg[sx, sy],
                            src.cell_attr[sx, sy],
                        ];
                    };
                };
            };
        };
    }
}

func buffer_new[w: i64, h: i64] return[buffer] {
    mut b = buffer[
        width = 0,
        height = 0,
        cells = 0,
        scissors = alloc[SCISSOR_MAX * 32],
        nscissor = 0,
        opacities = alloc[OPACITY_MAX * 8],
        nopacity = 0,
        backdrop = 0 - 1,
        places = alloc[PLACE_MAX * P_WORDS * 8],
        nplace = 0,
    ];
    expr bp = addr[b];
    bp.resize[w, h, TRANSPARENT];
    return b;
}

// border styles for draw_box: corners (top-left, top-right, bottom-left,
// bottom-right), then horizontal and vertical
const BORDER_SINGLE: i64  = 0;
const BORDER_ROUNDED: i64 = 1;
const BORDER_DOUBLE: i64  = 2;
const BORDER_HEAVY: i64   = 3;
const BORDER_ASCII: i64   = 4;

expr BOX: array[i64, 30] = [
    9484,
    9488,
    9492,
    9496,
    9472,
    9474, // ┌ ┐ └ ┘ ─ │
    9581,
    9582,
    9584,
    9583,
    9472,
    9474, // ╭ ╮ ╰ ╯ ─ │
    9556,
    9559,
    9562,
    9565,
    9552,
    9553, // ╔ ╗ ╚ ╝ ═ ║
    9487,
    9491,
    9495,
    9499,
    9473,
    9475, // ┏ ┓ ┗ ┛ ━ ┃
    43,
    43,
    43,
    43,
    45,
    124, // + + + + - |
];
