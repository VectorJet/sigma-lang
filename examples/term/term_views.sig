/*
 * term's document views: streaming Markdown, a code view with diagnostics,
 * a diff (unified / split), a text table, all moved by term::anim.
 *
 *   build/sigc examples/term/term_views.sig -o /tmp/views && /tmp/views
 *
 * Tab / Shift+Tab switch pages (the page slides in), s toggles the diff's
 * split view, Up / Down scroll, q or Ctrl+C quits.
 */
use[std::time::clock];
use[term::anim];
use[term::code];
use[term::diff];
use[term::gutter];
use[term::highlight];
use[term::input];
use[term::markdown];
use[term::render];
use[term::screen];
use[term::session];
use[term::text];
use[term::texttable];

expr DOC: str = "# term views\n\nThis page **streams** in, a few bytes a frame, as an answer from a model would. Unfinished `code spans and *emphasis draw as if closed.\n\n## Lists\n\n- [x] Markdown with streaming\n- [x] code view, gutter, diagnostics\n- [ ] something else\n  1. nested\n  2. ordered\n\n> Block quotes wrap\n> and keep their bar.\n\n| module | what | lines |\n|:--|:--|--:|\n| anim | timelines | 600 |\n| markdown | documents | 1100 |\n\n```sig\nfunc main[] return[i64] {\n    return 0; // done\n}\n```\n\nSee [the README](https://example.com/term).\n";

expr SRC: str = "/* a code view */\nuse[term::screen];\n\nfunc area[w: i64, h: i64] return[i64] {\n\treturn w * hh;\n}\n\nfunc main[] return[i64] {\n    expr s = \"text\\n\";\n    return area[3, 4];\n}\n";

expr PATCH: str = "diff --git a/area.sig b/area.sig\n--- a/area.sig\n+++ b/area.sig\n@@ -1,6 +1,7 @@\n use[term::screen];\n \n-func area[w: i64, h: i64] return[i64] {\n-\treturn w * hh;\n+// the cells a w x h box covers\n+func area[w: i64, h: i64] return[i64] {\n+    return w * h;\n }\n \n func main[] return[i64] {\n";

const PAGES: i64 = 4;

func draw_title[b: noescape ptr[screen::buffer], w: i64, page: i64, x: i64] {
    b.fill_rect[0, 0, w, 1, screen::indexed[236]];
    expr names: array[str, 4] = ["markdown", "code", "diff", "table"];
    mut col: i64              = 1;
    mut i: i64                = 0;
    limit[i < PAGES][i += 1] {
        mut attr = 0;
        mut fg   = screen::indexed[245];
        if[i == page] { set attr = screen::ATTR_BOLD; set fg = screen::default_fg[]; };
        b.draw_text[col, 0, names[i], fg, screen::indexed[236], attr];
        set col += text::width[names[i]] + 3;
    };
    // the underline under the current tab glides with the animation
    b.draw_text[x, 1, "\xe2\x94\x81\xe2\x94\x81\xe2\x94\x81", screen::indexed[75], screen::TRANSPARENT, 0];
}

