// The top-down overworld controller: map collision, blocked turns, D-pad
// priority, smooth tile steps, speed clamping and event lookup.
use[gba::regs];
use[gba::tile];
use[gba::input];
use[gba::tileset];
use[gba::map];
use[gba::overworld];

const RES: u32 = 33554432;

mut g_gfx: array[u32, 8];
mut g_mts: array[u16, 12];
mut g_attrs: array[u32, 3];
mut g_grid: array[u16, 4];
mut g_layers: array[map::map_layer, 1];
mut g_warps: array[map::warp, 1];
mut g_triggers: array[map::trigger_event, 1];
mut g_objects: array[map::object_event, 1];
mut g_map: map::game_map;
mut g_ts: tileset::tileset;

func result[i: u32, v: u32] {
    regs::write32[RES + i * 4, v];
}

func main[] {
    @unsafe {
        set g_ts = tileset::tileset_new[
            bitcast[addr[g_gfx[0]], u32], 8,
            bitcast[addr[g_mts[0]], u32], 3,
            bitcast[addr[g_attrs[0]], u32]];
    };
    tileset::define[g_ts, 1, 0, 0, 0, 0];
    tileset::define[g_ts, 2, 0, 0, 0, 0];
    tileset::define_attribute[g_ts, 1, 1, 0, 0, 0]; // wall
    tileset::define_attribute[g_ts, 2, 0, 0, 0, 0]; // floor

    // (0,0) floor, (1,0) wall; the bottom row is walkable.
    set g_grid[0] = 2;
    set g_grid[1] = 1;
    set g_grid[2] = 2;
    set g_grid[3] = 2;
    mut layer = map::layer_new[0, 0, 0, 24, tile::SIZE_32X32, tile::BPP_4, g_ts, 0];
    @unsafe {
        set layer = map::layer_new[0, 0, 0, 24, tile::SIZE_32X32, tile::BPP_4, g_ts,
            bitcast[addr[g_grid[0]], u32]];
        set g_layers[0] = layer;
        set g_map = map::map_new[2, 2, 1, bitcast[addr[g_layers[0]], u32]];
    };
    set g_warps[0] = map::warp_new[0, 0, 7, 32, 48, 0];
    set g_triggers[0] = map::trigger_new[0, 0, 16, 16, 9, 0];
    set g_objects[0] = map::object_new[5, 0, 16, 2, 11, 0, 1];
    @unsafe {
        set g_map = map::with_warps[g_map, bitcast[addr[g_warps[0]], u32], 1];
        set g_map = map::with_triggers[g_map, bitcast[addr[g_triggers[0]], u32], 1];
        set g_map = map::with_objects[g_map, bitcast[addr[g_objects[0]], u32], 1];
    };

    mut p = overworld::with_speed[overworld::new[0, 0], 8];
    result[0, overworld::object_ahead[p, g_map] as u32];
    result[1, overworld::trigger_here[p, g_map] as u32];
    result[2, overworld::warp_here[p, g_map] as u32];
    result[3, map::collision_at[g_map, 0, 0 - 8, 8] as u32]; // outside west edge

    // Negative pixel coordinates must floor to cell -1, not truncate to cell 0.
    set p = overworld::request_step[p, g_map, 0, overworld::FACE_LEFT];
    result[4, p.x as u32];
    result[5, p.y as u32];
    result[6, p.moving as u32];
    result[7, p.facing];

    // The wall to the right blocks movement but the character turns right.
    set p = overworld::request_step[p, g_map, 0, overworld::FACE_RIGHT];
    result[8, p.x as u32];
    result[9, p.facing];
    result[10, p.moving as u32];

    // Down wins over Right when both D-pad directions are held.
    set p = overworld::request_keys[p, g_map, 0, input::KEY_DOWN | input::KEY_RIGHT];
    result[11, p.facing];
    result[12, p.moving as u32];
    set p = overworld::tick[p];
    result[13, p.y as u32];
    result[14, p.moving as u32];
    set p = overworld::tick[p];
    result[15, p.y as u32];
    result[16, p.moving as u32];

    // The bottom-right floor cell is walkable; speed 8 finishes in two ticks.
    set p = overworld::request_step[p, g_map, 0, overworld::FACE_RIGHT];
    set p = overworld::tick[p];
    result[17, p.x as u32];
    set p = overworld::tick[p];
    result[18, p.x as u32];
    result[19, p.moving as u32];

    // A request during movement is ignored. Speeds clamp to 16, so 99 finishes
    // one tile in a single tick without overshooting.
    set p = overworld::request_step[p, g_map, 0, overworld::FACE_UP]; // blocked by wall
    set p = overworld::with_speed[p, 99];
    result[20, p.speed];
    set p = overworld::request_step[p, g_map, 0, overworld::FACE_LEFT];
    set p = overworld::tick[p];
    result[21, p.x as u32];
    result[22, p.moving as u32];
}
