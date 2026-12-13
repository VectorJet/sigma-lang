// The map model end to end: flexible BG screen sizes and 64x64 hardware maps,
// a tileset of 8x8 graphics with 16x16 metatiles and attributes, two map
// layers, a camera in world/screen coordinates, chunk streaming, and map
// events (warps, triggers, objects, scripts).
//
// Results are written as u32 words at EWRAM; test_gba.sh checks them.
use[gba];
use[gba::tile];
use[gba::tileset];
use[gba::camera];
use[gba::map];

const RES: u32 = 33554432;          // EWRAM

// 16 hardware tiles: tile 0 clear, tile 1 solid colour 1, tile 2 checker
// colour 2, tile 3 stripes colour 3, tile 4 colour 1 with a corner, ...
mut g_gfx: array[u32, 128];
mut g_mts: array[u16, 32];     // 8 metatiles x 4 entries
mut g_attrs: array[u32, 8];
mut g_grid0: array[u16, 1024]; // 32 x 32 metatiles = 512 x 512 px
mut g_grid1: array[u16, 1024];
mut g_layers: array[map::map_layer, 2];
mut g_warps: array[map::warp, 1];
mut g_triggers: array[map::trigger_event, 1];
mut g_objects: array[map::object_event, 1];
mut g_scripts: array[map::map_script, 3];

mut g_ts: tileset::tileset;
mut g_map: map::game_map;
mut g_ran: u32 = 0;

func runner[s: u32] return[bool] {
    set g_ran = g_ran * 10 + s;
    return true;
}

func write_result[i: u32, v: u32] {
    gba::write32[RES + i * 4, v];
}

