/*
 * term/views — term's document views as elements of term::ui: streaming
 * markdown, code, diffs, rich text and tables, each sized by its style,
 * scrolled by the wheel and, while focused, by the arrow and page keys. The
 * program owns the view; call these every frame it shows.
 *
 *   mut md = markdown::markdown_new[4096];
 *   ...
 *   views::markdown[a, ui::id["answer"], addr[md], layout::style[].grow[]];
 *
 * With a FIT height (the default) a view takes all the rows it needs, to sit
 * inside a scroll_open; with a fixed or GROW height it scrolls itself.
 */

mode[functional];

use[max from std::core::order];
use[term::code as code_view];
use[term::diff as diff_view];
use[term::input];
use[term::layout];
use[term::markdown as md_view];
use[term::richtext];
use[term::screen];
use[term::texttable];
use[term::ui];

// the scroll rows asked of element i this frame: the wheel, and the keys
// while it has the focus. A HUGE step is Home or End.
const HUGE: i64 = 1000000000;

private func scrolled[a: noescape ptr[ui::app], i: i64] return[i64] {
    mut d = a.wheeled[i] * 3;
    if[a.focused[i]] {
        limit[a.key[input::KEY_UP, 0]] { set d -= 1; };
        limit[a.key[input::KEY_DOWN, 0]] { set d += 1; };
        limit[a.key[input::KEY_PAGE_UP, 0]] { set d -= max[a.rect_h[i] - 1, 1]; };
        limit[a.key[input::KEY_PAGE_DOWN, 0]] { set d += max[a.rect_h[i] - 1, 1]; };
        if[a.key[input::KEY_HOME, 0]] { set d = 0 - HUGE; };
        if[a.key[input::KEY_END, 0]] { set d = HUGE; };
    };
    return d;
}

// the offset `top` moved by d, within rows - shown
private func clamp[top: i64, d: i64, rows: i64, shown: i64] return[i64] {
    mut t    = top + d;
    mut most = rows - shown;
    if[most < 0] { set most = 0; };
    if[t > most] { set t = most; };
    if[t < 0] { set t = 0; };
    return t;
}

private func paint_markdown[state: i64, buf: i64, x: i64, y: i64, w: i64, h: i64] {
    @unsafe {
        expr v = bitcast[state, ptr[md_view::Markdown]];
        v.draw[bitcast[buf, ptr[screen::buffer]], x, y, w, h];
    };
}

private func measure_markdown[state: i64, w: i64] return[i64] {
    @unsafe {
        return bitcast[state, ptr[md_view::Markdown]].height[w];
    };
}

// a markdown document; call scroll_to or follow on it to move it yourself
func markdown[a: noescape ptr[ui::app], i: i64, v: noescape ptr[md_view::Markdown], s: layout::Style] {
    expr d = scrolled[a, i];
    if[d != 0 && a.rect_h[i] > 0] {
        v.scroll_to[clamp[v.top, d, v.height[a.rect_w[i]], a.rect_h[i]]];
    };
    @unsafe {
        a.custom[i, s, bitcast[v, i64], paint_markdown, measure_markdown];
    };
}

private func paint_code[state: i64, buf: i64, x: i64, y: i64, w: i64, h: i64] {
    @unsafe {
        expr v = bitcast[state, ptr[code_view::CodeView]];
        v.draw[bitcast[buf, ptr[screen::buffer]], x, y, w, h];
    };
}

private func measure_code[state: i64, w: i64] return[i64] {
    @unsafe {
        return bitcast[state, ptr[code_view::CodeView]].total_rows[w];
    };
}

// a code view (highlighting, gutter, diagnostics: set on the view)
func code[a: noescape ptr[ui::app], i: i64, v: noescape ptr[code_view::CodeView], s: layout::Style] {
    expr d = scrolled[a, i];
    if[d != 0] {
        v.scroll_by[d];
    };
    @unsafe {
        a.custom[i, s, bitcast[v, i64], paint_code, measure_code];
    };
}

private func paint_diff[state: i64, buf: i64, x: i64, y: i64, w: i64, h: i64] {
    @unsafe {
        expr v = bitcast[state, ptr[diff_view::DiffView]];
        v.draw[bitcast[buf, ptr[screen::buffer]], x, y, w, h];
    };
}

private func measure_diff[state: i64, w: i64] return[i64] {
    @unsafe {
        expr v = bitcast[state, ptr[diff_view::DiffView]];
        v.scroll_by[0]; // builds the rows
        if[v.mode == diff_view::VIEW_SPLIT] {
            return max[v.left.total_rows[w / 2], v.right.total_rows[w - w / 2]];
        };
        return v.left.total_rows[w];
    };
}

// a unified or split diff
func diff[a: noescape ptr[ui::app], i: i64, v: noescape ptr[diff_view::DiffView], s: layout::Style] {
    expr d = scrolled[a, i];
    if[d != 0] {
        v.scroll_by[d];
    };
    @unsafe {
        a.custom[i, s, bitcast[v, i64], paint_diff, measure_diff];
    };
}

private func paint_richtext[state: i64, buf: i64, x: i64, y: i64, w: i64, h: i64] {
    @unsafe {
        expr v = bitcast[state, ptr[richtext::RichText]];
        v.draw[
            bitcast[buf, ptr[screen::buffer]],
            x,
            y,
            w,
            h,
            screen::default_fg[],
            screen::TRANSPARENT,
            screen::indexed[238],
        ];
    };
}

private func measure_richtext[state: i64, w: i64] return[i64] {
    @unsafe {
        expr v      = bitcast[state, ptr[richtext::RichText]];
        mut scratch = screen::buffer_new[1, 1];
        return v.draw[addr[scratch], 0, 0, w, HUGE, screen::default_fg[], screen::TRANSPARENT, screen::TRANSPARENT];
    };
}

// styled spans wrapped as one paragraph flow
func rich[a: noescape ptr[ui::app], i: i64, v: noescape ptr[richtext::RichText], s: layout::Style] {
    @unsafe {
        a.custom[i, s, bitcast[v, i64], paint_richtext, measure_richtext];
    };
}

private func paint_table[state: i64, buf: i64, x: i64, y: i64, w: i64, h: i64] {
    @unsafe {
        expr v = bitcast[state, ptr[texttable::TextTable]];
        v.draw[bitcast[buf, ptr[screen::buffer]], x, y, w, h];
    };
}

private func measure_table[state: i64, w: i64] return[i64] {
    @unsafe {
        expr v = bitcast[state, ptr[texttable::TextTable]];
        v.layout[w];
        return v.height[];
    };
}

// a text table with wrapping cells
func table[a: noescape ptr[ui::app], i: i64, v: noescape ptr[texttable::TextTable], s: layout::Style] {
    @unsafe {
        a.custom[i, s, bitcast[v, i64], paint_table, measure_table];
    };
}
