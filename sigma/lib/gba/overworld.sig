/*
 * gba/overworld — grid-stepped movement and interaction for top-down maps.
 *
 * A mover is a small value type: keep it in a mutable game variable and replace
 * it with the result of request_keys[] / tick[] each frame. Coordinates are the
 * top-left of a 16x16 metatile-sized footprint. The map's collision attribute
 * is checked at the destination cell before a step begins.
 *
 *   mut player = overworld::new[32, 48];
 *   actor::set_y_sort[true];
 *   limit[1 == 1] {
 *       set player = overworld::request_keys[player, world, 0, input::held[]];
 *       set player = overworld::tick[player];
 *       overworld::sync_actor[player, hero_actor];
 *       actor::frame[];
 *   };
 *
 * A blocked move still turns the character to face that direction. Movement is
 * cardinal (no diagonal steps), rejects unaligned starting positions, and never
 * overshoots a destination even when speed does not divide the tile size.
 */

use[gba::input];
use[gba::map];
use[gba::actor];

const TILE: i32 = 16;

const FACE_DOWN: u32  = 0;
const FACE_UP: u32    = 1;
const FACE_LEFT: u32  = 2;
const FACE_RIGHT: u32 = 3;

store mover {
    x:        i32;
    y:        i32;
    target_x: i32;
    target_y: i32;
    speed:    u32; // pixels per tick, 1..16
    facing:   u32; // FACE_DOWN / FACE_UP / FACE_LEFT / FACE_RIGHT
    moving:   bool;
}

func new[x: i32, y: i32] return[mover] {
    return mover[x = x, y = y, target_x = x, target_y = y, speed = 2, facing = FACE_DOWN, moving = false];
}

func with_speed[p: mover, speed: u32] return[mover] {
    mut v: u32 = speed;
    if[v < 1] { set v = 1; };
    if[v > 16] { set v = 16; };
    return mover[
        x = p.x,
        y = p.y,
        target_x = p.target_x,
        target_y = p.target_y,
        speed = v,
        facing = p.facing,
        moving = p.moving,
    ];
}

func facing_x[facing: u32] return[i32] {
    if[facing == FACE_LEFT] { return 0 - 1; };
    if[facing == FACE_RIGHT] { return 1; };
    return 0;
}

func facing_y[facing: u32] return[i32] {
    if[facing == FACE_UP] { return 0 - 1; };
    if[facing == FACE_DOWN] { return 1; };
    return 0;
}

func is_moving[p: mover] return[bool] { return p.moving; }
func is_aligned[p: mover] return[bool] { return (p.x % TILE) == 0 && (p.y % TILE) == 0; }

// Turn toward `direction`, then begin a one-metatile step if the destination
// cell is walkable. Collision code 0 means walkable; all other codes (including
// the map's out-of-bounds sentinel) block movement.
func request_step[p: mover, world: map::game_map, layer: u32, direction: u32] return[mover] {
    if[p.moving || direction > FACE_RIGHT] {
        return p;
    };
    if[!is_aligned[p]] {
        return mover[
            x = p.x,
            y = p.y,
            target_x = p.x,
            target_y = p.y,
            speed = p.speed,
            facing = direction,
            moving = false,
        ];
    };
    expr tx: i32 = p.x + facing_x[direction] * TILE;
    expr ty: i32 = p.y + facing_y[direction] * TILE;
    if[map::collision_at[world, layer, tx + 8, ty + 8] != 0] {
        return mover[
            x = p.x,
            y = p.y,
            target_x = p.x,
            target_y = p.y,
            speed = p.speed,
            facing = direction,
            moving = false,
        ];
    };
    return mover[x = p.x, y = p.y, target_x = tx, target_y = ty, speed = p.speed, facing = direction, moving = true];
}

// Sample the GBA D-pad. When more than one direction is held, priority is
// Up, Down, Left, Right; diagonal movement is intentionally not generated.
func request_keys[p: mover, world: map::game_map, layer: u32, keys: u16] return[mover] {
    if[(keys & input::KEY_UP) != 0] {
        return request_step[p, world, layer, FACE_UP];
    };
    if[(keys & input::KEY_DOWN) != 0] {
        return request_step[p, world, layer, FACE_DOWN];
    };
    if[(keys & input::KEY_LEFT) != 0] {
        return request_step[p, world, layer, FACE_LEFT];
    };
    if[(keys & input::KEY_RIGHT) != 0] {
        return request_step[p, world, layer, FACE_RIGHT];
    };
    return p;
}

// Advance by at most `speed` pixels. The final tick snaps exactly to the cell
// boundary; callers can start another step on the next frame.
func tick[p: mover] return[mover] {
    if[!p.moving] {
        return p;
    };
    mut x: i32       = p.x;
    mut y: i32       = p.y;
    expr stride: i32 = p.speed as i32;
    if[p.target_x > p.x] {
        set x = p.x + stride;
        if[x > p.target_x] { set x = p.target_x; };
    } elif[p.target_x < p.x] {
        set x = p.x - stride;
        if[x < p.target_x] { set x = p.target_x; };
    };
    if[p.target_y > p.y] {
        set y = p.y + stride;
        if[y > p.target_y] { set y = p.target_y; };
    } elif[p.target_y < p.y] {
        set y = p.y - stride;
        if[y < p.target_y] { set y = p.target_y; };
    };
    return mover[
        x = x,
        y = y,
        target_x = p.target_x,
        target_y = p.target_y,
        speed = p.speed,
        facing = p.facing,
        moving = (x != p.target_x) || (y != p.target_y),
    ];
}

// Copy the logical position to an actor managed by gba::actor.
func sync_actor[p: mover, actor_handle: i32] {
    actor::set_pos[actor_handle, p.x, p.y];
}

// The object directly in front of the mover, or -1. Use this after the player
// presses A to start a talk/interact script.
func object_ahead[p: mover, world: map::game_map] return[i32] {
    return map::find_object[world, p.x + 8 + facing_x[p.facing] * TILE, p.y + 8 + facing_y[p.facing] * TILE];
}

// Events occupying the mover's current cell, or -1 when absent.
func trigger_here[p: mover, world: map::game_map] return[i32] {
    return map::find_trigger[world, p.x + 8, p.y + 8];
}

func warp_here[p: mover, world: map::game_map] return[i32] {
    return map::find_warp[world, p.x + 8, p.y + 8];
}
