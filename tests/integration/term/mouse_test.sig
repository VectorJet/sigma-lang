// term::mouse: clip-aware hit testing, capture, drag and click counting.
// flags: --test
// args: -q
use[term::mouse];
use[term::layout];
use[term::input];
use[term::event];

func fixture[] return[layout::tree] {
    mut tree = layout::tree_new[];
    expr t = addr[tree];
    t.begin[30, 10];
    t.open[100, layout::style[].column[].width[20].height[8]];
    t.open[200, layout::style[].width[10].height[4]];
    t.close[];
    t.close[];
    t.end[];
    return tree;
}

func test_hit_test[] {
    mut tree = fixture[];
    expr t = addr[tree];
    test::eq[mouse::hit_test[t, 2, 2], 200];
    test::eq[mouse::hit_test[t, 15, 2], 100];
    test::eq[mouse::hit_test[t, 25, 2], 0];
}

func test_capture_drag_click[] {
    mut tree = fixture[];
    expr t = addr[tree];
    mut state = mouse::state_new[];
    expr s = addr[state];
    mut down = mouse::process[s, t, input::MOUSE_DOWN, 0, 2, 2, 0, 0, 1000];
    test::eq[down.target, 200];
    test::eq[down.local_x, 2];
    test::eq[down.delta_x, 0];
    test::eq[down.down_x, 2];
    mut drag = mouse::process[s, t, input::MOUSE_DRAG, 0, 25, 2, 0, 0, 1010];
    test::eq[drag.target, 200];
    test::check[drag.captured, "drag remains captured outside the original bounds"];
    test::eq[drag.delta_x, 23];
    test::check[!drag.inside, "drag reports leaving the target"];
    mut up = mouse::process[s, t, input::MOUSE_UP, 0, 2, 2, 0, 0, 1020];
    test::eq[up.click_count, 1];
    mut down2 = mouse::process[s, t, input::MOUSE_DOWN, 0, 2, 2, 0, 0, 1100];
    mut up2 = mouse::process[s, t, input::MOUSE_UP, 0, 2, 2, 0, 0, 1110];
    test::eq[up2.click_count, 2];
}

func test_parent_clip[] {
    mut tree = layout::tree_new[];
    expr t = addr[tree];
    t.begin[20, 10];
    t.open[101, layout::style[].width[5].height[4].clip[]];
    t.open[201, layout::style[].width[10].height[4]];
    t.close[];
    t.close[];
    t.end[];
    test::eq[mouse::hit_test[t, 2, 2], 201];
    test::eq[mouse::hit_test[t, 7, 2], 0];
}

mut MOUSE_EVENT_X: i64 = 0 - 1;
mut MOUSE_EVENT_Y: i64 = 0 - 1;
mut SEMANTIC_ACTION: i64 = 0 - 1;
mut SEMANTIC_TARGET: i64 = 0 - 1;
mut SEMANTIC_SOURCE: i64 = 0 - 1;

func receive_mouse[context: i64, event_addr: i64] {
    @unsafe {
        expr ev = bitcast[event_addr, ptr[event::Event]];
        expr me = bitcast[ev.payload, ptr[mouse::MouseEvent]];
        set MOUSE_EVENT_X = me.local_x;
        set MOUSE_EVENT_Y = me.local_y;
    }
}

func receive_semantic_mouse[context: i64, event_addr: i64] {
    @unsafe {
        expr ev = bitcast[event_addr, ptr[event::Event]];
        expr me = bitcast[ev.payload, ptr[mouse::MouseEvent]];
        set SEMANTIC_ACTION = me.action;
        set SEMANTIC_TARGET = me.target;
        set SEMANTIC_SOURCE = me.source_target;
    };
}

