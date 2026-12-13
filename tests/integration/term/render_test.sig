// term::screen + term::render: exact bytes for small frames, and random
// frames replayed through a small terminal emulator whose screen must match
// what was drawn.
// flags: --test -C internals
// args: -q
// expect-out: test result: ok. 18 passed; 0 failed; 0 filtered out
use[std::io::terminal];
use[std::core::strings];
use[term::screen];
use[term::render];
use[term::text];

func frame_is[rp: noescape ptr[render::renderer], want: str] {
    @unsafe {
        rp.frame[];
        test::eq_str[rp.output[], want];
    };
}

func test_first_frame[] {
    @unsafe {
        mut r = render::renderer_new[3, 1, terminal::COLOR_TRUE];
        expr rp    = addr[r];
        expr np    = rp.next[];
        np.draw_text[0, 0, "ab", screen::rgb[255, 0, 0], screen::TRANSPARENT, 0];
        frame_is[rp, "\x1b[?2026h\x1b[?25l\x1b[1;1H\x1b[38;2;255;0;0m\x1b[49mab\x1b[0m\x1b[1;3H\x1b[38;2;255;255;255m\x1b[49m \x1b[0m\x1b[?2026l"];
    };
}

// scrollback lines: no cursor moves, trailing blanks dropped, one reset per line
func test_lines[] {
    @unsafe {
        mut r = render::renderer_new[6, 3, terminal::COLOR_TRUE];
        expr rp    = addr[r];
        expr np    = rp.next[];
        np.draw_text[0, 0, "ab", screen::rgb[255, 0, 0], screen::TRANSPARENT, screen::ATTR_BOLD];
        np.draw_text[3, 0, "c", screen::default_fg[], screen::TRANSPARENT, 0];
        rp.lines[2];
        test::eq_str[rp.output[], "\x1b[38;2;255;0;0m\x1b[49m\x1b[1mab\x1b[0m\x1b[38;2;255;255;255m\x1b[49m \x1b[39m\x1b[49mc\x1b[0m\n\x1b[0m\n"];
    };
}

func test_unchanged_frame_is_empty[] {
    @unsafe {
        mut r = render::renderer_new[4, 2, terminal::COLOR_TRUE];
        expr rp    = addr[r];
        expr np    = rp.next[];
        np.draw_text[0, 0, "hi", screen::rgb[1, 2, 3], screen::rgb[9, 9, 9], 0];
        rp.frame[];
        expr np2 = rp.next[];
        np2.draw_text[0, 0, "hi", screen::rgb[1, 2, 3], screen::rgb[9, 9, 9], 0];
        frame_is[rp, ""];
    };
}

func test_one_cell_changes[] {
    @unsafe {
        mut r = render::renderer_new[4, 2, terminal::COLOR_TRUE];
        expr rp    = addr[r];
        rp.set_sync[false];
        rp.frame[];
        expr np = rp.next[];
        np.put[2, 1, 120, screen::rgb[255, 255, 255], screen::TRANSPARENT, screen::ATTR_BOLD];
        frame_is[rp, "\x1b[?25l\x1b[2;3H\x1b[38;2;255;255;255m\x1b[49m\x1b[1mx\x1b[0m\x1b[0m"];
    };
}

func test_color_levels[] {
    @unsafe {
        mut r = render::renderer_new[1, 1, terminal::COLOR_256];
        expr rp    = addr[r];
        rp.set_sync[false];
        expr np = rp.next[];
        np.put[0, 0, 65, screen::rgb[255, 128, 0], screen::indexed[17], 0];
        frame_is[rp, "\x1b[?25l\x1b[1;1H\x1b[38;5;214m\x1b[48;5;17mA\x1b[0m"];
        rp.set_level[terminal::COLOR_BASIC];
        expr np2 = rp.next[];
        np2.put[0, 0, 65, screen::rgb[255, 0, 0], screen::default_bg[], 0];
        frame_is[rp, "\x1b[?25l\x1b[1;1H\x1b[91m\x1b[49mA\x1b[0m"];
        rp.set_level[terminal::COLOR_NONE];
        expr np3 = rp.next[];
        np3.put[0, 0, 66, screen::rgb[255, 0, 0], screen::default_bg[], screen::ATTR_UNDERLINE];
        frame_is[rp, "\x1b[?25l\x1b[1;1H\x1b[4mB\x1b[0m\x1b[0m"];
    };
}

