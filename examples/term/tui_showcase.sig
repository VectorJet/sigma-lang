/*
 * A tour of term::ui's newer pieces: grapheme clusters, a table, a text
 * area, an animated image, hyperlinks, and live terminal facts.
 *
 *   build/sigc examples/term/tui_showcase.sig -o /tmp/showcase && /tmp/showcase
 *
 * Tab moves between widgets, Left / Right switch pages, Ctrl+C or q
 * (outside the editor) quits. Resize the window: the status bar follows.
 */
use[term::layout];
use[term::screen];
use[term::session];
use[term::text];
use[term::ui];

// strings a terminal has to get right: what each looks like, then its name
expr SAMPLES: array[
    str,
    9,
] = ["café", "e\xcc\x81", "🇯🇵🇫🇷", "👨‍👩‍👧", "👍🏽", "❤️", "한국어", "日本語", "\xe1\x84\x92\xe1\x85\xa1\xe1\x86\xab"];
expr NAMES: array[str, 9] = [
    "precomposed é",
    "e + combining acute",
    "two flags",
    "a family (ZWJ)",
    "skin tone",
    "heart + VS16",
    "Hangul",
    "CJK",
    "Hangul jamo, decomposed",
];

// numbers as text for the table and the status bar (copied by ui each frame)
mut NUM: array[u8, 256];
mut NUM_AT: i64 = 0;

func num[v: i64] return[str] {
    @unsafe {
        if[NUM_AT > 230] {
            set NUM_AT = 0;
        };
        expr start = NUM_AT;
        mut d: i64 = 1;
        limit[d * 10 <= v][d *= 10] {
        };
        limit[d > 0][d /= 10] {
            set NUM[NUM_AT] = (48 + (v / d) % 10) as u8;
            set NUM_AT += 1;
        };
        return view[bitcast[addr[NUM[start]], ptr[u8]], NUM_AT - start] as str;
    };
}

func min[a: i64, b: i64] return[i64] {
    if[a < b] {
        return a;
    };
    return b;
}

func max[a: i64, b: i64] return[i64] {
    if[a > b] {
        return a;
    };
    return b;
}

// grapheme clusters in s
func clusters[s: str] return[i64] {
    mut n: i64 = 0;
    mut i: i64 = 0;
    limit[i < (s.len as i64)][i = text::cluster_end[s, i]] {
        set n += 1;
    };
    return n;
}

// a plasma: sums of sines (integer approximations) shifted by time
func wave[v: i64] return[i64] {
    // a triangle wave in 0 .. 255 with period 256
    expr k = v & 255;
    if[k < 128] {
        return k * 2;
    };
    return (255 - k) * 2;
}

func paint_plasma[img: noescape ptr[screen::image], t: i64] {
    mut y: i64 = 0;
    limit[y < img.height][y += 1] {
        mut x: i64 = 0;
        limit[x < img.width][x += 1] {
            expr a = wave[x * 6 + t];
            expr b = wave[y * 9 - t * 2];
            expr c = wave[(x + y) * 4 + t * 3];
            expr v = (a + b + c) / 3;
            img.set_pixel[x, y, screen::rgb[wave[v + 0], wave[v + 85], wave[v + 170]]];
        };
    };
    img.changed[];
}

