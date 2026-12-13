// term::markdown: blocks, inline styles, conceal, code, tables, lists, quotes, streaming.
// flags: --test
// args: -q
use[term::markdown];
use[term::screen];
use[term::highlight];

func row_has[b: noescape ptr[screen::buffer], y: i64, w: i64, c: i64] return[i64] {
    mut x: i64 = 0;
    limit[x < w][x += 1] { if[b.cell_char[x, y] == c] { return x; }; };
    return 0 - 1;
}

func test_blocks[] {
    mut md = markdown::markdown_new[65536];
    expr m = addr[md];
    m.set_text["# Title\n\nSome *em* text\nmore\n\n- one\n- [x] two\n  1. nested\n\n> quoted\n\n---\n\n```sig\nfunc f[] {}\n```\n\nSub\n===\n"];
    test::eq[m.block_count[], 9];
    test::eq[m.block_kind[0], markdown::B_HEADING];
    test::eq[m.block_kind[1], markdown::B_PARA];
    test::eq[m.block_kind[2], markdown::B_ITEM];
    test::eq[m.block_kind[3], markdown::B_ITEM];
    test::eq[m.block_kind[4], markdown::B_ITEM];
    test::eq[m.block_level[4], 1];
    test::eq[m.block_kind[5], markdown::B_PARA];
    test::eq[m.block_quote[5], 1];
    test::eq[m.block_kind[6], markdown::B_RULE];
    test::eq[m.block_kind[7], markdown::B_CODE];
    test::eq[m.block_kind[8], markdown::B_HEADING];
    test::eq[m.block_level[8], 1];
}

func test_inline_conceal[] {
    mut md = markdown::markdown_new[65536];
    expr m = addr[md];
    m.set_text["a **bold** and `code` [link](https://x.y)"];
    mut buf = screen::buffer_new[40, 2];
    expr b = addr[buf];
    test::eq[m.draw[b, 0, 0, 40, 2], 1];
    // "a bold and code link"
    test::eq[b.cell_char[2, 0], 98];
    test::eq[b.cell_attr[2, 0] & screen::ATTR_BOLD, screen::ATTR_BOLD];
    test::eq[b.cell_char[11, 0], 99];
    test::eq[b.cell_fg[11, 0], highlight::theme_default[].fg_of[highlight::G_CODE]];
    test::eq[b.cell_char[16, 0], 108];
    test::check[screen::link_of[b.cell_attr[16, 0]] > 0, "link is a hyperlink"];
    test::eq_str[screen::link_url[screen::link_of[b.cell_attr[16, 0]]], "https://x.y"];
    m.set_conceal[false];
    mut buf2 = screen::buffer_new[60, 2];
    expr b2 = addr[buf2];
    m.draw[b2, 0, 0, 60, 2];
    test::eq[b2.cell_char[2, 0], 42];
}

func test_wrap_and_lists[] {
    mut md = markdown::markdown_new[65536];
    expr m = addr[md];
    m.set_text["- alpha beta gamma\n- two\n\n3. three"];
    mut buf = screen::buffer_new[12, 6];
    expr b = addr[buf];
    expr rows = m.draw[b, 0, 0, 12, 6];
    test::eq[rows, 5];
    test::eq[b.cell_char[0, 0], 0x2022];
    test::eq[b.cell_char[2, 0], 97];
    test::eq[b.cell_char[2, 1], 103];       // "gamma" wraps under the text
    test::eq[b.cell_char[0, 2], 0x2022];
    test::eq[b.cell_char[0, 4], 51];
    test::eq[b.cell_char[1, 4], 46];
    test::eq[m.height[12], 5];
}

func test_code_and_table[] {
    mut md = markdown::markdown_new[65536];
    expr m = addr[md];
    m.set_text["```sig\nreturn 1;\n```\n\n| a | b |\n|---|--:|\n| x | 22 |\n"];
    mut buf = screen::buffer_new[20, 8];
    expr b = addr[buf];
    expr rows = m.draw[b, 0, 0, 20, 8];
    test::eq[rows, 7];
    test::eq[b.cell_char[1, 0], 114];
    test::eq[b.cell_attr[1, 0] & screen::ATTR_BOLD, screen::ATTR_BOLD];   // keyword
    test::eq[b.cell_bg[10, 0], screen::indexed[235]];
    test::eq[b.cell_char[0, 2], 0x256D];
    test::check[row_has[b, 3, 20, 97] > 0, "cell shown"];
    test::check[row_has[b, 5, 20, 120] > 0, "cell shown"];
    test::eq[b.cell_char[7, 5], 50];  // right-aligned 22 ends at the column's edge
}

func test_streaming[] {
    mut md = markdown::markdown_new[65536];
    expr m = addr[md];
    m.set_streaming[true];
    m.append["Some **bo"];
    mut buf = screen::buffer_new[30, 4];
    expr b = addr[buf];
    m.draw[b, 0, 0, 30, 4];
    test::eq[b.cell_char[5, 0], 98];
    test::eq[b.cell_attr[5, 0] & screen::ATTR_BOLD, screen::ATTR_BOLD];   // open strong draws as closed
    m.append["ld** x\n| a |"];
    test::eq[m.block_count[], 1];                 // the possible table row waits
    m.append["\n|---|\n"];
    test::eq[m.block_count[], 2];
    test::eq[m.block_kind[1], markdown::B_TABLE];
    m.append["```"];
    test::eq[m.block_count[], 2];                 // a fence waits for its line's end
    m.finish[];
    test::eq[m.block_count[], 3];
    // finished: an unclosed ** is literal again
    mut md2 = markdown::markdown_new[1024];
    expr m2 = addr[md2];
    m2.set_text["a **b"];
    mut buf2 = screen::buffer_new[10, 1];
    expr b2 = addr[buf2];
    m2.draw[b2, 0, 0, 10, 1];
    test::eq[b2.cell_char[2, 0], 42];
}