func main[] {
    // ── 8x8 graphics ─────────────────────────────────────────────────────
    limit[t = 0][t < 16][t += 1] {
        mut colour: u32 = (((t % 4) + 1) % 4) as u32;
        limit[r = 0][r < 8][r += 1] {
            set g_gfx[t * 8 + r] = colour * 286331153;
        };
    };
    tile::color[1, gba::rgb[31, 0, 0]];
    tile::color[2, gba::rgb[0, 31, 0]];
    tile::color[3, gba::rgb[0, 0, 31]];
    tile::color[17, gba::rgb[31, 31, 31]];

    // tileset and metatiles: 1 = grass (solid), 2 = path (two tile rows),
    // 3 = water (one mirrored/palette-1 tile); 4 = a second-layer marker
    @unsafe {
        set g_ts = tileset::tileset_new[
            bitcast[addr[g_gfx[0]], u32], 16,
            bitcast[addr[g_mts[0]], u32], 8,
            bitcast[addr[g_attrs[0]], u32]];
    };
    tileset::define[g_ts, 1, 1, 1, 1, 1];
    tileset::define[g_ts, 2, 2, 2, 3, 3];
    tileset::define[g_ts, 3,
        tileset::hardware_entry[4, 1, true, true],
        tileset::hardware_entry[4, 1, true, true],
        tileset::hardware_entry[4, 1, true, true],
        tileset::hardware_entry[4, 1, true, true]];
    tileset::define[g_ts, 4, 5, 6, 7, 8];
    tileset::define_attribute[g_ts, 1, 1, 2, 3, tileset::render[0, 1, false]];
    tileset::define_attribute[g_ts, 2, 0, 4, 0, tileset::render[0, 2, false]];
    tileset::define_attribute[g_ts, 3, 2, 1, 7, tileset::render[1, 0, true]];

    // ── map grids: layer 0 mostly grass, one path cell at (8, 4) ─────────
    limit[y = 0][y < 32][y += 1] {
        limit[x = 0][x < 32][x += 1] {
            set g_grid0[y * 32 + x] = 1;
            set g_grid1[y * 32 + x] = 0;
        };
    };
    set g_grid0[4 * 32 + 8] = 2;
    set g_grid1[4 * 32 + 8] = 4;

    mut l0 = map::layer_new[0, 1, 0, 24, tile::SIZE_64X64, tile::BPP_4, g_ts, 0];
    mut l1 = map::layer_new[1, 2, 0, 28, tile::SIZE_64X64, tile::BPP_4, g_ts, 0];
    @unsafe {
        set l0 = map::layer_new[0, 1, 0, 24, tile::SIZE_64X64, tile::BPP_4, g_ts,
            bitcast[addr[g_grid0[0]], u32]];
        set l1 = map::layer_new[1, 2, 0, 28, tile::SIZE_64X64, tile::BPP_4, g_ts,
            bitcast[addr[g_grid1[0]], u32]];
    };
    set g_layers[0] = l0;
    set g_layers[1] = l1;

    @unsafe {
        set g_map = map::map_new[32, 32, 2, bitcast[addr[g_layers[0]], u32]];
    };

    // ── events and map scripts ───────────────────────────────────────────
    set g_warps[0] = map::warp_new[112, 48, 7, 32, 64, 1];
    set g_triggers[0] = map::trigger_new[200, 80, 32, 32, 9, 0];
    set g_objects[0] = map::object_new[5, 300, 100, 2, 11, 3, 1];
    set g_scripts[0] = map::script_new[map::ON_LOAD, 42];
    set g_scripts[1] = map::script_new[map::ON_FRAME, 43];
    set g_scripts[2] = map::script_new[map::ON_TRIGGER, 44];
    @unsafe {
        set g_map = map::with_warps[g_map, bitcast[addr[g_warps[0]], u32], 1];
        set g_map = map::with_triggers[g_map, bitcast[addr[g_triggers[0]], u32], 1];
        set g_map = map::with_objects[g_map, bitcast[addr[g_objects[0]], u32], 1];
        set g_map = map::with_scripts[g_map, bitcast[addr[g_scripts[0]], u32], 3];
    };

    // ── low-level tile hardware ──────────────────────────────────────────
    // priority 2, char block 1, screen block 28, 64x64, 4bpp
    write_result[0, tile::control[2, 1, 28, tile::SIZE_64X64, tile::BPP_4] as u32];
    // priority 0, char block 0, screen block 31, 64x32, 8bpp
    write_result[1, tile::control[0, 0, 31, tile::SIZE_64X32, tile::BPP_8] as u32];
    write_result[2, tile::size_bits[64, 32] as u32];
    // a 64x32 map is two screen blocks side by side; (33, 1) is block 1
    write_result[3, tile::map_offset[64, 32, 33, 1]];
    // a 64x64 map is four blocks in 2x2 order; (33, 33) is the last block
    write_result[4, tile::map_offset[64, 64, 33, 33]];
    tile::put_at[tile::screen_block[31], 64, 32, 63, 31,
        tile::entry[77, 3, true, false]];
    write_result[5, tile::get_at[tile::screen_block[31], 64, 32, 63, 31] as u32];

    // ── metatiles and attributes ─────────────────────────────────────────
    write_result[6, tileset::tile_number[g_ts, 2, tileset::TOP_LEFT]];
    write_result[7, tileset::palette[g_ts, 3, tileset::BOTTOM_RIGHT] as u32];
    write_result[8, tileset::collision[g_ts, 1] as u32];
    write_result[9, tileset::terrain[g_ts, 1] as u32];
    write_result[10, tileset::encounter[g_ts, 1] as u32];
    write_result[11, tileset::render_layer[g_ts, 3]];
    write_result[12, tileset::render_priority[g_ts, 1]];
    write_result[13, tileset::render_above_objects[g_ts, 3] as u32];
    write_result[14, tileset::solid[g_ts, 1] as u32];
    write_result[15, tileset::solid[g_ts, 2] as u32];

    // ── camera world <-> screen, follow and clamp ───────────────────────
    expr cam = camera::new[100, 50, 240, 160, 512, 512];
    write_result[16, camera::screen_x[cam, 160] as u32];
    write_result[17, camera::world_x[cam, 10] as u32];
    write_result[18, camera::follow[cam, 256, 256].x as u32];
    write_result[19, camera::follow[cam, 256, 256].y as u32];
    write_result[20, camera::move[cam, 0 - 1000, 0 - 1000].x as u32];
    write_result[21, camera::max_x[cam] as u32];
    write_result[22, camera::visible_point[cam, 100, 50] as u32];
    write_result[23, camera::visible_point[cam, 340, 50] as u32];

    // ── map load, streaming and hardware map contents ────────────────────
    map::load[g_map];
    write_result[24, gba::read16[gba::IO + 8] as u32];    // BG0CNT
    write_result[25, gba::read16[gba::IO + 10] as u32];   // BG1CNT

    expr cam2 = camera::new[128, 64, 240, 160, 512, 512];
    map::stream[g_map, cam2];
    map::apply_scroll[g_map, cam2];
    // world metatile (8, 4) is the path; it lands at hardware tile (16, 8)
    write_result[26, tile::get_at[tile::screen_block[24], 64, 64, 16, 8] as u32];
    write_result[27, tile::get_at[tile::screen_block[24], 64, 64, 17, 8] as u32];
    write_result[28, tile::get_at[tile::screen_block[24], 64, 64, 16, 9] as u32];
    // layer 1 has its own marker at the same world cell and own screen block
    write_result[29, tile::get_at[tile::screen_block[28], 64, 64, 16, 8] as u32];
    // chunk streaming draws a whole chunk, including (8, 0) above the view
    map::draw_chunk[g_map, 0, 1, 0];
    write_result[30, tile::get_at[tile::screen_block[24], 64, 64, 16, 0] as u32];
    write_result[31, tile::get_scroll_x[0]];
    write_result[32, tile::get_scroll_y[0]];
    // attributes through the map at world points
    write_result[33, map::collision_at[g_map, 0, 128, 64] as u32];
    write_result[34, map::collision_at[g_map, 0, 0, 0] as u32];
    write_result[35, map::terrain_at[g_map, 0, 0, 0] as u32];

    // ── warps, triggers, objects and scripts ─────────────────────────────
    write_result[36, map::find_warp[g_map, 120, 50] as u32];
    write_result[37, map::find_trigger[g_map, 210, 90] as u32];
    write_result[38, map::find_object[g_map, 305, 105] as u32];
    write_result[39, map::script_for[g_map, map::ON_FRAME]];
    write_result[40, map::run_scripts[g_map, map::ON_FRAME, runner]];
    write_result[41, g_ran];
    write_result[42, map::script_for[g_map, map::ON_TRIGGER]];

    // ── the remaining screen-size layouts ────────────────────────────────
    write_result[43, tile::size_bits[32, 64] as u32];
    write_result[44, tile::map_offset[32, 64, 1, 33]];
    write_result[45, tile::pixels_wide[tile::SIZE_32X64]];
    write_result[46, tile::pixels_high[tile::SIZE_32X64]];
    // pixel-to-metatile conversion must floor negative coordinates, not let
    // truncation toward zero alias points just outside the map to cell (0,0).
    write_result[47, map::collision_at[g_map, 0, 0 - 8, 8] as u32];
    write_result[48, map::collision_at[g_map, 0, 8, 0 - 8] as u32];
}
