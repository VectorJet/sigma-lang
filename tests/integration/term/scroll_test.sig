// term::scroll: extents, reveal, thumb mapping, drag and inertia.
// flags: --test
// args: -q
use[term::scroll];
use[term::screen];

func test_offsets_and_reveal[] {
    mut axis = scroll::axis_new[100, 20];
    expr a = addr[axis];
    test::eq[a.max_offset[], 80];
    a.scroll_by[10];
    test::eq[a.offset, 10];
    a.page[1];
    test::eq[a.offset, 29];
    a.reveal[60, 65, 1];
    test::eq[a.offset, 46];
    a.home[];
    test::eq[a.offset, 0];
    a.end[];
    test::eq[a.offset, 80];
    a.set_extents[10, 20];
    test::eq[a.offset, 0];
}

func test_thumb_and_drag[] {
    mut axis = scroll::axis_new[100, 20];
    expr a = addr[axis];
    test::eq[a.thumb_size[10, 2], 2];
    a.set_offset[40];
    test::eq[a.thumb_start[10, 2], 4];
    a.begin_drag[0, 10, 2];
    test::check[!a.dragging, "track click pages without grabbing the thumb"];
    test::eq[a.offset, 21];
    a.set_offset[40];
    a.begin_drag[4, 10, 2];
    test::check[a.dragging, "thumb drag begins"];
    a.drag_to[8];
    test::eq[a.offset, 80];
    a.end_drag[];
    test::check[!a.dragging, "thumb drag ends"];
}

func test_inertia_and_paint[] {
    mut axis = scroll::axis_new[100, 20];
    expr a = addr[axis];
    a.fling[5000];
    test::check[a.tick[], "inertia advances"];
    test::check[a.offset > 0, "inertia moves offset"];
    mut buf = screen::buffer_new[4, 8];
    expr b = addr[buf];
    scroll::draw_bar[a, b, 2, 0, 8, true, screen::default_fg[], screen::TRANSPARENT, screen::indexed[6]];
    test::eq[b.cell_char[2, 0], 9608];
    test::eq[b.cell_char[2, 2], 9474];
}

func test_two_axis_view[] {
    mut view = scroll::view_new[100, 200, 20, 30];
    expr v = addr[view];
    v.scroll_by[15, 25];
    test::eq[v.horizontal.offset, 15];
    test::eq[v.vertical.offset, 25];
    v.reveal[70, 150, 10, 20, 1];
    test::eq[v.horizontal.offset, 61];
    test::eq[v.vertical.offset, 141];
    mut buf = screen::buffer_new[20, 30];
    expr b = addr[buf];
    v.draw_bars[b, 0, 0, 20, 30, screen::default_fg[], screen::TRANSPARENT, screen::indexed[6]];
    test::eq[b.cell_char[19, 0], 9474];
    test::eq[b.cell_char[0, 29], 9472];
    test::eq[b.cell_char[19, 29], 9532];
}
