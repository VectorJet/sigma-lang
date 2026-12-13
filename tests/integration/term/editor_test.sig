// term::editor: grapheme editing, selections, snapshots, and viewport drawing.
// flags: --test -C internals
// args: -q
use[term::editor];
use[term::screen];
use[term::text];

func test_edit_buffer[] {
    mut doc = editor::buffer_new[256, 8];
    expr d = addr[doc];
    d.insert["a👍🏽b\n日本語"];
    test::eq[d.cursor, 20];
    d.set_cursor[10, false];
    d.move_left[false];
    test::eq[d.cursor, 9];
    d.move_left[true];
    test::check[d.has_selection[], "shift-left selects one grapheme"];
    test::eq_str[d.selected_text[], "👍🏽"];
    d.insert["B"];
    test::eq_str[d.text[], "aBb\n日本語"];
    test::check[d.undo[], "undo exists"];
    test::eq_str[d.text[], "a👍🏽b\n日本語"];
    test::check[d.redo[], "redo exists"];
    test::eq_str[d.text[], "aBb\n日本語"];
    d.set_cursor[20, false];
    d.select_all[];
    d.insert["one\ntwo"];
    test::eq_str[d.text[], "one\ntwo"];
    test::check[d.undo[], "replace-all undo exists"];
    test::eq_str[d.text[], "aBb\n日本語"];
    d.set_cursor[d.length, false];
    test::eq[d.line_column[d.cursor], 6];
    d.move_vertical[-1, false];
    test::eq[d.line_column[d.cursor], 3];

}

func test_editor_view[] {
    mut doc = editor::buffer_new[256, 8];
    expr d = addr[doc];
    d.insert["alpha\nbeta"];
    d.move_end[false];
    mut view = editor::view_new[20, 4];
    mut b = screen::buffer_new[24, 5];
    expr bp = addr[b];
    expr vp = addr[view];
    expr pos = vp.draw[d, bp, 1, 0, screen::default_fg[], screen::TRANSPARENT, screen::indexed[4]];
    test::check[pos >= 0, "cursor is inside the editor viewport"];
}

func test_external_offsets_and_tabs[] {
    mut doc = editor::buffer_new[128, 8];
    expr d = addr[doc];
    d.insert["A👍🏽B"];
    d.set_cursor[2, false];
    test::eq[d.cursor, 1];
    d.replace[2, 1, "X"];
    test::eq_str[d.text[], "AXB"];

    mut tabdoc = editor::buffer_new[128, 8];
    expr td = addr[tabdoc];
    td.insert["a\tb"];
    mut view = editor::view_new[12, 2];
    expr vp = addr[view];
    set vp.tab_width = 4;
    mut buf = screen::buffer_new[12, 2];
    expr bp = addr[buf];
    vp.draw[td, bp, 0, 0, screen::default_fg[], screen::TRANSPARENT, screen::indexed[4]];
    test::eq[bp.cell_char[0, 0], 97];
    test::eq[bp.cell_char[1, 0], 32];
    test::eq[bp.cell_char[2, 0], 32];
    test::eq[bp.cell_char[3, 0], 32];
    test::eq[bp.cell_char[4, 0], 98];
}

func test_history_capacity_and_grapheme_merge[] {
    mut doc = editor::buffer_new[64, 2];
    expr d = addr[doc];
    d.insert["a"];
    d.insert["b"];
    d.insert["c"];
    test::check[d.undo[], "newest undo retained"];
    test::eq_str[d.text[], "ab"];
    test::check[d.undo[], "second undo retained"];
    test::eq_str[d.text[], "a"];
    test::check[!d.undo[], "history remains bounded"];

    mut merge = editor::buffer_new[64, 8];
    expr m = addr[merge];
    m.insert["eX"];
    m.set_cursor[1, false];
    m.insert["\xcc\x81"];
    test::eq_str[m.text[], "e\xcc\x81X"];
    test::eq[m.cursor, 3];

    mut short = editor::buffer_new[3, 2];
    expr q = addr[short];
    test::eq["👍".len as i64, 4];
    test::eq[text::cluster_end["👍", 0], 4];
    q.insert["👍"];
    test::eq[q.length, 0];
}

// fx's composer boundaries and the one-slot kill buffer
func test_words_paragraphs_kill[] {
    mut doc = editor::buffer_new[256, 8];
    expr d  = addr[doc];
    d.insert["foo_bar, baz.qux  é1"];
    test::eq[d.word_start[d.length], 18];
    test::eq[d.word_start[18], 13];
    test::eq[d.word_start[13], 9];
    test::eq[d.word_start[9], 0];
    test::eq[d.word_end[0], 7];
    test::eq[d.word_end[7], 12];
    test::eq[d.word_delete_end[0], 9];
    test::eq[d.token_start[d.length], 18];
    test::eq[d.token_start[16], 9];

    d.set_cursor[9, false];
    test::check[d.kill[d.cursor, d.length], "kill to the end"];
    test::eq_str[d.text[], "foo_bar, "];
    test::eq_str[d.killed[], "baz.qux  é1"];
    d.set_cursor[0, false];
    test::check[d.yank[], "yank"];
    test::eq_str[d.text[], "baz.qux  é1foo_bar, "];
    test::check[d.undo[], "yank undoes"];
    test::eq_str[d.text[], "foo_bar, "];
    test::check[!d.kill[3, 3], "an empty kill is refused"];

    mut p = editor::buffer_new[256, 8];
    expr q = addr[p];
    q.insert["one\ntwo\n\n  \nthree\nfour\n\nfive"];
    test::eq[q.paragraph_down[0], 12];
    test::eq[q.paragraph_down[12], 24];
    test::eq[q.paragraph_down[24], q.length];
    test::eq[q.paragraph_up[q.length], 24];
    test::eq[q.paragraph_up[24], 12];
    test::eq[q.paragraph_up[14], 12];
    test::eq[q.paragraph_up[12], 0];
}
