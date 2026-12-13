// term::richtext: nested style nodes, document extraction and selection paint.
// flags: --test
// args: -q
use[term::richtext];
use[term::screen];

func test_nodes_and_selection[] {
    mut doc = richtext::richtext_new[];
    expr d = addr[doc];
    d.open[richtext::PARAGRAPH, richtext::style[]];
    d.text["Hello ", richtext::style[]];
    d.open[richtext::STRONG, richtext::style[].bold[]];
    d.text["world", richtext::style[]];
    d.close[];
    d.text["!", richtext::style[]];
    d.close[];
    d.line_break[];
    d.open[richtext::CODE, richtext::style[]];
    d.text["let x = 1", richtext::style[]];
    d.close[];
    test::eq_str[d.full_text[], "Hello world!\nlet x = 1"];
    d.set_selection[6, 11];
    test::check[d.has_selection[], "selection is active"];
    test::eq_str[d.selected_text[], "world"];
    d.clear_selection[];
    test::check[!d.has_selection[], "selection clears"];
}

func test_styled_render[] {
    mut doc = richtext::richtext_new[];
    expr d = addr[doc];
    d.text["plain ", richtext::style[]];
    d.open[richtext::STRONG, richtext::style[].bold[]];
    d.text["bold", richtext::style[]];
    d.close[];
    d.set_selection[6, 10];
    test::eq_str[d.full_text[], "plain bold"];
    test::eq[d.count, 4];
    test::eq[screen::grapheme[d.full_text[], 0, 1], 112];
    mut buf = screen::buffer_new[20, 2];
    expr b = addr[buf];
    expr rows = d.draw[b, 0, 0, 20, 2, screen::default_fg[], screen::TRANSPARENT, screen::indexed[4]];
    test::eq[rows, 1];
    test::eq[b.cell_char[0, 0], 112];
    test::eq[b.cell_char[6, 0], 98];
    test::eq[b.cell_bg[6, 0], screen::indexed[4]];
    test::eq[b.cell_attr[6, 0] & screen::ATTR_BOLD, screen::ATTR_BOLD];
}

func test_semantics_and_cross_node_graphemes[] {
    mut doc = richtext::richtext_new[];
    expr d = addr[doc];
    d.text["e", richtext::style[]];
    d.text["\xcc\x81", richtext::style[]];
    d.open[richtext::STRONG, richtext::style[]];
    d.text["x", richtext::style[]];
    d.close[];
    d.open[richtext::EMPHASIS, richtext::style[]];
    d.text["y", richtext::style[]];
    d.close[];
    d.set_selection[1, 2];
    test::eq_str[d.selected_text[], "e\xcc\x81"];
    d.set_selection[1, 1];
    test::check[!d.has_selection[], "a collapsed caret inside a grapheme stays collapsed"];
    d.set_selection[1, 2];
    mut buf = screen::buffer_new[8, 2];
    expr b = addr[buf];
    d.draw[b, 0, 0, 8, 2, screen::default_fg[], screen::TRANSPARENT, screen::indexed[4]];
    test::check[screen::is_grapheme[b.cell_char[0, 0]], "combining sequence stays one grapheme across nodes"];
    test::eq_str[screen::grapheme_bytes[b.cell_char[0, 0]], "e\xcc\x81"];
    test::eq[b.cell_attr[1, 0] & screen::ATTR_BOLD, screen::ATTR_BOLD];
    test::eq[b.cell_attr[2, 0] & screen::ATTR_ITALIC, screen::ATTR_ITALIC];
}

func test_hyperlink_inheritance[] {
    mut doc = richtext::richtext_new[];
    expr d = addr[doc];
    expr link_id = screen::link["https://example.com"];
    d.open[richtext::LINK, richtext::style[].hyperlink[link_id]];
    d.text["open", richtext::style[]];
    d.close[];
    mut buf = screen::buffer_new[8, 1];
    expr b = addr[buf];
    d.draw[b, 0, 0, 8, 1, screen::default_fg[], screen::TRANSPARENT, screen::indexed[4]];
    test::eq[screen::link_of[b.cell_attr[0, 0]], link_id];
    test::eq[b.cell_attr[0, 0] & screen::ATTR_UNDERLINE, screen::ATTR_UNDERLINE];
}
