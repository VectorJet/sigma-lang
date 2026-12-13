/*
 * term/mouse — generic pointer hit testing, capture, dragging and clicks.
 *
 * Feed decoded term::input mouse records plus the previous layout tree. Hit
 * testing respects every ancestor clip rectangle and walks paint order from
 * front to back. A down captures its target until release, so drags and the
 * matching up keep their original target even when the pointer leaves it.
 */

mode[functional];

use[max, min from std::core::order];
use[term::input];
use[term::event];
use[term::layout];

const CLICK_WINDOW_MS: i64 = 500;

// Semantic events layered over term::input's raw button/motion reports.
const MOUSE_OVER: i64     = 6;
const MOUSE_OUT: i64      = 7;
const MOUSE_CLICK: i64    = 8;
const MOUSE_DRAG_END: i64 = 9;
const MOUSE_DROP: i64     = 10;

store MouseEvent {
    mut action:          i64;
    mut target:          i64;
    mut x:               i64;
    mut y:               i64;
    mut delta_x:         i64;
    mut delta_y:         i64;
    mut down_x:          i64;
    mut down_y:          i64;
    mut local_x:         i64;
    mut local_y:         i64;
    mut button:          i64;
    mut mods:            i64;
    mut wheel_x:         i64;
    mut wheel_y:         i64;
    mut click_count:     i64;
    mut previous_target: i64;
    mut hover_target:    i64;
    mut hover_changed:   bool;
    mut source_target:   i64;
    mut was_dragging:    bool;
    mut captured:        bool;
    mut inside:          bool;
}

store MouseState {
    mut x:                 i64;
    mut y:                 i64;
    mut hover_target:      i64;
    mut down_x:            i64;
    mut down_y:            i64;
    mut down_target:       i64;
    mut down_button:       i64;
    mut capture_target:    i64;
    mut dragging:          bool;
    mut last_click_target: i64;
    mut last_click_button: i64;
    mut last_click_ms:     i64;
    mut click_count:       i64;
}

private func rect_of[t: noescape ptr[layout::tree], id: i64, field: i64] return[i64] {
    if[id == 0] { return 0 - 1; };
    mut n: i64 = t.count - 1;
    limit[n >= 0][n -= 1] {
        if[t.get[n, layout::N_ID] == id] {
            if[field == 0] { return t.x[n]; };
            if[field == 1] { return t.y[n]; };
            if[field == 2] { return t.w[n]; };
            if[field == 3] { return t.h[n]; };
            return n;
        };
    };
    return 0 - 1;
}

private func visible_at[t: noescape ptr[layout::tree], n: i64, x: i64, y: i64] return[bool] {
    mut p = t.get[n, layout::N_PARENT];
    limit[p >= 0] {
        expr border = (t.get[p, layout::N_BORDER] >= 0) as i64;
        expr px     = t.x[p] + t.get[p, layout::N_PADL] + border;
        expr py     = t.y[p] + t.get[p, layout::N_PADT] + border;
        expr pw     = t.w[p] - t.get[p, layout::N_PADL] - t.get[p, layout::N_PADR] - 2 * border;
        expr ph     = t.h[p] - t.get[p, layout::N_PADT] - t.get[p, layout::N_PADB] - 2 * border;
        if[x < px || y < py || x >= px + pw || y >= py + ph] { return false; };
        set p = t.get[p, layout::N_PARENT];
    };
    return true;
}

func hit_test[t: noescape ptr[layout::tree], x: i64, y: i64] return[i64] {
    mut n = t.count - 1;
    limit[n >= 0][n -= 1] {
        expr id = t.get[n, layout::N_ID];
        if[id == 0] { continue; };
        if[x >= t.x[n] && y >= t.y[n] && x < t.x[n] + t.w[n] && y < t.y[n] + t.h[n] && visible_at[t, n, x, y]] {
            return id;
        };
    };
    return 0;
}

func state_new[] return[MouseState] {
    return MouseState[
        x = 0 - 1,
        y = 0 - 1,
        hover_target = 0,
        down_x = 0 - 1,
        down_y = 0 - 1,
        down_target = 0,
        down_button = input::MOUSE_NONE,
        capture_target = 0,
        dragging = false,
        last_click_target = 0,
        last_click_button = input::MOUSE_NONE,
        last_click_ms = 0 - 1,
        click_count = 0,
    ];
}

