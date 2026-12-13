// term::highlight + term::gutter + term::code: lexing, theme lookup, gutter, diagnostics, wrap, streaming.
// flags: --test
// args: -q
use[term::highlight];
use[term::gutter];
use[term::code];
use[term::screen];
use[term::text];

func test_lex_sigma[] {
    mut sp = highlight::spans_new[256];
    expr s = addr[sp];
    mut lang = highlight::lang_sigma[];
    expr src = "func f[x: i64] { return \"a\\n\"; } // done";
    highlight::lex[addr[lang], src, s];
    test::eq[s.at[0], highlight::G_KEYWORD];
    test::eq[s.at[5], highlight::G_DEFINE];
    test::eq[s.at[10], highlight::G_TYPE];
    test::eq[s.at[17], highlight::G_KEYWORD];
    test::eq[s.at[24], highlight::G_STRING];
    test::eq[s.at[26], highlight::G_ESCAPE];
    test::eq[s.at[36], highlight::G_COMMENT];
    test::eq[s.at[4], highlight::G_NONE];
}

func test_lex_json_and_block_comment[] {
    mut sp = highlight::spans_new[256];
    expr s = addr[sp];
    mut lang = highlight::lang_for["json"];
    highlight::lex[addr[lang], "{\"k\": 12, \"v\": true}", s];
    test::eq[s.at[1], highlight::G_PROPERTY];
    test::eq[s.at[6], highlight::G_NUMBER];
    test::eq[s.at[11], highlight::G_PROPERTY];
    test::eq[s.at[15], highlight::G_CONSTANT];
    mut c = highlight::lang_for["c"];
    highlight::lex[addr[c], "a /* x\ny */ int", s];
    test::eq[s.at[7], highlight::G_COMMENT];
    test::eq[s.at[12], highlight::G_TYPE];
}

func test_gutter[] {
    mut g = gutter::gutter_new[];
    expr gp = addr[g];
    test::eq[gp.width[9], 3];
    test::eq[gp.width[120], 5];
    gp.sign[1, 43, screen::indexed[2]];
    test::eq[gp.width[9], 4];
    mut buf = screen::buffer_new[6, 3];
    expr b = addr[buf];
    gp.draw_row[b, 0, 0, 4, 0, true];
    gp.draw_row[b, 0, 1, 4, 1, true];
    gp.draw_row[b, 0, 2, 4, 1, false];
    test::eq[b.cell_char[1, 0], 49];
    test::eq[b.cell_char[2, 1], 43];
    test::eq[b.cell_char[1, 1], 50];
    test::eq[b.cell_char[1, 2], 32];
    gp.number_for[0, 7];
    gp.draw_row[b, 0, 0, 4, 0, true];
    test::eq[b.cell_char[1, 0], 55];
}

func test_code_view_draw[] {
    mut cv = code::code_new[4096, 256];
    expr c = addr[cv];
    c.set_lang[highlight::lang_sigma[]];
    c.set_text["func a[] {\n\treturn 1;\n}"];
    test::eq[c.line_count[], 3];
    test::eq_str[c.line_text[1], "\treturn 1;"];
    mut buf = screen::buffer_new[30, 5];
    expr b = addr[buf];
    test::eq[c.draw[b, 0, 0, 30, 5], 3];
    expr gw = c.gutter_width[];
    test::eq[gw, 3];
    test::eq[b.cell_char[1, 0], 49];
    test::eq[b.cell_char[gw, 0], 102];
    test::eq[b.cell_attr[gw, 0] & screen::ATTR_BOLD, screen::ATTR_BOLD];
    // a tab advances to column 4
    test::eq[b.cell_char[gw + 4, 1], 114];
}

func test_wrap_diagnostics_stream[] {
    mut cv = code::code_new[4096, 256];
    expr c = addr[cv];
    c.set_wrap[text::WRAP_WORD];
    c.set_text["alpha beta gamma"];
    c.gutter_ptr[].diagnostic[0, 6, 10, gutter::SEV_ERROR, "bad"];
    mut buf = screen::buffer_new[14, 4];
    expr b = addr[buf];
    expr rows = c.draw[b, 0, 0, 14, 4];
    test::eq[rows, 2];
    expr gw = c.gutter_width[];
    test::eq[gw, 4];
    test::eq[b.cell_char[gw + 6, 0], 98];
    test::eq[b.cell_attr[gw + 6, 0] & screen::ATTR_UNDERLINE, screen::ATTR_UNDERLINE];
    test::eq[b.cell_fg[gw + 6, 0], gutter::severity_color[gutter::SEV_ERROR]];
    test::eq[b.cell_char[2, 0], 69];
    test::eq[b.cell_char[gw, 1], 103];
    test::eq[c.total_rows[14], 2];
    c.append["\nmore"];
    c.append[" text\nlast"];
    test::eq[c.line_count[], 3];
    test::eq_str[c.line_text[1], "more text"];
    c.follow[1];
    test::eq[c.top, 2];
}

func test_lex_context[] {
    mut sp = highlight::spans_new[4];
    expr s = addr[sp];
    mut lang = highlight::lang_sigma[];
    expr src = "store Point { mut x: Meters; }\nexpr p = a.b.c[1];";
    highlight::lex[addr[lang], src, s];
    test::eq[s.at[6], highlight::G_DEFINE];      // Point
    test::eq[s.at[18], highlight::G_VARIABLE];   // x after mut
    test::eq[s.at[21], highlight::G_TYPE];       // Meters after ':'
    test::eq[s.at[36], highlight::G_VARIABLE];   // p after expr
    test::eq[s.at[42], highlight::G_PROPERTY];   // b after '.'
    test::eq[s.at[44], highlight::G_FUNCTION];   // c called
    mut js = highlight::lang_for["ts"];
    expr t = "let s = `a${f(x)}b`; /* c */";
    highlight::lex[addr[js], t, s];
    test::eq[s.at[9], highlight::G_STRING];
    test::eq[s.at[10], highlight::G_ESCAPE];     // ${
    test::eq[s.at[12], highlight::G_FUNCTION];   // f inside the interpolation
    test::eq[s.at[17], highlight::G_STRING];     // b
    mut rs = highlight::lang_for["rs"];
    highlight::lex[addr[rs], "/* a /* b */ c */ fn", s];
    test::eq[s.at[15], highlight::G_COMMENT];    // nested comments close at the outer */
    test::eq[s.at[18], highlight::G_KEYWORD];
}

func test_grows[] {
    mut cv = code::code_new[4, 1];
    expr c = addr[cv];
    mut i: i64 = 0;
    limit[i < 3000][i += 1] { c.append["line of text\n"]; };
    test::eq[c.line_count[], 3001];
    test::eq_str[c.line_text[2999], "line of text"];
    expr gp = c.gutter_ptr[];
    set i = 0;
    limit[i < 3000][i += 1] { gp.sign[i, 43, 0]; gp.diagnostic[i, 0, 4, gutter::SEV_WARNING, "w"]; };
    test::eq[gp.diagnostics[], 3000];
    mut buf = screen::buffer_new[30, 3];
    c.scroll_to[2998];
    test::eq[c.draw[addr[buf], 0, 0, 30, 3], 3];
}
