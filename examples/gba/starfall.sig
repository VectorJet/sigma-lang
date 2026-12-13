/*
 * STARFALL — a small game for the Game Boy Advance, written in Sigma.
 *
 * Fly the ship left and right (D-pad) and dodge the falling rocks. Every rock
 * you let pass scores a point; the rocks get faster as the score rises. START
 * begins and restarts; the best score is kept in battery-backed SRAM.
 *
 * It uses the whole of gba: mode 0 with a scrolling star layer and a text
 * layer, hardware sprites drawn from text art, sound effects, SRAM, DMA, and a
 * vblank-locked main loop.
 *
 * Build: tools/gba/build_rom.sh examples/gba/starfall.sig starfall.gba
 */

use[gba];
use[gba::tile];
use[gba::sound];
use[gba::timer];
use[gba::save];

const SHIP_Y: i32 = 136;
const ROCKS: i32  = 6;
const MAGIC: u32  = 1397965906; // "RATS" little-endian marks valid save data
const FONT: u32   = 3;          // first font tile (tiles 1, 2 are the stars)

// sprite numbers and tiles
const S_SHIP: u32  = 0; // sprite 0, tiles 0..3
const S_ROCK0: u32 = 1; // sprites 1..6, tiles 4..7
const T_SHIP: u32  = 0;
const T_ROCK: u32  = 4;

// game state
const TITLE: i32   = 0;
const PLAYING: i32 = 1;
const OVER: i32    = 2;

mut state: i32  = 0;
mut ship_x: i32 = 112;
mut rock_x: array[i32, 6];
mut rock_y: array[i32, 6];
mut rock_on: array[i32, 6];
mut score: i32    = 0;
mut best: i32     = 0;
mut spawn_in: i32 = 0;
mut seed: u32     = 12345;
mut sky: u32      = 0; // vertical scroll of the star layer
mut wait: i32     = 0; // frames left on the title screen
mut frame_no: u32 = 0;
mut saved: i32    = 0; // 1 once the best score was written and read back

// linear congruential generator (wrapping arithmetic)
func rand[] return[u32] {
    set seed = seed *% 1664525 +% 1013904223;
    return seed >> 16;
}

func clamp[v: i32, lo: i32, hi: i32] return[i32] {
    if[v < lo] {
        return lo;
    };
    if[v > hi] {
        return hi;
    };
    return v;
}

// ── graphics ────────────────────────────────────────────────────────────

func load_graphics[] {
    // background palette: backdrop black; bank 0 colour 1 white, 2 dim blue;
    // text banks: 1 white, 2 yellow, 3 red (colour 1 of each bank)
    tile::color[1, gba::rgb[31, 31, 31]];
    tile::color[2, gba::rgb[8, 10, 20]];
    tile::color[17, gba::rgb[31, 31, 31]];
    tile::color[33, gba::rgb[31, 29, 6]];
    tile::color[49, gba::rgb[31, 8, 8]];
    tile::art[1, 1, "........\n...1....\n..111...\n...1....\n........\n........\n........\n........"];
    tile::art[2, 1, "........\n........\n........\n....2...\n........\n........\n........\n........"];
    tile::load_font[FONT];
    // sprite palette: 1 cyan, 2 white, 3 orange, 4 brown, 5 light brown
    gba::obj_color[1, gba::rgb[6, 24, 31]];
    gba::obj_color[2, gba::rgb[31, 31, 31]];
    gba::obj_color[3, gba::rgb[31, 18, 2]];
    gba::obj_color[4, gba::rgb[18, 11, 6]];
    gba::obj_color[5, gba::rgb[25, 18, 12]];
    gba::art[
        T_SHIP,
        2,
        ".......33.......\n.......11.......\n......1111......\n......1221......\n.....112211.....\n.....111111.....\n....11111111....\n...1111111111...\n..111111111111..\n.11111111111111.\n1111.111111.1111\n111...1111...111\n11....1111....11\n1.....3333.....1\n.......33.......\n................",
    ];
    gba::art[
        T_ROCK,
        2,
        "................\n.....44444......\n...4444455444...\n..444455444444..\n.44444444445444.\n.44544444444444.\n4444444444444444\n4444544444444544\n4444444444544444\n4455444444444444\n.44444445444444.\n.44444444444444.\n..444444445444..\n...4444444444...\n.....444444.....\n................",
    ];
}

// scatter stars over the 32x32 cells of the sky layer
func make_sky[] {
    tile::fill[0, 0];
    limit[i = 0][i < 1024][i += 1] {
        expr r = rand[] % 23;
        if[r == 0] {
            tile::put[0, (i % 32) as u32, (i / 32) as u32, 1];
        } elif[r == 1] {
            tile::put[0, (i % 32) as u32, (i / 32) as u32, 2];
        };
    };
}

// ── save data ───────────────────────────────────────────────────────────