func test_wide_characters[] {
    @unsafe {
        mut b = screen::buffer_new[4, 1];
        expr bp    = addr[b];
        bp.clear[screen::TRANSPARENT];
        test::eq[bp.draw_text[0, 0, "日x", screen::rgb[255, 255, 255], screen::TRANSPARENT, 0], 3];
        test::eq[bp.cell_char[0, 0], 26085];
        test::check[screen::is_continuation[bp.cell_char[1, 0]], "continuation"];
        // overwriting the continuation clears the start
        bp.put[1, 0, 121, screen::rgb[255, 255, 255], screen::TRANSPARENT, 0];
        test::eq[bp.cell_char[0, 0], 32];
        test::eq[bp.cell_char[1, 0], 121];
        // a wide character that does not fit fills the rest of the row
        bp.put[3, 0, 26085, screen::rgb[255, 255, 255], screen::TRANSPARENT, 0];
        test::eq[bp.cell_char[3, 0], 32];
    };
}

func test_blending[] {
    @unsafe {
        mut b = screen::buffer_new[2, 1];
        expr bp    = addr[b];
        bp.clear[screen::rgb[0, 0, 0]];
        bp.draw_text[0, 0, "a", screen::rgb[255, 255, 255], screen::rgb[0, 0, 0], 0];
        // a translucent white fill keeps the glyph, tints it and the background
        bp.fill_rect[0, 0, 2, 1, screen::rgba[255, 255, 255, 128]];
        test::eq[bp.cell_char[0, 0], 97];
        test::eq[screen::red[bp.cell_bg[0, 0]], 128];
        test::eq[screen::red[bp.cell_fg[0, 0]], 255];
        // half opacity halves an opaque fill's alpha
        bp.push_opacity[128];
        bp.fill_rect[1, 0, 1, 1, screen::rgb[200, 0, 0]];
        bp.pop_opacity[];
        test::eq[screen::red[bp.cell_bg[1, 0]], 164];
    };
}

func test_scissor[] {
    @unsafe {
        mut b = screen::buffer_new[6, 1];
        expr bp    = addr[b];
        bp.clear[screen::TRANSPARENT];
        bp.push_scissor[2, 0, 2, 1];
        bp.draw_text[0, 0, "abcdef", screen::rgb[255, 255, 255], screen::rgb[0, 0, 0], 0];
        bp.pop_scissor[];
        test::eq[bp.cell_char[1, 0], 32];
        test::eq[bp.cell_char[2, 0], 99];
        test::eq[bp.cell_char[3, 0], 100];
        test::eq[bp.cell_char[4, 0], 32];
    };
}

func test_cursor[] {
    @unsafe {
        mut r = render::renderer_new[3, 3, terminal::COLOR_TRUE];
        expr rp    = addr[r];
        rp.set_sync[false];
        rp.frame[];
        rp.set_cursor[true, 1, 2, render::CURSOR_LINE, false];
        frame_is[rp, "\x1b[?25l\x1b[6 q\x1b[3;2H\x1b[?25h"];
        // nothing changed: nothing written
        frame_is[rp, ""];
        rp.set_cursor[false, 0, 0, render::CURSOR_LINE, false];
        frame_is[rp, "\x1b[?25l"];
    };
}

func test_hyperlinks[] {
    @unsafe {
        mut r = render::renderer_new[4, 1, terminal::COLOR_NONE];
        expr rp    = addr[r];
        rp.set_sync[false];
        rp.frame[];
        expr id = screen::link["https://example.com"];
        test::eq[screen::link["https://example.com"], id];
        expr np = rp.next[];
        np.draw_text[1, 0, "ab", screen::rgb[1, 1, 1], screen::TRANSPARENT, screen::with_link[0, id]];
        frame_is[rp, "\x1b[?25l\x1b]8;id=1;https://example.com\x1b\\\x1b[1;2Hab\x1b[0m\x1b]8;;\x1b\\\x1b[0m"];
    };
}

