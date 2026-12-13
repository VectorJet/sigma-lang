/*
 * term/scroll — clamped scroll axes, viewport reveal, scrollbars and inertia.
 * A ScrollAxis is independent of any widget tree. Applications attach it to
 * document editors, log panels, virtual lists or terminal views. Thumb
 * geometry follows content/viewport proportions and is draggable.
 */
mode[functional];
use[max, min from std::core::order];
use[term::screen];

const FRICTION_PERMILLE: i64 = 820;
const VELOCITY_STOP: i64     = 1;

store ScrollAxis {
    mut content:    i64;
    mut viewport:   i64;
    mut offset:     i64;
    mut velocity:   i64; // fixed-point thousandths of a cell per tick
    mut dragging:   bool;
    mut drag_grab:  i64;
    mut drag_track: i64;
    mut drag_thumb: i64;

    op max_offset[self: noescape ptr[ScrollAxis]] return[i64] {
        return max[self.content - self.viewport, 0];
    }

    op clamp[self: noescape ptr[ScrollAxis], value: i64] return[i64] {
        return min[max[value, 0], self.max_offset[]];
    }

    op set_extents[self: noescape ptr[ScrollAxis], content: i64, viewport: i64] {
        set self.content  = max[content, 0];
        set self.viewport = max[viewport, 0];
        set self.offset   = self.clamp[self.offset];
        if[self.content <= self.viewport] { set self.velocity = 0; };
    }

    op set_offset[self: noescape ptr[ScrollAxis], value: i64] {
        set self.offset   = self.clamp[value];
        set self.velocity = 0;
    }

    op scroll_by[self: noescape ptr[ScrollAxis], delta: i64] {
        set self.offset   = self.clamp[self.offset + delta];
        set self.velocity = 0;
    }

    op page[self: noescape ptr[ScrollAxis], pages: i64] {
        self.scroll_by[max[self.viewport - 1, 1] * pages];
    }

    op home[self: noescape ptr[ScrollAxis]] {
        set self.offset   = 0;
        set self.velocity = 0;
    }

    op end[self: noescape ptr[ScrollAxis]] {
        set self.offset   = self.max_offset[];
        set self.velocity = 0;
    }

    // Reveal [first,last) in the viewport with an optional margin.
    op reveal[self: noescape ptr[ScrollAxis], first: i64, last: i64, margin: i64] {
        expr pad = min[max[margin, 0], self.viewport / 2];
        if[first < self.offset + pad] {
            set self.offset = self.clamp[max[first - pad, 0]];
        } elif[last > self.offset + self.viewport - pad] {
            set self.offset = self.clamp[last - self.viewport + pad];
        };
        set self.velocity = 0;
    }

    op fling[self: noescape ptr[ScrollAxis], velocity: i64] {
        set self.velocity = velocity;
    }

    op tick[self: noescape ptr[ScrollAxis]] return[bool] {
        if[self.velocity == 0] { return false; };
        mut delta = self.velocity / 1000;
        if[delta == 0] {
            if[self.velocity > 0] { set delta = 1; } else { set delta = 0 - 1; };
        };
        expr previous   = self.offset;
        set self.offset = self.clamp[self.offset + delta];
        if[self.offset == previous] {
            set self.velocity = 0;
            return false;
        };
        set self.velocity = self.velocity * FRICTION_PERMILLE / 1000;
        if[self.velocity < VELOCITY_STOP && self.velocity > 0 - VELOCITY_STOP] {
            set self.velocity = 0;
        };
        return self.velocity != 0;
    }

    op thumb_size[self: noescape ptr[ScrollAxis], track: i64, min_size: i64] return[i64] {
        if[track <= 0] { return 0; };
        if[self.content <= 0 || self.content <= self.viewport] { return track; };
        return min[track, max[min_size, track * self.viewport / self.content]];
    }

    op thumb_start[self: noescape ptr[ScrollAxis], track: i64, min_size: i64] return[i64] {
        expr thumb = self.thumb_size[track, min_size];
        expr range = track - thumb;
        expr most  = self.max_offset[];
        if[range <= 0 || most <= 0] { return 0; };
        return range * self.offset / most;
    }

    // Clicking outside the thumb pages; dragging the thumb maps its leading
    // edge to the scroll offset while preserving the original grab position.
    op begin_drag[self: noescape ptr[ScrollAxis], position: i64, track: i64, min_size: i64] {
        expr thumb = self.thumb_size[track, min_size];
        mut start  = self.thumb_start[track, min_size];
        if[track <= 0 || thumb <= 0 || thumb >= track] {
            set self.dragging = false;
            return;
        };
        if[position < start || position >= start + thumb] {
            if[position < start] { self.page[0 - 1]; } else { self.page[1]; };
            set self.dragging   = false;
            set self.drag_grab  = 0;
            set self.drag_track = 0;
            set self.drag_thumb = 0;
            return;
        };
        set self.dragging   = true;
        set self.drag_grab  = min[max[position - start, 0], max[thumb - 1, 0]];
        set self.drag_track = track;
        set self.drag_thumb = thumb;
        set self.velocity   = 0;
    }

    op drag_to[self: noescape ptr[ScrollAxis], position: i64] {
        if[!self.dragging] { return; };
        expr range     = max[self.drag_track - self.drag_thumb, 0];
        expr track_pos = min[max[position - self.drag_grab, 0], range];
        expr most      = self.max_offset[];
        if[range > 0] { set self.offset = self.clamp[track_pos * most / range]; };
    }

    op end_drag[self: noescape ptr[ScrollAxis]] {
        set self.dragging   = false;
        set self.drag_grab  = 0;
        set self.drag_track = 0;
        set self.drag_thumb = 0;
    }
}

