// term::event: capture, target and bubble propagation plus event controls.
// flags: --test
// args: -q
use[term::event];

mut ORDER: array[i64, 8];
mut ORDER_N: i64 = 0;

func record[context: i64, ev_addr: i64] {
    set ORDER[ORDER_N] = context;
    set ORDER_N += 1;
}

func stop_at_parent[context: i64, ev_addr: i64] {
    @unsafe {
        expr ev = bitcast[ev_addr, ptr[event::Event]];
        set ORDER[ORDER_N] = context;
        set ORDER_N += 1;
        ev.stop_propagation[];
    }
}

func prevent_at_target[context: i64, ev_addr: i64] {
    @unsafe {
        expr ev = bitcast[ev_addr, ptr[event::Event]];
        set ORDER[ORDER_N] = context;
        set ORDER_N += 1;
        ev.prevent_default[];
    }
}

func test_capture_target_bubble[] {
    mut hub = event::dispatcher_new[];
    expr h = addr[hub];
    h.add_target[1, 0];
    h.add_target[2, 1];
    h.add_target[3, 2];
    h.listen[1, 9, true, 0, 1, record];
    h.listen[2, 9, true, 0, 2, record];
    h.listen[3, 9, true, 0, 3, record];
    h.listen[3, 9, false, 0, 4, record];
    h.listen[2, 9, false, 0, 5, record];
    h.listen[1, 9, false, 0, 6, record];
    set ORDER_N = 0;
    mut ev = event::event_new[9, 3, true, true];
    expr ep = addr[ev];
    test::check[h.dispatch[ep], "uncanceled event dispatch"];
    test::eq[ORDER_N, 6];
    test::eq[ORDER[0], 1]; test::eq[ORDER[1], 2]; test::eq[ORDER[2], 3];
    test::eq[ORDER[3], 4]; test::eq[ORDER[4], 5]; test::eq[ORDER[5], 6];
}

func test_stop_and_prevent[] {
    mut hub = event::dispatcher_new[];
    expr h = addr[hub];
    h.add_target[1, 0]; h.add_target[2, 1]; h.add_target[3, 2];
    h.listen[2, 7, true, 0, 2, stop_at_parent];
    h.listen[3, 7, true, 0, 3, record];
    h.listen[3, 7, false, 0, 4, prevent_at_target];
    set ORDER_N = 0;
    mut ev = event::event_new[7, 3, true, true];
    expr ep = addr[ev];
    test::check[h.dispatch[ep], "ancestor stop skips target and preserves default action"];
    test::eq[ORDER_N, 1];
    test::eq[ORDER[0], 2];
    test::check[!ep.default_prevented, "default remains available when target is skipped"];

    h.remove_listener[2, 7, 2];
    set ORDER_N = 0;
    mut ev2 = event::event_new[7, 3, true, true];
    expr ep2 = addr[ev2];
    test::check[!h.dispatch[ep2], "preventDefault cancels the default action"];
    test::eq[ORDER_N, 2];
    test::eq[ORDER[0], 3]; test::eq[ORDER[1], 4];
    test::check[ep2.default_prevented, "default prevented flag remains observable"];
}

func test_priority_order[] {
    mut hub = event::dispatcher_new[];
    expr h = addr[hub];
    h.add_target[1, 0];
    h.listen[1, 3, false, 1, 1, record];
    h.listen[1, 3, false, 9, 9, record];
    h.listen[1, 3, false, 3, 3, record];
    set ORDER_N = 0;
    mut ev = event::event_new[3, 1, false, false];
    expr ep = addr[ev];
    h.dispatch[ep];
    test::eq[ORDER_N, 3];
    test::eq[ORDER[0], 9]; test::eq[ORDER[1], 3]; test::eq[ORDER[2], 1];
}

func stop_immediate[context: i64, event_addr: i64] {
    @unsafe {
        expr ev = bitcast[event_addr, ptr[event::Event]];
        set ORDER[ORDER_N] = context;
        set ORDER_N += 1;
        ev.stop_immediate[];
    }
}

func test_stop_immediate[] {
    mut hub = event::dispatcher_new[];
    expr h = addr[hub];
    h.add_target[1, 0];
    h.listen[1, 4, true, 0, 1, stop_immediate];
    h.listen[1, 4, true, 0, 2, record];
    h.listen[1, 4, false, 0, 3, record];
    set ORDER_N = 0;
    mut ev = event::event_new[4, 1, false, true];
    expr ep = addr[ev];
    test::check[h.dispatch[ep], "stop-immediate does not itself cancel default"] ;
    test::eq[ORDER_N, 1];
    test::eq[ORDER[0], 1];
    test::check[ep.immediate_stopped, "immediate flag is visible after dispatch"] ;
}
