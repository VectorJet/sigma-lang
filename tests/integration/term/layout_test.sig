// term::layout: where elements end up, and how text wraps.
// flags: --test
// args: -q
// expect-out: test result: ok. 8 passed; 0 failed; 0 filtered out
use[term::layout];
use[term::screen];

// x, y, w, h of node n
func rect_is[tp: noescape ptr[layout::tree], n: i64, x: i64, y: i64, w: i64, h: i64] {
    test::eq[tp.x[n], x];
    test::eq[tp.y[n], y];
    test::eq[tp.w[n], w];
    test::eq[tp.h[n], h];
}

func test_grow_and_fixed[] {
    @unsafe {
        mut t = layout::tree_new[];
        expr tp    = addr[t];
        tp.begin[20, 5];
        expr row = tp.open[0, layout::style[].row[].grow_x[1].gap[1]];
        expr a   = tp.open[0, layout::style[].width[4].height[1]];
        tp.close[];
        expr b = tp.open[0, layout::style[].grow_x[1].height[1]];
        tp.close[];
        expr c = tp.open[0, layout::style[].grow_x[2].height[1]];
        tp.close[];
        tp.close[];
        tp.end[];
        // 20 - 4 - 2 gaps = 14 left: 1 : 2 is 4 and 9, the remainder to the first
        rect_is[tp, row, 0, 0, 20, 1];
        rect_is[tp, a, 0, 0, 4, 1];
        rect_is[tp, b, 5, 0, 5, 1];
        rect_is[tp, c, 11, 0, 9, 1];
    };
}

func test_padding_border_percent[] {
    @unsafe {
        mut t = layout::tree_new[];
        expr tp    = addr[t];
        tp.begin[30, 10];
        expr box = tp.open[0, layout::style[].column[].grow[].pad_x[2].border[screen::BORDER_SINGLE, screen::default_fg[]]];
        expr half = tp.open[0, layout::style[].pct_x[50].height[2]];
        tp.close[];
        tp.close[];
        tp.end[];
        rect_is[tp, box, 0, 0, 30, 10];
        // the content box: 30 - 2 border - 4 padding = 24 wide, from x 3, y 1
        rect_is[tp, half, 3, 1, 12, 2];
    };
}

func test_alignment[] {
    @unsafe {
        mut t = layout::tree_new[];
        expr tp    = addr[t];
        tp.begin[10, 5];
        expr box = tp.open[0, layout::style[].row[].grow[].center[]];
        expr a   = tp.open[0, layout::style[].width[4].height[1]];
        tp.close[];
        tp.close[];
        tp.end[];
        rect_is[tp, a, 3, 2, 4, 1];
        tp.begin[10, 5];
        tp.open[0, layout::style[].column[].grow[].align[layout::END, layout::END]];
        expr b = tp.open[0, layout::style[].width[4].height[2]];
        tp.close[];
        tp.close[];
        tp.end[];
        rect_is[tp, b, 6, 3, 4, 2];
    };
}

func test_fit_to_content[] {
    @unsafe {
        mut t = layout::tree_new[];
        expr tp    = addr[t];
        tp.begin[40, 10];
        expr box = tp.open[0, layout::style[].column[].pad[1].gap[1]];
        tp.leaf_text[0, layout::style[], "hello"];
        tp.leaf_text[0, layout::style[], "wider text"];
        tp.close[];
        tp.end[];
        // 10 wide + 2 padding; 2 lines + 1 gap + 2 padding
        rect_is[tp, box, 0, 0, 12, 5];
    };
}

func test_wrapping[] {
    test::eq[layout::line_count["the quick brown fox", 0 - 1], 1];
    test::eq[layout::line_count["the quick brown fox", 10], 2];
    test::eq[layout::line_count["the quick brown fox", 5], 4];
    test::eq[layout::line_count["a\nb\n", 0 - 1], 3];
    // a word longer than the line breaks inside it
    test::eq[layout::line_count["abcdefgh", 3], 3];
    test::eq[layout::line_count["日本語", 4], 2];
    @unsafe {
        mut t = layout::tree_new[];
        expr tp    = addr[t];
        tp.begin[12, 10];
        expr p = tp.leaf_text[0, layout::style[].grow_x[1].wrap[], "the quick brown fox jumps"];
        tp.end[];
        rect_is[tp, p, 0, 0, 12, 3];
    };
}

func test_shrink[] {
    @unsafe {
        mut t = layout::tree_new[];
        expr tp    = addr[t];
        tp.begin[10, 3];
        tp.open[0, layout::style[].row[].grow_x[1]];
        // fit 12 + 6 in 10: the wider gives way first, down to its longest word
        expr a = tp.leaf_text[0, layout::style[].wrap[], "aaaa bbbb cc"];
        expr b = tp.leaf_text[0, layout::style[], "cccccc"];
        tp.close[];
        tp.end[];
        test::eq[tp.w[a], 4];
        test::eq[tp.w[b], 6];
        // nothing fits: shrinking goes below the minimum
        tp.begin[5, 3];
        tp.open[0, layout::style[].row[].grow_x[1]];
        expr c = tp.leaf_text[0, layout::style[], "cccccc"];
        tp.close[];
        tp.end[];
        test::eq[tp.w[c], 5];
    };
}

func test_scroll[] {
    @unsafe {
        mut t = layout::tree_new[];
        expr tp    = addr[t];
        tp.begin[10, 4];
        expr s = tp.open[0, layout::style[].column[].grow[]];
        tp.scroll[s, 3];
        mut i: i64       = 0;
        mut first: i64   = 0;
        limit[i < 10][i += 1] {
            expr n = tp.leaf_text[0, layout::style[], "line"];
            if[i == 0] {
                set first = n;
            };
        };
        tp.close[];
        tp.end[];
        // content keeps its height, moved up by the offset
        test::eq[tp.content_height[s], 10];
        test::eq[tp.y[first], 0 - 3];
        // an offset past the end is clamped
        tp.begin[10, 4];
        expr s2 = tp.open[0, layout::style[].column[].grow[]];
        tp.scroll[s2, 50];
        set i = 0;
        limit[i < 10][i += 1] {
            tp.leaf_text[0, layout::style[], "line"];
        };
        tp.close[];
        tp.end[];
        test::eq[tp.get[s2, layout::N_SCROLL], 6];
    };
}

func test_paint[] {
    @unsafe {
        mut t = layout::tree_new[];
        expr tp    = addr[t];
        mut b = screen::buffer_new[12, 3];
        expr bp    = addr[b];
        bp.clear[screen::TRANSPARENT];
        tp.begin[12, 3];
        expr box = tp.open[0, layout::style[].row[].grow[].border[screen::BORDER_ASCII, screen::default_fg[]]];
        tp.title[box, "T"];
        tp.leaf_text[0, layout::style[].grow_x[1].text_align[layout::END], "hi"];
        tp.close[];
        tp.end[];
        tp.paint[bp];
        test::eq[bp.cell_char[0, 0], 43];
        test::eq[bp.cell_char[2, 0], 32];
        test::eq[bp.cell_char[3, 0], 84];
        test::eq[bp.cell_char[9, 1], 104];
        test::eq[bp.cell_char[10, 1], 105];
        test::eq[bp.cell_char[11, 1], 124];
    };
}
