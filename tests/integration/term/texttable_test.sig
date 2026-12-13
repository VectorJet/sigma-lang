// term::texttable: sizing, fitting, wrapping, alignment, borders and drawing.
// flags: --test
// args: -q
use[term::texttable];
use[term::screen];
use[term::text];

func row_text[b: noescape ptr[screen::buffer], y: i64, w: i64] return[i64] {
    // a cheap fingerprint: sum of code points on a row
    mut s: i64 = 0;
    mut x: i64 = 0;
    limit[x < w][x += 1] { set s += b.cell_char[x, y]; };
    return s;
}

func test_content_width_and_borders[] {
    mut t = texttable::table_new[2];
    expr tb = addr[t];
    tb.row[["a", "bbb"]];
    tb.row[["cc", "d"]];
    test::eq[tb.layout[80], 1 + 4 + 1 + 5 + 1];
    test::eq[tb.col_width[0], 4];
    test::eq[tb.col_width[1], 5];
    test::eq[tb.height[], 5];
    mut buf = screen::buffer_new[20, 6];
    expr b = addr[buf];
    test::eq[tb.draw[b, 0, 0, 80, 6], 5];
    test::eq[b.cell_char[0, 0], 0x250C];
    test::eq[b.cell_char[5, 0], 0x252C];
    test::eq[b.cell_char[5, 2], 0x253C];
    test::eq[b.cell_char[11, 4], 0x2518];
    test::eq[b.cell_char[2, 1], 97];
    test::eq[b.cell_char[7, 1], 98];
}

func test_full_width_and_align[] {
    mut t = texttable::table_new[2];
    expr tb = addr[t];
    tb.set_borders[false, false, screen::BORDER_SINGLE, screen::default_fg[]];
    tb.set_gap[1];
    tb.set_padding[0, 0];
    tb.set_width_mode[texttable::WIDTH_FULL];
    tb.set_align[1, text::ALIGN_RIGHT];
    tb.row[["x", "1"]];
    test::eq[tb.layout[11], 11];
    test::eq[tb.col_width[0], 5];
    test::eq[tb.col_width[1], 5];
    mut buf = screen::buffer_new[11, 1];
    expr b = addr[buf];
    tb.draw[b, 0, 0, 11, 1];
    test::eq[b.cell_char[0, 0], 120];
    test::eq[b.cell_char[10, 0], 49];
}

func test_wrap_and_fit[] {
    mut t = texttable::table_new[2];
    expr tb = addr[t];
    tb.set_borders[false, false, screen::BORDER_SINGLE, screen::default_fg[]];
    tb.set_padding[0, 0];
    tb.set_gap[1];
    tb.row[["id", "the quick brown fox jumps"]];
    tb.layout[14];
    test::eq[tb.width[], 14];
    test::eq[tb.col_width[0], 2];
    test::eq[tb.col_width[1], 11];
    test::eq[tb.row_height[0], 3];
    mut buf = screen::buffer_new[14, 3];
    expr b = addr[buf];
    tb.draw[b, 0, 0, 14, 3];
    test::eq[b.cell_char[3, 0], 116];   // "the quick"
    test::eq[b.cell_char[3, 1], 98];    // "brown fox"
    test::eq[b.cell_char[3, 2], 106];   // "jumps"
    tb.set_wrap[text::WRAP_CHAR];
    tb.layout[14];
    test::eq[tb.row_height[0], 3];
    tb.set_wrap[text::WRAP_NONE];
    tb.layout[14];
    test::eq[tb.col_width[1], 25];
}

func test_balanced_keeps_narrow_columns[] {
    mut t = texttable::table_new[3];
    expr tb = addr[t];
    tb.set_borders[false, false, screen::BORDER_SINGLE, screen::default_fg[]];
    tb.set_padding[0, 0];
    tb.set_gap[0];
    tb.set_fitter[texttable::FIT_BALANCED];
    tb.row[["ab", "cccccccccccccccccccc", "dddddddddddddddddddd"]];
    tb.layout[22];
    test::eq[tb.col_width[0], 2];
    test::eq[tb.col_width[1] + tb.col_width[2], 20];
}

func test_header_and_selection[] {
    mut t = texttable::table_new[1];
    expr tb = addr[t];
    tb.set_borders[false, true, screen::BORDER_ROUNDED, screen::default_fg[]];
    tb.set_header[true, screen::ATTR_BOLD];
    tb.row[["head"]];
    tb.row[["one"]];
    tb.row[["two"]];
    tb.select[2, screen::indexed[4]];
    tb.layout[20];
    test::eq[tb.height[], 6];
    mut buf = screen::buffer_new[8, 6];
    expr b = addr[buf];
    tb.draw[b, 0, 0, 20, 6];
    test::eq[b.cell_char[0, 0], 0x256D];
    test::eq[b.cell_attr[2, 1] & screen::ATTR_BOLD, screen::ATTR_BOLD];
    test::eq[b.cell_char[0, 2], 0x251C];
    test::eq[b.cell_bg[2, 4], screen::indexed[4]];
    test::eq_str[tb.cell[1, 0], "one"];
}

func test_grows[] {
    mut t = texttable::table_new[2];
    expr tb = addr[t];
    mut i: i64 = 0;
    limit[i < 5000][i += 1] { tb.row[["key", "a value that wraps somewhat"]]; };
    test::eq[tb.rows[], 5000];
    tb.layout[20];
    test::check[tb.height[] > 10000, "every row laid out"];
}
