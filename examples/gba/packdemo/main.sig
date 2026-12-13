/*
 * PACKDEMO — a scrolling town made only from packed assets.
 *
 * Nothing here is drawn in code: the 640x480 map (Tiled), the hero and his
 * walk cycle (Aseprite), the sky (PNG) and the blip (WAV) all come from
 * examples/gba/packdemo/assets.toml through tools/gba/gba-pack, which also
 * chose the VRAM and palette slots (the hero's own tiles and palette are allocated by
 * gba::actor when the game loads him). The hero strolls the roads on his own
 * (the D-pad takes over) and turns when the map's collision data stops him.
 *
 * Build:  sh examples/gba/packdemo/build.sh   (packs, then builds packdemo.gba)
 */

use[gba::regs];
use[gba::video];
use[gba::input];
use[gba::sprite];
use[gba::actor];
use[gba::tile];
use[gba::map];
use[gba::camera];
use[gba::packed];
use[gba::sound];
use[assets];

const RES: u32 = 33554432; // EWRAM: the unattended test reads results here

mut g_x: i32;
mut g_y: i32;
mut g_dir: u32; // 0 right, 1 down, 2 left, 3 up
mut g_ticks: u32;
mut g_bumps: u32;
mut g_chunk: u32;

// the hero's feet (a 10 pixel wide strip at the bottom of the sprite) against the Ground layer
func blocked[m: map::game_map, x: i32, y: i32] return[bool] {
    if[map::collision_at[m, 0, x + 3, y + 15] != 0] {
        return true;
    };
    return map::collision_at[m, 0, x + 12, y + 15] != 0;
}

// called once everything is loaded; the test stops here
func setup_done[] {
    regs::write32[RES, 1];
}

func frame_done[] {
    regs::write32[RES + 4, g_x as u32];
    regs::write32[RES + 8, g_y as u32];
    regs::write32[RES + 12, g_bumps];
}

func main[] {
    video::mode0[assets::TOWN_BG_MASK | 4]; // the map's layers and the sky
    video::objects[true];
    assets::load_all[];
    expr m: map::game_map = assets::town_open[];
    map::load[m];
    assets::sky_show[2, 3];

    set g_x                 = 320;
    set g_y                 = 208;
    set g_dir               = 0;
    mut cam: camera::camera = camera::new[0, 0, 240, 160, map::pixels_wide[m], map::pixels_high[m]];
    set cam                 = camera::follow[cam, g_x + 8, g_y + 8];
    map::stream[m, cam];
    map::apply_scroll[m, cam];
    actor::init[];
    expr sheet: i32 = assets::hero_load[];
    expr hero: i32  = assets::hero_spawn[sheet, g_x, g_y]; // the animated character
    actor::play[hero, assets::HERO_CLIP_WALK];
    setup_done[];

    limit[1 == 1] {
        mut nx: i32    = g_x;
        mut ny: i32    = g_y;
        expr keys: u16 = input::held[];
        mut dir: u32   = g_dir;
        if[(keys & input::KEY_RIGHT) != 0] { set dir = 0; };
        if[(keys & input::KEY_DOWN) != 0] { set dir = 1; };
        if[(keys & input::KEY_LEFT) != 0] { set dir = 2; };
        if[(keys & input::KEY_UP) != 0] { set dir = 3; };
        set g_dir = dir;
        if[dir == 0] { set nx = g_x + 1; };
        if[dir == 1] { set ny = g_y + 1; };
        if[dir == 2] { set nx = g_x - 1; };
        if[dir == 3] { set ny = g_y - 1; };
        if[blocked[m, nx, ny]] {
            set g_bumps = g_bumps + 1;
            set g_dir   = (dir + 1) % 4;
            assets::blip_play[];
        } else {
            set g_x = nx;
            set g_y = ny;
        };
        set cam = camera::follow[cam, g_x + 8, g_y + 8];
        // redraw the map's chunks only when the camera enters a new one
        expr chunk: u32 = (map::chunk_x[cam.x] << 8) | map::chunk_y[cam.y];
        if[chunk != g_chunk] {
            set g_chunk = chunk;
            map::stream[m, cam];
        };
        set g_ticks         = g_ticks + 1;
        expr sounding: bool = sound::pcm_update[]; // the blip stops by itself after its 9 ticks
        actor::set_pos[hero, g_x, g_y];
        actor::set_camera[cam.x, cam.y];
        actor::update[]; // animation, culling, shadow OAM
        video::wait_vblank[];
        map::apply_scroll[m, cam];
        actor::commit[]; // shadow OAM -> hardware
        frame_done[];
    };
}