func test_semantic_hover_click_and_drop[] {
    mut tree = fixture[];
    expr t = addr[tree];
    mut state = mouse::state_new[];
    expr s = addr[state];
    mut dispatcher = event::dispatcher_new[];
    expr d = addr[dispatcher];
    d.add_target[100, 0];
    d.add_target[200, 100];
    d.listen[200, mouse::MOUSE_OVER, false, 0, 0, receive_semantic_mouse];
    d.listen[200, mouse::MOUSE_OUT, false, 0, 0, receive_semantic_mouse];
    d.listen[200, mouse::MOUSE_CLICK, false, 0, 0, receive_semantic_mouse];
    d.listen[200, mouse::MOUSE_DRAG_END, false, 0, 0, receive_semantic_mouse];
    d.listen[100, mouse::MOUSE_DROP, false, 0, 0, receive_semantic_mouse];

    mut move_in = mouse::process[s, t, input::MOUSE_MOVE, input::MOUSE_NONE, 2, 2, 0, 0, 1000];
    mouse::dispatch_events[d, addr[move_in]];
    test::eq[SEMANTIC_ACTION, mouse::MOUSE_OVER];
    test::eq[SEMANTIC_TARGET, 200];

    mut move_out = mouse::process[s, t, input::MOUSE_MOVE, input::MOUSE_NONE, 25, 2, 0, 0, 1010];
    mouse::dispatch_events[d, addr[move_out]];
    test::eq[SEMANTIC_ACTION, mouse::MOUSE_OUT];
    test::eq[SEMANTIC_TARGET, 200];

    mut down = mouse::process[s, t, input::MOUSE_DOWN, 0, 2, 2, 0, 0, 1100];
    mouse::dispatch_events[d, addr[down]];
    mut up = mouse::process[s, t, input::MOUSE_UP, 0, 2, 2, 0, 0, 1110];
    mouse::dispatch_events[d, addr[up]];
    test::eq[SEMANTIC_ACTION, mouse::MOUSE_CLICK];
    test::eq[SEMANTIC_TARGET, 200];

    mut drag_down = mouse::process[s, t, input::MOUSE_DOWN, 0, 2, 2, 0, 0, 1200];
    mouse::dispatch_events[d, addr[drag_down]];
    mut drag = mouse::process[s, t, input::MOUSE_DRAG, 0, 15, 2, 0, 0, 1210];
    mouse::dispatch_events[d, addr[drag]];
    mut drop = mouse::process[s, t, input::MOUSE_UP, 0, 15, 2, 0, 0, 1220];
    mouse::dispatch_events[d, addr[drop]];
    test::eq[SEMANTIC_ACTION, mouse::MOUSE_DROP];
    test::eq[SEMANTIC_TARGET, 100];
    test::eq[SEMANTIC_SOURCE, 200];
}

func test_mouse_through_event_tree[] {
    mut tree = fixture[];
    expr t = addr[tree];
    mut state = mouse::state_new[];
    expr s = addr[state];
    mut point = mouse::process[s, t, input::MOUSE_MOVE, input::MOUSE_NONE, 4, 3, 0, 0, 10];
    mut dispatcher = event::dispatcher_new[];
    expr d = addr[dispatcher];
    d.add_target[200, 0];
    d.listen[200, input::MOUSE_MOVE, false, 0, 0, receive_mouse];
    test::check[mouse::dispatch_to[d, addr[point]], "mouse event reaches generic dispatcher"] ;
    test::eq[MOUSE_EVENT_X, 4];
    test::eq[MOUSE_EVENT_Y, 3];
}

func test_content_box_clip[] {
    mut tree = layout::tree_new[];
    expr t = addr[tree];
    t.begin[20, 10];
    t.open[101, layout::style[].width[8].height[6].pad4[2, 1, 2, 1]];
    t.open[201, layout::style[].width[10].height[4]];
    t.close[];
    t.close[];
    t.end[];
    test::eq[mouse::hit_test[t, 3, 2], 201];
    test::eq[mouse::hit_test[t, 1, 2], 101];
    test::eq[mouse::hit_test[t, 8, 2], 0];
}