// ---- a small terminal emulator ----------------------------------------------------------------------------

const EW: i64 = 23;
const EH: i64 = 7;

mut ECH: array[i64, 161];
mut EAT: array[i64, 161];

func emu_reset[] {
    mut i: i64 = 0;
    limit[i < EW * EH][i += 1] {
        set ECH[i] = 32;
        set EAT[i] = 0;
    };
}

// a char of width cw at (x, y), the way terminals keep wide characters whole
func emu_put[x: i64, y: i64, cp: i64, cw: i64, at: i64] {
    if[x >= EW] {
        return;
    };
    expr i = y * EW + x;
    if[ECH[i] == 0 - 1 && x > 0] {
        set ECH[i - 1] = 32;
    };
    if[x + 1 < EW && ECH[i + 1] == 0 - 1 && cw == 1] {
        set ECH[i + 1] = 32;
    };
    set ECH[i] = cp;
    set EAT[i] = at;
    if[cw == 2 && x + 1 < EW] {
        if[x + 2 < EW && ECH[i + 2] == 0 - 1] {
            set ECH[i + 2] = 32;
        };
        set ECH[i + 1] = 0 - 1;
        set EAT[i + 1] = at;
    };
}

func emu_feed[s: str] {
    expr n          = s.len as i64;
    mut i: i64 = 0;
    mut x: i64 = 0;
    mut y: i64 = 0;
    mut at: i64 = 0;
    limit[i < n] {
        if[s[i] == 27] {
            // CSI: parameters up to the final byte
            mut j = i + 2;
            limit[j < n && !((s[j] as i64) >= 64 && (s[j] as i64) <= 126)][j += 1] {
            };
            expr final = s[j] as i64;
            expr params = s[((i + 2) as u64) until (j as u64)];
            if[final == 72] {
                mut row: i64 = 0;
                mut col: i64 = 0;
                mut k: i64   = 0;
                limit[k < (params.len as i64) && params[k] != 59][k += 1] {
                    set row = row * 10 + (params[k] as i64) - 48;
                };
                set k += 1;
                limit[k < (params.len as i64)][k += 1] {
                    set col = col * 10 + (params[k] as i64) - 48;
                };
                set x = col - 1;
                set y = row - 1;
            } elif[final == 109] {
                // SGR: one parameter group per sequence here; 0 resets, 1-9 attributes
                mut v: i64 = 0;
                mut k: i64 = 0;
                limit[k < (params.len as i64) && params[k] != 59][k += 1] {
                    set v = v * 10 + (params[k] as i64) - 48;
                };
                if[v == 0] {
                    set at = 0;
                } elif[v >= 1 && v <= 9] {
                    expr bits: array[i64, 10] = [0, 1, 2, 4, 8, 16, 0, 32, 64, 128];
                    set at = at | bits[v];
                };
            };
            set i = j + 1;
            continue;
        };
        expr cp = text::code_point_at[s, i];
        expr cw = text::char_width[cp];
        emu_put[x, y, cp, cw, at];
        set x += cw;
        set i += text::utf8_len[s[i] as i64];
    };
}

mut SEED: i64 = 12345;

func rnd[n: i64] return[i64] {
    set SEED = (SEED * 1103515245 + 12345) % 2147483648;
    return (SEED / 65536) % n;
}

expr WORDS: array[str, 8] = ["hello", "日本語", "a中b", "  ", "Σigma", "x", "全角ﾃｽﾄ", "🦄!"];