func main[] return[i64] {
    mut sess = session::session_new[];
    expr sp  = addr[sess];
    if[!sp.enter[0]] { return 1; };
    mut rend = render::renderer_new[sp.width[], sp.height[], sp.color_level[]];
    expr rp  = addr[rend];
    rp.set_sync[sp.has_sync[]];

    mut md = markdown::markdown_new[65536];
    expr m = addr[md];
    m.set_streaming[true];

    mut cv = code::code_new[65536, 1024];
    expr c = addr[cv];
    c.set_lang[highlight::lang_sigma[]];
    c.set_text[SRC];
    c.set_cursor[4, screen::indexed[236]];
    expr gp = c.gutter_ptr[];
    gp.diagnostic[4, 12, 14, gutter::SEV_ERROR, "unknown name 'hh'"];
    gp.diagnostic[1, 0, 0, gutter::SEV_HINT, "unused import"];
    gp.sign[3, 0x25B6, screen::indexed[75]];

    mut df = diff::diff_new[65536];
    expr d = addr[df];
    d.set_lang[highlight::lang_sigma[]];
    d.set_diff[PATCH];

    mut tb = texttable::table_new[3];
    expr t = addr[tb];
    t.set_header[true, screen::ATTR_BOLD];
    t.set_borders[true, true, screen::BORDER_ROUNDED, screen::indexed[240]];
    t.set_align[2, text::ALIGN_RIGHT];
    t.row[["module", "what it draws", "tests"]];
    t.row[["texttable", "wrapping cells, fitted columns, borders and alignment", "5"]];
    t.row[["highlight", "lexer spans and a theme", "2"]];
    t.row[["gutter", "line numbers, signs, diagnostics", "1"]];
    t.row[["code", "a highlighted, wrapping code view", "2"]];
    t.row[["diff", "unified and split diffs", "3"]];
    t.row[["markdown", "documents, streamed", "5"]];
    t.row[["anim", "timelines and easing", "6"]];

    mut en     = anim::engine_new[];
    expr e     = addr[en];
    expr slide = e.channel[0.0]; // the page's x offset
    expr under = e.channel[1.0]; // the tab underline's x
    expr tl    = e.timeline[0.0, false];
    e.play[tl];

    mut page: i64   = 0;
    mut fed: i64    = 0;
    mut scroll: i64 = 0;
    mut last        = clock::nanos[];
    mut running     = true;
    limit[running] {
        expr n     = sp.poll[16];
        mut i: i64 = 0;
        limit[i < n][i += 1] {
            expr k = sp.kind[i];
            if[k == session::KIND_RESIZE] { rp.resize[sp.width[], sp.height[]]; };
            if[k != input::KIND_KEY || sp.action[i] == input::KEY_RELEASE] { continue; };
            expr code_pt = sp.code[i];
            if[code_pt == 113 || (code_pt == 99 && (sp.mods[i] & input::MOD_CTRL) != 0)] { set running = false; };
            if[code_pt == input::KEY_TAB] {
                if[(sp.mods[i] & input::MOD_SHIFT) != 0] {
                    set page = (page + PAGES - 1) % PAGES;
                } else {
                    set page = (page + 1) % PAGES;
                };
                set scroll = 0;
                e.set_value[slide, 30.0];
                e.once[tl, slide, 0.0, 250.0, anim::OUT_CUBIC];
                expr names: array[i64, 4] = [1, 12, 19, 26];
                e.once[tl, under, names[page] as f64, 300.0, anim::OUT_BACK];
            };
            if[code_pt == 115] { d.set_view[1 - d.mode]; };
            if[code_pt == input::KEY_DOWN] { set scroll += 1; };
            if[code_pt == input::KEY_UP] { set scroll = scroll - 1; if[scroll < 0] { set scroll = 0; }; };
        };
        expr now = clock::nanos[];
        e.update[((now - last) / 1000) as f64 / 1000.0];
        set last = now;
        limit[e.poll[]] {};
        // stream a few more bytes of the document
        if[fed < (DOC.len as i64)] {
            expr step = min_i[3, (DOC.len as i64) - fed];
            m.append[DOC[(fed as u64) until ((fed + step) as u64)]];
            set fed += step;
            if[fed >= (DOC.len as i64)] { m.finish[]; };
        };
        expr b = rp.next[];
        expr w = sp.width[];
        expr h = sp.height[];
        b.clear[screen::TRANSPARENT];
        draw_title[b, w, page, e.cell[under]];
        expr ox = 1 + e.cell[slide];
        expr bw = w - 2;
        expr bh = h - 3;
        if[page == 0] {
            m.scroll_to[scroll];
            m.draw[b, ox, 2, bw, bh];
        } elif[page == 1] {
            c.scroll_to[scroll];
            c.draw[b, ox, 2, bw, bh];
        } elif[page == 2] {
            d.scroll_to[scroll];
            d.draw[b, ox, 2, bw, bh];
        } else {
            t.draw[b, ox, 2, bw, bh];
        };
        if[rp.frame[] > 0] { rp.write_to[1]; };
    };
    sp.leave[];
    return 0;
}

func min_i[a: i64, b: i64] return[i64] {
    if[a < b] { return a; };
    return b;
}