func main[] {
    mut app       = ui::app_new[session::MOUSE | session::PASTE | session::FOCUS];
    expr a        = addr[app];
    mut page: i64 = 0;
    mut samples   = ui::listview_new[];
    mut editor    = ui::textbox_new[8192];
    addr[editor].insert["Type here: emoji 👍🏽, flags 🇯🇵, accents é.\nArrows move by cluster, not by byte."];
    mut plasma          = screen::image_new[64, 32];
    mut animate         = true;
    mut zoom: i64       = 2; // the image is 16 x 4 cells times this
    mut img_scroll: i64 = 0;
    mut cells: array[str, 36];
    expr pages: array[str, 4]   = ["Text", "Editor", "Image", "Links"];
    expr headers: array[str, 4] = ["Sample", "Bytes", "Clusters", "Columns"];
    expr accent                 = screen::indexed[6];
    expr muted                  = screen::indexed[8];

    // 80 ms frames keep the plasma moving
    limit[a.frame[80]] {
        set NUM_AT = 0;
        expr sp    = a.session[];
        a.open[0, layout::style[].column[].grow[]];

        // title and pages
        a.open[0, layout::style[].row[].grow_x[1].pad_x[1].gap[2]];
        a.label["term::ui showcase", layout::style[].bold[].fg[accent]];
        a.tabs[ui::id["pages"], pages[0 until 4], addr[page]];
        a.close[];

        a.open[0, layout::style[].column[].grow[].pad_x[1].border[screen::BORDER_ROUNDED, muted]];
        a.title[pages[page]];
        if[page == 0] {
            a.label[
                "Each row is one string; the columns show what a byte count gets wrong.",
                layout::style[].wrap[].grow_x[1].dim[],
            ];
            mut i: i64 = 0;
            limit[i < 9][i += 1] {
                set cells[i * 4]     = SAMPLES[i];
                set cells[i * 4 + 1] = num[SAMPLES[i].len as i64];
                set cells[i * 4 + 2] = num[clusters[SAMPLES[i]]];
                set cells[i * 4 + 3] = num[text::width[SAMPLES[i]]];
            };
            a.table[ui::id["samples"], headers[0 until 4], cells[0 until 36], addr[samples], 0];
            a.label[NAMES[addr[samples].selected], layout::style[].italic[].fg[accent]];
        } elif[page == 1] {
            a.textarea[ui::id["editor"], addr[editor], 0];
            expr t = addr[editor].text[];
            a.open[0, layout::style[].row[].gap[2]];
            a.label[num[t.len as i64], layout::style[].bold[]];
            a.label["bytes", layout::style[].dim[]];
            a.label[num[clusters[t]], layout::style[].bold[]];
            a.label["clusters", layout::style[].dim[]];
            a.close[];
        } elif[page == 2] {
            if[animate] {
                paint_plasma[addr[plasma], a.millis[] / 20];
            };
            // controls: zoom, animation
            a.open[0, layout::style[].row[].gap[2]];
            if[a.button[ui::id["smaller"], "Smaller"]] {
                set zoom = max[zoom - 1, 1];
            };
            if[a.button[ui::id["bigger"], "Bigger"]] {
                set zoom = min[zoom + 1, 6];
            };
            // key takes one press a call: every press this frame counts
            limit[a.key[45, 0]] {
                set zoom = max[zoom - 1, 1];
            };
            limit[a.key[43, 0] || a.key[61, 0]] {
                set zoom = min[zoom + 1, 6];
            };
            a.checkbox[ui::id["animate"], "Animate", addr[animate]];
            a.close[];
            a.open[0, layout::style[].row[].gap[1]];
            a.label[num[16 * zoom], layout::style[].bold[]];
            a.label["x", layout::style[].dim[]];
            a.label[num[4 * zoom], layout::style[].bold[]];
            a.label["cells", layout::style[].dim[]];
            if[sp.cell_width[] > 0] {
                a.label["· a cell is", layout::style[].dim[]];
                a.label[num[sp.cell_width[]], layout::style[].bold[]];
                a.label["x", layout::style[].dim[]];
                a.label[num[sp.cell_height[]], layout::style[].bold[]];
                a.label["px", layout::style[].dim[]];
            };
            a.close[];
            // the image scrolls: bigger than its box, the part that shows is
            // cropped (and still a real image where the terminal has them)
            a.scroll_open[
                ui::id["imgbox"],
                addr[img_scroll],
                layout::style[].column[].grow[].align[layout::CENTER, layout::START],
            ];
            a.image[addr[plasma], 16 * zoom, 4 * zoom];
            a.close[];
            if[sp.has_images[]] {
                a.label[
                    "Real pixels: this terminal speaks the Kitty graphics protocol.",
                    layout::style[].dim[],
                ];
            } elif[sp.has_sixel[]] {
                a.label["Real pixels: this terminal draws sixels.", layout::style[].dim[]];
            } else {
                a.label[
                    "Half blocks: two pixels a cell, for terminals without image support.",
                    layout::style[].dim[],
                ];
            };
        } else {
            a.label["Hyperlinks (OSC 8): click them in a terminal that supports it.", layout::style[].dim[]];
            a.open[0, layout::style[].column[].gap[1].pad_y[1]];
            a.link["Unicode grapheme clusters (UAX #29)", "https://www.unicode.org/reports/tr29/"];
            a.link["The Kitty graphics protocol", "https://sw.kovidgoyal.net/kitty/graphics-protocol/"];
            a.link[
                "Hyperlinks in terminal emulators",
                "https://gist.github.com/egmontkob/eb114294efbcd5adb1944c9f3cb5feda",
            ];
            a.link["opentui, which term ports the core of", "https://github.com/sst/opentui"];
            a.close[];
        };
        a.close[];

        // status: what the terminal is and supports
        a.open[0, layout::style[].row[].grow_x[1].pad_x[1].gap[1].bg[screen::indexed[236]]];
        a.label[num[a.width[]], layout::style[].bold[]];
        a.label["x", layout::style[].dim[]];
        a.label[num[a.height[]], layout::style[].bold[]];
        a.spacer[];
        if[sp.has_sync[]] {
            a.label["sync ✔", layout::style[].fg[accent]];
        } else {
            a.label["sync ✘", layout::style[].dim[]];
        };
        if[sp.has_images[]] {
            a.label["images ✔ kitty", layout::style[].fg[accent]];
        } elif[sp.has_sixel[]] {
            a.label["images ✔ sixel", layout::style[].fg[accent]];
        } else {
            a.label["images ✘", layout::style[].dim[]];
        };
        a.label["Tab · ←/→ · q quits", layout::style[].dim[]];
        a.close[];
        a.close[];

        if[page != 1 && a.key[113, 0]] {
            a.quit[];
        };
    };
    a.finish[];
}
