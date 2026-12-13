// term::diff: parsing a unified diff, unified and split views, gutters and colors.
// flags: --test
// args: -q
use[term::diff];
use[term::code];
use[term::screen];

func patch[] return[str] {
    return "diff --git a/x.sig b/x.sig\n--- a/x.sig\n+++ b/x.sig\n@@ -1,4 +1,4 @@\n keep\n-old one\n-old two\n+new one\n tail\n\\ No newline at end of file\n";
}

func test_parse[] {
    mut d = diff::diff_new[65536];
    expr dv = addr[d];
    dv.set_diff[patch[]];
    test::eq[dv.files[], 1];
    test::eq[dv.hunks[], 1];
    test::eq[dv.added[], 1];
    test::eq[dv.removed[], 2];
    test::eq[dv.rows[], 10];
    test::eq[dv.row_kind[3], diff::R_HUNK];
    test::eq[dv.row_kind[4], diff::R_CONTEXT];
    test::eq_str[dv.row_text[4], "keep"];
    test::eq[dv.row_old[5], 2];
    test::eq[dv.row_new[7], 2];
    test::eq[dv.row_old[8], 4];
    test::eq[dv.row_new[8], 3];
    test::eq[dv.row_kind[9], diff::R_NOTE];
}

func test_unified_draw[] {
    mut d = diff::diff_new[65536];
    expr dv = addr[d];
    dv.set_diff[patch[]];
    mut buf = screen::buffer_new[30, 12];
    expr b = addr[buf];
    test::eq[dv.draw[b, 0, 0, 30, 12], 10];
    expr gw = dv.left_ptr[].gutter_width[];
    test::eq[gw, 4];
    test::eq[b.cell_char[gw, 4], 107];        // keep
    test::eq[b.cell_char[2, 5], 45];          // '-' sign
    test::eq[b.cell_char[1, 5], 50];          // old line 2
    test::eq[b.cell_char[2, 7], 43];          // '+'
    test::eq[b.cell_bg[gw + 4, 5], diff::colors_default[].removed_bg];
    test::eq[b.cell_bg[gw, 5], diff::colors_default[].removed_word_bg];
    test::eq[b.cell_bg[gw + 4, 7], diff::colors_default[].added_bg];
    test::eq[b.cell_fg[gw, 3], diff::colors_default[].hunk_fg];
    test::eq[b.cell_char[1, 3], 32];          // no number on the hunk header
}

func test_split_pairs[] {
    mut d = diff::diff_new[65536];
    expr dv = addr[d];
    dv.set_diff[patch[]];
    dv.set_view[diff::VIEW_SPLIT];
    test::eq[dv.lines[], 9];
    expr l = dv.left_ptr[];
    expr r = dv.right_ptr[];
    test::eq_str[l.line_text[5], "old one"];
    test::eq_str[r.line_text[5], "new one"];
    test::eq_str[l.line_text[6], "old two"];
    test::eq_str[r.line_text[6], ""];
    test::eq_str[r.line_text[7], "tail"];
    mut buf = screen::buffer_new[40, 10];
    expr b = addr[buf];
    dv.draw[b, 0, 0, 40, 10];
    test::eq[b.cell_bg[25, 6], diff::colors_default[].filler_bg];
    dv.scroll_by[4];
    test::eq[l.top, 4];
    test::eq[r.top, 4];
    test::eq[dv.next_hunk[0 - 1], 3];
}

func test_word_diff[] {
    mut d = diff::diff_new[16];
    expr dv = addr[d];
    dv.set_diff["@@ -1,1 +1,1 @@\n-return w * hh;\n+return w * h;\n"];
    expr l = dv.left_ptr[];
    test::eq[l.mark_count[], 2];
    // "hh" on the old line, "h" on the new one
    test::eq[l.mark_start[0] - l.line_start[1], 11];
    test::eq[l.mark_end[0] - l.line_start[1], 13];
    test::eq[l.mark_start[1] - l.line_start[2], 11];
    mut buf = screen::buffer_new[30, 3];
    expr b = addr[buf];
    dv.draw[b, 0, 0, 30, 3];
    expr gw = l.gutter_width[];
    test::eq[b.cell_bg[gw + 11, 1], diff::colors_default[].removed_word_bg];
    test::eq[b.cell_bg[gw + 2, 1], diff::colors_default[].removed_bg];
    dv.set_view[diff::VIEW_SPLIT];
    test::eq[dv.right_ptr[].mark_count[], 1];
    test::eq[dv.left_ptr[].mark_count[], 1];
    // a rewritten line is not marked word by word
    dv.set_diff["@@ -1,1 +1,1 @@\n-alpha beta gamma\n+one two three\n"];
    test::eq[dv.left_ptr[].mark_count[], 0];
}

func test_grows[] {
    mut d = diff::diff_new[8];
    expr dv = addr[d];
    expr big = "@@ -1,300 +1,300 @@\n";
    dv.set_diff[big];
    test::eq[dv.hunks[], 1];
}