// Decode one input::KIND_MOUSE record. `wheel` is signed: negative is up,
// positive is down. Non-mouse actions may still update the pointer position.
func process[
    state: noescape ptr[MouseState],
    tree: noescape ptr[layout::tree],
    action: i64,
    button: i64,
    x: i64,
    y: i64,
    mods: i64,
    wheel: i64,
    now_ms: i64,
] return[MouseEvent] {
    @unsafe {
        mut delta_x: i64    = 0;
        mut delta_y: i64    = 0;
        expr previous_hover = state.hover_target;
        if[state.x >= 0 && state.y >= 0] {
            set delta_x = x - state.x;
            set delta_y = y - state.y;
        };
        set state.x            = x;
        set state.y            = y;
        expr actual            = hit_test[tree, x, y];
        set state.hover_target = actual;
        mut target             = actual;
        mut captured           = false;
        mut click: i64         = 0;
        mut is_inside          = actual != 0;
        mut was_dragging       = state.dragging;
        if[state.capture_target != 0 && action != input::MOUSE_DOWN && action != input::MOUSE_SCROLL] {
            set target   = state.capture_target;
            set captured = true;
            expr rx      = rect_of[tree, target, 0];
            expr ry      = rect_of[tree, target, 1];
            expr rw      = rect_of[tree, target, 2];
            expr rh      = rect_of[tree, target, 3];
            expr index   = rect_of[tree, target, 4];
            set is_inside = x >= rx && y >= ry && x < rx + rw && y < ry + rh && index >= 0 && visible_at[
                tree,
                index,
                x,
                y,
            ];
        };
        if[action == input::MOUSE_DOWN] {
            set state.down_x         = x;
            set state.down_y         = y;
            set state.down_target    = actual;
            set state.down_button    = button;
            set state.capture_target = actual;
            set state.dragging       = false;
            set target               = actual;
        } elif[action == input::MOUSE_DRAG] {
            if[state.capture_target != 0] {
                set state.dragging = true;
                set was_dragging   = true;
                set target         = state.capture_target;
                set captured       = true;
            };
        } elif[action == input::MOUSE_UP] {
            if[state.capture_target != 0] {
                set target   = state.capture_target;
                set captured = true;
                if[actual == state.down_target && button == state.down_button] {
                    if[state.last_click_target == actual && state.last_click_button == button && now_ms - state.last_click_ms <= CLICK_WINDOW_MS] {
                        set state.click_count = min[state.click_count + 1, 3];
                    } else {
                        set state.click_count = 1;
                    };
                    set state.last_click_target = actual;
                    set state.last_click_button = button;
                    set state.last_click_ms     = now_ms;
                    set click                   = state.click_count;
                } else {
                    set state.click_count       = 0;
                    set state.last_click_target = 0;
                };
            };
            set state.capture_target = 0;
            set state.dragging       = false;
        } elif[action == input::MOUSE_SCROLL] {
            set target = actual;
        };
        expr rx     = rect_of[tree, target, 0];
        expr ry     = rect_of[tree, target, 1];
        mut lx: i64 = 0 - 1;
        mut ly: i64 = 0 - 1;
        if[rx >= 0 && ry >= 0] {
            set lx = x - rx;
            set ly = y - ry;
        };
        return MouseEvent[
            action = action,
            target = target,
            x = x,
            y = y,
            delta_x = delta_x,
            delta_y = delta_y,
            down_x = state.down_x,
            down_y = state.down_y,
            local_x = lx,
            local_y = ly,
            button = button,
            mods = mods,
            wheel_x = 0,
            wheel_y = wheel,
            click_count = click,
            previous_target = previous_hover,
            hover_target = actual,
            hover_changed = previous_hover != actual,
            source_target = target,
            was_dragging = was_dragging,
            captured = captured,
            inside = is_inside,
        ];
    }
}

// Dispatch a decoded mouse event through the generic event tree. Listener
// callbacks can inspect Event.payload as a borrowed MouseEvent pointer; the
// pointer is valid only for this synchronous dispatch.
func dispatch_to[d: noescape ptr[event::Dispatcher], me: noescape ptr[MouseEvent]] return[bool] {
    mut ev  = event::event_new[me.action, me.target, true, true];
    expr ep = addr[ev];
    @unsafe { ep.set_payload[bitcast[me, i64]]; }
    return d.dispatch[ep];
}

/*
 * Dispatch hover transitions around the raw event, then synthesize click,
 * drag-end and drop signals. `source_target` remains the captured widget when
 * a drop is delivered to a different target. Every payload is borrowed only
 * for its synchronous callback, just like dispatch_to[].
 */
func dispatch_events[d: noescape ptr[event::Dispatcher], me: noescape ptr[MouseEvent]] return[bool] {
    mut allowed = true;
    if[me.hover_changed && me.previous_target != 0] {
        mut out        = deref[me];
        set out.action = MOUSE_OUT;
        set out.target = me.previous_target;
        if[!dispatch_to[d, addr[out]]] { set allowed = false; };
    };
    if[me.hover_changed && me.hover_target != 0] {
        mut entered        = deref[me];
        set entered.action = MOUSE_OVER;
        set entered.target = me.hover_target;
        if[!dispatch_to[d, addr[entered]]] { set allowed = false; };
    };
    if[me.target != 0] {
        if[!dispatch_to[d, me]] { set allowed = false; };
    };
    if[me.action == input::MOUSE_UP && me.click_count > 0 && !me.was_dragging && me.target != 0] {
        mut click        = deref[me];
        set click.action = MOUSE_CLICK;
        if[!dispatch_to[d, addr[click]]] { set allowed = false; };
    };
    if[me.action == input::MOUSE_UP && me.was_dragging] {
        if[me.target != 0] {
            mut ended        = deref[me];
            set ended.action = MOUSE_DRAG_END;
            if[!dispatch_to[d, addr[ended]]] { set allowed = false; };
        };
        if[me.hover_target != 0] {
            mut drop               = deref[me];
            set drop.action        = MOUSE_DROP;
            set drop.target        = me.hover_target;
            set drop.source_target = me.target;
            if[!dispatch_to[d, addr[drop]]] { set allowed = false; };
        };
    };
    return allowed;
}

func event_new[] return[MouseEvent] {
    return MouseEvent[
        action = 0,
        target = 0,
        x = 0 - 1,
        y = 0 - 1,
        delta_x = 0,
        delta_y = 0,
        down_x = 0 - 1,
        down_y = 0 - 1,
        local_x = 0 - 1,
        local_y = 0 - 1,
        button = input::MOUSE_NONE,
        mods = 0,
        wheel_x = 0,
        wheel_y = 0,
        click_count = 0,
        previous_target = 0,
        hover_target = 0,
        hover_changed = false,
        source_target = 0,
        was_dragging = false,
        captured = false,
        inside = false,
    ];
}