func load_best[] {
    if[save::load_u32[0] == MAGIC] {
        set best = save::load_u32[4] as i32;
    } else {
        set best = 0;
    };
}

func store_best[] {
    save::save_u32[0, MAGIC];
    save::save_u32[4, best as u32];
    if[save::load_u32[0] == MAGIC && (save::load_u32[4] as i32) == best] {
        set saved = 1;
    };
}

// ── screens ─────────────────────────────────────────────────────────────

func draw_hud[] {
    tile::text[1, 1, 0, "SCORE", FONT, 1];
    tile::number[1, 7, 0, score as u32, FONT, 1];
    tile::text[1, 21, 0, "BEST", FONT, 1];
    tile::number[1, 26, 0, best as u32, FONT, 1];
}

func show_title[] {
    tile::fill[1, 0];
    tile::text[1, 11, 7, "STARFALL", FONT, 2];
    tile::text[1, 9, 10, "PRESS START", FONT, 1];
    draw_hud[];
    set state = TITLE;
    set wait  = 180;
}

func new_game[] {
    set score    = 0;
    set ship_x   = 112;
    set spawn_in = 30;
    limit[i = 0][i < 6][i += 1] {
        set rock_on[i] = 0;
    };
    tile::fill[1, 0];
    draw_hud[];
    set state = PLAYING;
    sound::tone[660, 3];
}

// the ship hit a rock (a named function so a debugger can stop here)
func crash[] {
    set state = OVER;
    sound::tone[110, 6];
    sound::noise[7, 3, false, 5]; // a rumble on channel 4
    if[score > best] {
        set best = score;
        store_best[];
    };
    tile::fill[1, 0];
    tile::text[1, 10, 7, "GAME OVER", FONT, 3];
    tile::text[1, 9, 10, "PRESS START", FONT, 1];
    draw_hud[];
}

// ── play ────────────────────────────────────────────────────────────────

func spawn_rock[] {
    limit[i = 0][i < 6][i += 1] {
        if[rock_on[i] == 0 && spawn_in <= 0] {
            set rock_on[i] = 1;
            set rock_x[i]  = (rand[] % 224) as i32;
            set rock_y[i]  = -16;
            set spawn_in   = clamp[50 - score * 2, 18, 50];
        };
    };
}

func hits[i: i64] return[bool] {
    // 12x12 boxes inside the two 16x16 sprites
    expr dx = rock_x[i] - ship_x;
    expr dy = rock_y[i] - SHIP_Y;
    return dx > -12 && dx < 12 && dy > -12 && dy < 12;
}

func play[keys: u16] {
    if[(keys & gba::KEY_LEFT) != 0] {
        set ship_x = clamp[ship_x - 3, 0, 224];
    };
    if[(keys & gba::KEY_RIGHT) != 0] {
        set ship_x = clamp[ship_x + 3, 0, 224];
    };
    expr speed   = clamp[1 + score / 8, 1, 4];
    set spawn_in = spawn_in - 1;
    spawn_rock[];
    limit[i = 0][i < 6][i += 1] {
        if[rock_on[i] != 0] {
            set rock_y[i] = rock_y[i] + speed;
            if[hits[i]] {
                crash[];
                return;
            };
            if[rock_y[i] > 160] {
                set rock_on[i] = 0;
                set score      = score + 1;
                tile::number[1, 7, 0, score as u32, FONT, 1];
                sound::tone[1100, 2];
            };
        };
    };
}

// ── sprites and layers, once per frame in the vertical blank ───────────

func show[] {
    gba::place[S_SHIP, ship_x as u32, SHIP_Y as u32, gba::SQUARE, 1, T_SHIP];
    limit[i = 0][i < 6][i += 1] {
        if[rock_on[i] != 0] {
            gba::place[S_ROCK0 + (i as u32), rock_x[i] as u32, (rock_y[i] & 255) as u32, gba::SQUARE, 1, T_ROCK];
        } else {
            gba::hide[S_ROCK0 + (i as u32)];
        };
    };
    set sky = sky +% 511; // the stars fall: scroll up by one
    tile::scroll[0, 0, sky];
}

func main[] {
    gba::mode0[3];
    gba::objects[true];
    timer::start[];
    sound::on[];
    load_graphics[];
    tile::layer[0, 1];
    tile::layer[1, 0];
    make_sky[];
    gba::hide_all[];
    load_best[];
    show_title[];
    mut prev: u16 = gba::held[];
    limit {
        gba::wait_vblank[];
        show[];
        expr now   = gba::held[];
        expr start = (gba::pressed[now, prev] & gba::KEY_START) != 0;
        set prev   = now;
        if[state == PLAYING] {
            play[now];
        } else {
            if[state == TITLE] {
                set wait = wait - 1;
                if[wait <= 0 && !start] {
                    new_game[]; // the title times out on its own
                };
            };
            if[start] {
                set seed = seed + (timer::ticks[] as u32);
                new_game[];
            };
        };
        set frame_no = frame_no + 1;
    };
}