store ScrollView {
    mut horizontal: ScrollAxis;
    mut vertical:   ScrollAxis;

    op set_extents[
        self: noescape ptr[ScrollView],
        content_width: i64,
        content_height: i64,
        viewport_width: i64,
        viewport_height: i64,
    ] {
        self.horizontal.set_extents[content_width, viewport_width];
        self.vertical.set_extents[content_height, viewport_height];
    }

    op scroll_by[self: noescape ptr[ScrollView], dx: i64, dy: i64] {
        self.horizontal.scroll_by[dx];
        self.vertical.scroll_by[dy];
    }

    op reveal[
        self: noescape ptr[ScrollView],
        x: i64,
        y: i64,
        width: i64,
        height: i64,
        margin: i64,
    ] {
        self.horizontal.reveal[x, x + width, margin];
        self.vertical.reveal[y, y + height, margin];
    }

    op tick[self: noescape ptr[ScrollView]] return[bool] {
        expr hx = self.horizontal.tick[];
        expr vy = self.vertical.tick[];
        return hx || vy;
    }

    op draw_bars[
        self: noescape ptr[ScrollView],
        dst: noescape ptr[screen::buffer],
        x: i64,
        y: i64,
        width: i64,
        height: i64,
        fg: i64,
        bg: i64,
        thumb_fg: i64,
    ] {
        expr has_vertical    = self.vertical.max_offset[] > 0;
        expr has_horizontal  = self.horizontal.max_offset[] > 0;
        mut vertical_track   = height;
        mut horizontal_track = width;
        if[has_horizontal] { set vertical_track = max[height - 1, 0]; };
        if[has_vertical] { set horizontal_track = max[width - 1, 0]; };
        if[has_vertical && vertical_track > 0] {
            draw_bar[addr[self.vertical], dst, x + width - 1, y, vertical_track, true, fg, bg, thumb_fg];
        };
        if[has_horizontal && horizontal_track > 0] {
            draw_bar[addr[self.horizontal], dst, x, y + height - 1, horizontal_track, false, fg, bg, thumb_fg];
        };
        if[has_vertical && has_horizontal && width > 0 && height > 0] {
            dst.cell[x + width - 1, y + height - 1, 9532, fg, bg, 0];
        };
    }
}

// Draws a scrollbar into a screen buffer. `track` is the size along its axis.
func draw_bar[
    axis: noescape ptr[ScrollAxis],
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    track: i64,
    vertical: bool,
    fg: i64,
    bg: i64,
    thumb_fg: i64,
] {
    expr thumb = axis.thumb_size[track, 2];
    expr start = axis.thumb_start[track, 2];
    mut i: i64 = 0;
    limit[i < track][i += 1] {
        mut ch: i64 = 9472;
        mut color   = fg;
        if[vertical] { set ch = 9474; };
        if[i >= start && i < start + thumb] {
            set ch    = 9608;
            set color = thumb_fg;
        };
        if[vertical] {
            dst.cell[x, y + i, ch, color, bg, 0];
        } else {
            dst.cell[x + i, y, ch, color, bg, 0];
        };
    };
}

func view_new[content_width: i64, content_height: i64, viewport_width: i64, viewport_height: i64] return[ScrollView] {
    return ScrollView[
        horizontal = axis_new[content_width, viewport_width],
        vertical = axis_new[content_height, viewport_height],
    ];
}

func axis_new[content: i64, viewport: i64] return[ScrollAxis] {
    return ScrollAxis[
        content = max[content, 0],
        viewport = max[viewport, 0],
        offset = 0,
        velocity = 0,
        dragging = false,
        drag_grab = 0,
        drag_track = 0,
        drag_thumb = 0,
    ];
}