func test_nested_containers[] {
    mut md = markdown::markdown_new[16];
    expr m = addr[md];
    m.set_text["- item\n\n  ```sig\n  return 1;\n  ```\n\n  - inner\n    > quoted in a list\n\n> outer quote\n> - listed\n>\n>   ```\n>   code in a quote\n>   ```\n"];
    test::eq[m.block_count[], 7];
    test::eq[m.block_kind[1], markdown::B_CODE];
    test::eq[m.block_indent[1], 2];
    test::eq[m.block_kind[2], markdown::B_ITEM];
    test::eq[m.block_level[2], 1];
    test::eq[m.block_indent[2], 2];
    test::eq[m.block_quote[3], 1];
    test::eq[m.block_indent[3], 4];
    test::eq[m.block_kind[5], markdown::B_ITEM];
    test::eq[m.block_quote[5], 1];
    test::eq[m.block_kind[6], markdown::B_CODE];
    test::eq[m.block_quote[6], 1];
    test::eq[m.block_indent[6], 2];
    mut buf = screen::buffer_new[30, 16];
    expr b = addr[buf];
    m.draw[b, 0, 0, 30, 16];
    // the fence's code sits under the item's text, on the code background, indentation dropped
    test::eq[b.cell_char[3, 2], 114];
    test::eq[b.cell_bg[3, 2], screen::indexed[235]];
    // the quoted line inside the nested item: indent 4, then the bar
    test::eq[b.cell_char[4, 5], 0x2502];
    test::eq[b.cell_char[6, 5], 113];
    // code inside the quote: bar, then the code
    test::eq[b.cell_char[0, 11], 0x2502];
    test::eq[b.cell_char[5, 11], 99];
}

func test_incremental_and_cached[] {
    mut md = markdown::markdown_new[16];
    expr m = addr[md];
    m.set_streaming[true];
    mut i: i64 = 0;
    limit[i < 200][i += 1] { m.append["A paragraph that is long enough.\n\n"]; };
    test::eq[m.block_count[], 200];
    expr before = m.parse_work[];
    m.append["One more.\n\n"];
    test::eq[m.block_count[], 201];
    // only the tail was parsed again
    test::check[m.parse_work[] - before <= 3, "append re-parses only the tail"];
    test::eq[m.height[20], 200 * 3 + 1 + 0];
    m.follow[20, 5];
    mut buf = screen::buffer_new[20, 5];
    expr b = addr[buf];
    m.draw[b, 0, 0, 20, 5];
    test::eq[b.cell_char[0, 4], 79];
    m.finish[];
    test::eq[m.block_count[], 201];
}

func doc[] return[str] {
    return "# T\n\npara *em* and `x`\nlazy line\n\n- a\n  - b\n\n    more b\n- [ ] c\n\n> q1\n> - qi\n>   > deep\n\n```zig\nconst x = 1;\n```\n\n| h | i |\n|:-:|---|\n| 1 | 2 |\n\nSetext\n---\n\n***\n\nend **bold**\n";
}

func same[a: noescape ptr[screen::buffer], b: noescape ptr[screen::buffer], w: i64, h: i64] return[bool] {
    mut y: i64 = 0;
    limit[y < h][y += 1] {
        mut x: i64 = 0;
        limit[x < w][x += 1] {
            if[a.cell_char[x, y] != b.cell_char[x, y] || a.cell_attr[x, y] != b.cell_attr[x, y] || a.cell_bg[x, y] != b.cell_bg[x, y]] { return false; };
        };
    };
    return true;
}

func test_streamed_equals_whole[] {
    expr s = doc[];
    mut one = markdown::markdown_new[16];
    expr m1 = addr[one];
    m1.set_text[s];
    mut two = markdown::markdown_new[16];
    expr m2 = addr[two];
    m2.set_streaming[true];
    mut scratch = screen::buffer_new[40, 40];
    mut i: i64 = 0;
    limit[i < (s.len as i64)][i += 1] {
        m2.append[s[(i as u64) until ((i + 1) as u64)]];
        // draw along the way, as an app would, so caches get used mid-stream
        if[i % 7 == 0] { m2.draw[addr[scratch], 0, 0, 40, 40]; };
    };
    m2.finish[];
    test::eq[m2.block_count[], m1.block_count[]];
    mut b1 = screen::buffer_new[40, 40];
    mut b2 = screen::buffer_new[40, 40];
    test::eq[m1.draw[addr[b1], 0, 0, 40, 40], m2.draw[addr[b2], 0, 0, 40, 40]];
    test::check[same[addr[b1], addr[b2], 40, 40], "streamed document draws as the whole one"];
    // scrolled windows agree with the full drawing
    m1.scroll_to[5];
    mut b3 = screen::buffer_new[40, 10];
    m1.draw[addr[b3], 0, 0, 40, 10];
    test::eq[b3.cell_char[0, 0], b1.cell_char[0, 5]];
    test::eq[b3.cell_char[2, 3], b1.cell_char[2, 8]];
}
