/*
 * tests/term/views_headless.sig — markdown, code, a diff, rich text and a
 * table as elements of term::ui, scrolled by wheel and keys; a custom
 * element; and a frame far past the old fixed limits. tests/harness/term.sig
 * compares what it prints with views_headless.out.
 */
use[std::io];
use[term::code];
use[term::diff];
use[term::highlight];
use[term::input];
use[term::layout];
use[term::markdown];
use[term::screen];
use[term::test_host];
use[term::texttable];
use[term::ui];
use[term::views];

// a custom element: a row of dots as wide as it is, `n` rows of them
func paint_dots[state: i64, buf: i64, x: i64, y: i64, w: i64, h: i64] {
    @unsafe {
        expr b     = bitcast[buf, ptr[screen::buffer]];
        mut r: i64 = 0;
        limit[r < h][r += 1] {
            mut k: i64 = 0;
            limit[k < w][k += 1] {
                b.cell[x + k, y + r, 46, screen::default_fg[], screen::TRANSPARENT, 0];
            };
        };
    };
}

func measure_dots[state: i64, w: i64] return[i64] {
    return state;
}

func main[] {
    mut h  = test_host::host_new[30, 12];
    expr p = addr[h];

    mut md  = markdown::markdown_new[256];
    expr m  = addr[md];
    m.set_text["# Title\n\n- one\n- two\n\nSome **bold** text that wraps to a second row.\n"];

    mut cv  = code::code_new[256, 16];
    expr c  = addr[cv];
    c.set_text["func main[] {\n    return;\n}\n"];

    p.frame[];
    expr a = p.app[];
    views::markdown[a, ui::id["md"], m, layout::style[]];
    views::code[a, ui::id["code"], c, layout::style[]];
    a.custom[0, layout::style[].width[10], 2, paint_dots, measure_dots];
    p.present[];
    io::print["--- fit\n", p.snapshot[]];

    // a fixed height: the view scrolls itself
    p.frame[];
    views::markdown[a, ui::id["md"], m, layout::style[].height[3]];
    a.label["end", layout::style[]];
    p.present[];
    io::print["--- three rows\n", p.snapshot[]];
    p.mouse[input::MOUSE_SCROLL, 1, 2, 1, 0];
    p.frame[];
    views::markdown[a, ui::id["md"], m, layout::style[].height[3]];
    a.label["end", layout::style[]];
    p.present[];
    io::print["--- wheeled\n", p.snapshot[]];
    a.set_focus[ui::id["md"]];
    p.key[input::KEY_HOME, 0];
    p.frame[];
    views::markdown[a, ui::id["md"], m, layout::style[].height[3]];
    p.present[];
    io::print["--- home\n", p.snapshot[]];

    mut dv  = diff::diff_new[512];
    expr d  = addr[dv];
    d.set_diff["--- a/x\n+++ b/x\n@@ -1,2 +1,2 @@\n one\n-two\n+three\n"];
    mut tt  = texttable::table_new[2];
    expr t  = addr[tt];
    t.row[["name", "value"]];
    t.row[["alpha", "1"]];
    p.frame[];
    views::diff[a, ui::id["diff"], d, layout::style[]];
    views::table[a, ui::id["table"], t, layout::style[]];
    p.present[];
    io::print["--- diff and table\n", p.snapshot[]];

    // more nodes, text, focusables and scroll areas than the old limits held
    mut off: array[i64, 100];
    mut frame: i64 = 0;
    limit[frame < 2][frame += 1] {
        p.frame[];
        mut i: i64 = 0;
        limit[i < 100][i += 1] {
            a.scroll_open[ui::idx["s", i], addr[off[i]], layout::style[].height[0]];
            a.close[];
        };
        set i = 0;
        limit[i < 6000][i += 1] {
            a.open[ui::idx["row", i], layout::style[].height[0]];
            a.label["forty bytes of text in every one of them", layout::style[]];
            a.close[];
        };
        a.button[ui::id["last"], "last"];
        p.present[];
    };
    io::print["--- large frame: button at row ", a.rect_y[ui::id["last"]], "\n"];
}
