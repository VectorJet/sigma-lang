/*
 * gba/camera — world coordinates and screen coordinates.
 *
 * The world is measured in pixels; the camera is the world-space point shown
 * at the top-left of the 240x160 screen. Converting between the two is a
 * subtraction: screen = world - camera. The camera is clamped to the map
 * bounds so it never shows space outside the world, and follow[] centers it on
 * a target (a player object, usually) with the same clamp.
 *
 *   mut cam = camera::new[0, 0, 240, 160, map_w_px, map_h_px];
 *   set cam = camera::follow[cam, player_x, player_y];
 *   expr sx = camera::screen_x[cam, player_x];       // draw position
 */

use[clamp from std::core::order];

store camera {
    x:       i32; // world x shown at screen x = 0
    y:       i32; // world y shown at screen y = 0
    view_w:  u32; // viewport width in pixels (240 on the GBA)
    view_h:  u32; // viewport height in pixels (160 on the GBA)
    world_w: u32; // world width in pixels
    world_h: u32; // world height in pixels
}

func new[x: i32, y: i32, view_w: u32, view_h: u32, world_w: u32, world_h: u32] return[camera] {
    return camera[x = x, y = y, view_w = view_w, view_h = view_h, world_w = world_w, world_h = world_h];
}

// the greatest camera x/y that still keeps the viewport inside the world
func max_x[c: camera] return[i32] {
    if[c.world_w <= c.view_w] {
        return 0;
    };
    return (c.world_w - c.view_w) as i32;
}

func max_y[c: camera] return[i32] {
    if[c.world_h <= c.view_h] {
        return 0;
    };
    return (c.world_h - c.view_h) as i32;
}

// a camera at (x, y), clamped to the world
func at[c: camera, x: i32, y: i32] return[camera] {
    return camera[
        x = clamp[x, 0, max_x[c]],
        y = clamp[y, 0, max_y[c]],
        view_w = c.view_w,
        view_h = c.view_h,
        world_w = c.world_w,
        world_h = c.world_h,
    ];
}

// move by a world-space delta
func move[c: camera, dx: i32, dy: i32] return[camera] {
    return at[c, c.x + dx, c.y + dy];
}

// center the viewport on a world point
func follow[c: camera, world_x: i32, world_y: i32] return[camera] {
    return at[c, world_x - (c.view_w / 2) as i32, world_y - (c.view_h / 2) as i32];
}

func left[c: camera] return[i32] { return c.x; }
func top[c: camera] return[i32] { return c.y; }
func right[c: camera] return[i32] { return c.x + c.view_w as i32; }
func bottom[c: camera] return[i32] { return c.y + c.view_h as i32; }

// world point -> screen point
func screen_x[c: camera, world_x: i32] return[i32] {
    return world_x - c.x;
}

func screen_y[c: camera, world_y: i32] return[i32] {
    return world_y - c.y;
}

// screen point -> world point
func world_x[c: camera, screen_x: i32] return[i32] {
    return screen_x + c.x;
}

func world_y[c: camera, screen_y: i32] return[i32] {
    return screen_y + c.y;
}

// should a (w x h) world-space box be drawn?
func visible[c: camera, x: i32, y: i32, w: i32, h: i32] return[bool] {
    return x < c.x + c.view_w as i32 && x + w > c.x &&
        y < c.y + c.view_h as i32 && y + h > c.y;
}

// should a world-space point be drawn?
func visible_point[c: camera, x: i32, y: i32] return[bool] {
    return x >= c.x && x < c.x + c.view_w as i32 &&
        y >= c.y && y < c.y + c.view_h as i32;
}

// the metatile (16x16) containing a world point
func metatile_x[c: camera, world_x: i32] return[i32] {
    return world_x / 16;
}

func metatile_y[c: camera, world_y: i32] return[i32] {
    return world_y / 16;
}