func draw_random[np: noescape ptr[screen::buffer]] {
    @unsafe {
        mut k: i64 = 0;
        expr ops        = 1 + rnd[6];
        limit[k < ops][k += 1] {
            expr what = rnd[5];
            expr fg   = screen::rgb[rnd[256], rnd[256], rnd[256]];
            expr bg   = screen::rgba[rnd[256], rnd[256], rnd[256], rnd[3] * 127];
            expr at   = rnd[256];
            if[what <= 1] {
                np.draw_text[rnd[EW + 2] - 2, rnd[EH], WORDS[rnd[8]], fg, bg, at];
            } elif[what == 2] {
                np.fill_rect[rnd[EW] - 2, rnd[EH] - 1, rnd[9], rnd[4], bg];
            } elif[what == 3] {
                np.draw_box[rnd[EW] - 2, rnd[EH] - 1, 2 + rnd[10], 2 + rnd[5], rnd[5], fg, bg, rnd[2] == 0, "t日"];
            } else {
                np.push_scissor[rnd[EW], rnd[EH], rnd[10], rnd[4]];
                np.draw_text[rnd[EW], rnd[EH], WORDS[rnd[8]], fg, bg, at];
                np.pop_scissor[];
            };
        };
    };
}

func replay[level: i64] {
    @unsafe {
        mut r = render::renderer_new[EW, EH, level];
        expr rp    = addr[r];
        emu_reset[];
        mut f: i64 = 0;
        limit[f < 120][f += 1] {
            expr np = rp.next[];
            // keep some frames identical to the last, so rows go unchanged
            if[rnd[4] != 0] {
                draw_random[np];
            } else {
                expr cp = rp.current[];
                np.draw_buffer[0, 0, cp];
            };
            // what was drawn, before the frame clears `next`
            mut want: array[i64, 161];
            mut wat: array[i64, 161] ;
            mut i: i64 = 0;
            limit[i < EW * EH][i += 1] {
                expr c = np.cell_char[i % EW, i / EW];
                if[screen::is_continuation[c]] {
                    set want[i] = 0 - 1;
                } else {
                    set want[i] = c;
                };
                set wat[i] = np.cell_attr[i % EW, i / EW] & 255;
            };
            rp.frame[];
            emu_feed[rp.output[]];
            set i = 0;
            limit[i < EW * EH][i += 1] {
                if[ECH[i] != want[i] || (want[i] != 0 - 1 && EAT[i] != wat[i])] {
                    test::fail["emulated screen differs from the drawn buffer"];
                    return;
                };
            };
        };
    };
}

func test_replay_true_color[] {
    replay[terminal::COLOR_TRUE];
}

func test_replay_256[] {
    replay[terminal::COLOR_256];
}

func test_replay_basic[] {
    replay[terminal::COLOR_BASIC];
}

func test_replay_no_color[] {
    replay[terminal::COLOR_NONE];
}

func test_grapheme_cells[] {
    @unsafe {
        mut r = render::renderer_new[6, 1, terminal::COLOR_NONE];
        expr rp    = addr[r];
        rp.set_sync[false];
        rp.frame[];
        expr np = rp.next[];
        test::eq[np.draw_text[0, 0, "👨‍👩‍👧e\xcc\x81!", screen::rgb[1, 1, 1], screen::TRANSPARENT, 0], 4];
        test::check[screen::is_grapheme[np.cell_char[0, 0]], "a pooled cluster"];
        test::check[screen::is_continuation[np.cell_char[1, 0]], "its continuation"];
        // the same cluster is the same char
        test::eq[screen::grapheme["👨‍👩‍👧", 0, 18], np.cell_char[0, 0]];
        frame_is[rp, "\x1b[?25l\x1b[1;1H👨‍👩‍👧e\xcc\x81!\x1b[0m\x1b[0m"];
    };
}

