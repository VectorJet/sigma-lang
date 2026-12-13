// term::widgets: Ratatui-inspired data widgets and Canvas geometry.
// flags: --test
// args: -q
use[term::widgets];
use[term::screen];

func test_gauge_eighth_cells[] {
    mut b = screen::buffer_new[8, 2];
    expr bp = addr[b];
    widgets::gauge[bp, 0, 0, 4, 1, 3, 4, screen::rgb[255,255,255], screen::rgb[0,0,0], ""];
    test::eq[bp.cell_char[0,0], 0x2588];
    test::eq[bp.cell_char[1,0], 0x2588];
    test::eq[bp.cell_char[2,0], 0x2588];
    test::eq[bp.cell_char[3,0], 32];
}

func test_sparkline_vertical_scaling[] {
    mut b = screen::buffer_new[2, 2];
    expr bp = addr[b];
    expr vals: array[i64, 2] = [4, 8];
    widgets::sparkline[bp, 0, 0, 2, 2, vals[..], 8, widgets::LEFT_TO_RIGHT, screen::rgb[255,255,255], screen::TRANSPARENT];
    test::eq[bp.cell_char[0,0], 32];
    test::eq[bp.cell_char[0,1], 0x2588];
    test::eq[bp.cell_char[1,0], 0x2588];
    test::eq[bp.cell_char[1,1], 0x2588];
}

func test_canvas_bresenham[] {
    mut b = screen::buffer_new[5, 5];
    expr bp = addr[b];
    widgets::canvas_line[bp, 0, 0, 4, 4, 42, screen::default_fg[], screen::TRANSPARENT, 0];
    test::eq[bp.cell_char[0,0], 42];
    test::eq[bp.cell_char[2,2], 42];
    test::eq[bp.cell_char[4,4], 42];
}

func test_chart_maps_axes[] {
    mut b = screen::buffer_new[5, 5];
    expr bp = addr[b];
    expr pts: array[f64, 4] = [0.0, 0.0, 1.0, 1.0];
    widgets::chart[bp, 0, 0, 5, 5, pts[..], 0.0, 1.0, 0.0, 1.0, widgets::LINE, 42, screen::default_fg[], screen::TRANSPARENT];
    test::eq[bp.cell_char[0,4], 42];
    test::eq[bp.cell_char[2,2], 42];
    test::eq[bp.cell_char[4,0], 42];
}

func test_horizontal_bars_and_canvas_shapes[] {
    mut b = screen::buffer_new[8, 4];
    expr bp = addr[b];
    expr vals: array[i64, 2] = [2, 4];
    widgets::bar_chart_horizontal[bp, 0, 0, 4, 2, vals[..], 4, screen::default_fg[], screen::TRANSPARENT];
    test::eq[bp.cell_char[0, 0], 0x2588];
    test::eq[bp.cell_char[1, 0], 0x2588];
    test::eq[bp.cell_char[2, 0], 32];
    test::eq[bp.cell_char[3, 1], 0x2588];
    widgets::canvas_rect[bp, 4, 0, 4, 3, screen::default_fg[], screen::BORDER_ROUNDED];
    test::eq[bp.cell_char[4, 0], 0x256D];
    test::eq[bp.cell_char[7, 2], 0x256F];
}

func test_canvas_circle[] {
    mut b = screen::buffer_new[5, 5];
    expr bp = addr[b];
    widgets::canvas_circle[bp, 2, 2, 1, 42, screen::default_fg[]];
    test::eq[bp.cell_char[2, 1], 42];
    test::eq[bp.cell_char[3, 2], 42];
    test::eq[bp.cell_char[2, 3], 42];
    test::eq[bp.cell_char[1, 2], 42];
}