func test_images[] {
    @unsafe {
        mut r = render::renderer_new[4, 2, terminal::COLOR_TRUE];
        expr rp    = addr[r];
        rp.set_sync[false];
        rp.set_images[true];
        rp.frame[];
        // 1 x 2 pixels: red over transparent, in one cell
        mut img = screen::image_new[1, 2];
        expr ip      = addr[img];
        ip.set_pixel[0, 0, screen::rgb[255, 0, 0]];
        expr np = rp.next[];
        np.draw_image[1, 0, 1, 1, ip];
        test::eq[np.cell_char[1, 0], 9600];
        rp.frame[];
        expr out = rp.output[];
        test::check[strings::contains[out, "\x1b_Ga=t,f=32,q=2,s=1,v=2,i="], "transmitted"];
        test::check[strings::contains[out, "m=0;/wAA/wAAAAA=\x1b\\"], "its pixels"];
        test::check[strings::contains[out, "\x1b[1;2H\x1b_Ga=p,q=2,C=1,i="], "placed at its cell"];
        // the same placement next frame: nothing about images
        expr np2 = rp.next[];
        np2.draw_image[1, 0, 1, 1, ip];
        rp.frame[];
        test::check[!strings::contains[rp.output[], "\x1b_G"], "unchanged placement"];
        // moved: old placements deleted, the image placed again without resending it
        expr np3 = rp.next[];
        np3.draw_image[2, 1, 1, 1, ip];
        rp.frame[];
        test::check[strings::contains[rp.output[], "\x1b_Ga=d,d=a,q=2\x1b\\"], "deleted"];
        test::check[!strings::contains[rp.output[], "a=t"], "not resent"];
        test::check[strings::contains[rp.output[], "\x1b[2;3H\x1b_Ga=p"], "placed again"];
    };
}

func test_kitty_crop_and_free[] {
    @unsafe {
        mut r = render::renderer_new[4, 2, terminal::COLOR_TRUE];
        expr rp    = addr[r];
        rp.set_sync[false];
        rp.set_images[true];
        rp.frame[];
        // 4 x 4 pixels in 2 x 2 cells at (3, 1): only the top-left cell shows
        mut img = screen::image_new[4, 4];
        expr ip      = addr[img];
        expr np      = rp.next[];
        np.draw_image[3, 1, 2, 2, ip];
        test::eq[np.placements[], 1];
        test::eq[np.placement[0, screen::PL_COLS], 1];
        test::eq[np.placement[0, screen::PL_ROWS], 1];
        rp.frame[];
        test::check[strings::contains[rp.output[], ",c=1,r=1,x=0,y=0,w=2,h=2\x1b\\"], "cropped to its visible part"];
        // gone: placements deleted and its data freed
        rp.frame[];
        test::check[strings::contains[rp.output[], "\x1b_Ga=d,d=I,q=2,i="], "freed"];
    };
}

func test_sixel[] {
    @unsafe {
        mut r = render::renderer_new[4, 2, terminal::COLOR_TRUE];
        expr rp    = addr[r];
        rp.set_sync[false];
        rp.set_sixel[2, 6];
        rp.frame[];
        // 2 x 6 pixels, all red, in one 2 x 6 pixel cell: one band, one color
        mut img = screen::image_new[2, 6];
        expr ip      = addr[img];
        mut y: i64 = 0;
        limit[y < 6][y += 1] {
            ip.set_pixel[0, y, screen::rgb[255, 0, 0]];
            ip.set_pixel[1, y, screen::rgb[255, 0, 0]];
        };
        expr np = rp.next[];
        np.draw_image[1, 0, 1, 1, ip];
        rp.frame[];
        expr out = rp.output[];
        test::check[strings::contains[out, "\x1b[1;2H\x1bP0;1;0q\"1;1;2;6#0;2;0;0;0"], "header"];
        // red is cube entry 5 * 36 = 180: six pixels high, two wide: ~~
        test::check[strings::contains[out, "#180~~$-\x1b\\"], "the band"];
        // the cell under the sixel is not written over it next frame
        expr np2 = rp.next[];
        np2.draw_image[1, 0, 1, 1, ip];
        np2.draw_text[1, 0, "x", screen::rgb[1, 1, 1], screen::rgb[0, 0, 0], 0];
        rp.frame[];
        test::check[!strings::contains[rp.output[], "x"], "cell left alone"];
    };
}
