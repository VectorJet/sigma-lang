/*
 * gba/actor — animated sprites with managed resources.
 *
 * Game code talks about an animated character: load its sheet, spawn an actor,
 * play a clip, move it in the world. This module owns everything below that:
 *
 *   * sheets   a sprite sheet packed by gba-pack (`managed = true`) is loaded to a
 *              handle: OBJ tiles from gba::vram (big sheets from the top of
 *              memory so they do not fragment it) and a private 16-colour palette
 *              bank. Loading the same sheet twice shares it; the memory comes back
 *              when the last load is undone and the last actor is gone.
 *   * actors   up to 128 (the OAM size). An actor has a world position, a clip
 *              that animates it (frame timing in 1/60 s ticks, speed, looping or
 *              holding the last frame), flips, a depth and an optional entity
 *              binding. Sheets whose frames are too big to keep resident are
 *              *streamed*: each actor owns one frame's worth of tiles and the
 *              frame is copied in during the vertical blank when it changes.
 *   * camera   actors are placed in world coordinates and drawn camera-relative;
 *              actors that would be off screen are not given an OAM entry at all.
 *   * OAM      update[] builds a shadow copy of OAM in EWRAM (depth order, culling,
 *              animation); commit[] copies it to the hardware in the vertical blank,
 *              together with queued frame uploads. Nothing writes OAM directly.
 *
 *   expr h: i32 = assets::hero_load[];                    // sheet handle, -1 if there is no room
 *   expr a: i32 = actor::spawn[h, 100, 80];                // actor handle, -1 if none free
 *   actor::play[a, assets::HERO_CLIP_WALK];
 *   limit[1 == 1] {
 *       actor::move_by[a, 1, 0];
 *       actor::set_camera[cam_x, cam_y];
 *       actor::update[];                                // animation, culling, shadow OAM
 *       video::wait_vblank[];
 *       actor::commit[];                                // shadow OAM -> hardware
 *   };
 *
 * The manager's state lives in the `actors` region of the shared EWRAM map,
 * 16 KiB at STATE (0x0201C000..0x02020000): do not put the runtime's bump
 * allocator or other buffers there.
 */

use[gba::regs];
use[gba::dma];
use[gba::vram];
use[gba::packed];
use[gba::sprite];
use[gba::camera];
use[gba::video];
use[gba::ewram];
use[bits_of, s32_of from gba::packed];

const STATE: u32   = ewram::ACTORS_START; // 0x0201C000
const ACTORS: u32  = STATE;               // 128 records of 16 words
const SHADOW: u32  = STATE + 8192;        // shadow OAM, 128 entries of 8 bytes
const SHEETS: u32  = STATE + 9216;        // 16 records of 8 words
const QUEUE: u32   = STATE + 9728;        // 32 queued uploads of 4 words
const GLOBALS: u32 = STATE + 10240;

const MAX_ACTORS: u32  = 128;
const MAX_SHEETS: u32  = 16;
const MAX_UPLOADS: u32 = 32;
const BIG_SHEET: u32   = 64; // a sheet or frame of this many tiles allocates from the top

// actor flags
const F_ALIVE: u32   = 1;
const F_VISIBLE: u32 = 2;
const F_HFLIP: u32   = 4;
const F_VFLIP: u32   = 8;
const F_SCREEN: u32  = 16;  // positioned in screen coordinates (not camera-relative)
const F_DONE: u32    = 32;  // a clip that does not loop has reached its end
const F_PAUSED: u32  = 64;
const F_STREAM: u32  = 128; // the sheet is streamed

// actor record fields (word indices)
const X: u32        = 0;
const Y: u32        = 1;
const FLAGS: u32    = 2;
const SHEET: u32    = 3;
const CLIP: u32     = 4;  // blob offset of the playing clip's table, 0 = none
const POS: u32      = 5;  // position within the clip
const LEFT: u32     = 6;  // time left in the current clip frame, 1/256 ticks
const SPEED: u32    = 7;  // 256 = normal speed
const SRC: u32      = 8;  // address of an (x, y) pair of i32 the actor follows, 0 = none
const ENTITY: u32   = 9;
const ORIGIN: u32   = 10; // drawing offset: x & 65535 | y << 16
const BUFFER: u32   = 11; // streamed sheets: this actor's first tile
const FRAME: u32    = 12; // the sheet frame shown
const UPLOADED: u32 = 13; // streamed: the frame whose tiles are in VRAM (65535 = none)
const LAYER: u32    = 14; // depth (bits 0-1) and hardware priority (bits 2-3)
const USER: u32     = 15;

// sheet record fields
const S_DESC: u32  = 0; // blob offset of the sheet descriptor, 0 = free
const S_TILE: u32  = 1; // first resident OBJ tile
const S_BANK: u32  = 2;
const S_REFS: u32  = 3; // actors
const S_PINS: u32  = 4; // sheet_load calls not yet undone
const S_TILES: u32 = 5; // OBJ tiles held (for freeing)

// globals
const G_CAM_X: u32  = 0;
const G_CAM_Y: u32  = 1;
const G_QUEUED: u32 = 2;
const G_LAST: u32   = 3; // OAM entries in use after the last update
const G_ACTORS: u32 = 4; // live actors
const G_SORT_Y: u32 = 5; // nonzero: stable bottom-up Y sort within each depth
const G_HIGH: u32   = 6; // 1 + the highest actor slot in use: update[] only visits slots below it

// Scratch actor-index list. The actors region has 6 KiB free after GLOBALS;
// 128 u32 handles use only 512 bytes of it.
const SORTED: u32 = STATE + 10304;

// sheet descriptor words (see tools/gba/pack: Sprite._descriptor)
const D_GFX: u32     = 0;
const D_METHOD: u32  = 1; // compression method | raw bytes << 8
const D_FRAMES: u32  = 2; // blob offset of the frame -> first tile table (u16, relative)
const D_COUNTS: u32  = 3; // frames | clips << 16
const D_SHAPE: u32   = 4; // shape | dim << 8 | tiles per frame << 16 | streamed << 24
const D_PALETTE: u32 = 5; // blob offset of the 16-colour palette
const D_TILES: u32   = 6; // OBJ tiles the whole sheet takes when resident
const D_CLIPS: u32   = 8; // from here: blob offsets of the clip tables

// ── state access ────────────────────────────────────────────────────────

func get[a: u32, f: u32] return[u32] {
    return regs::read32[ACTORS + a * 64 + f * 4];
}

func put[a: u32, f: u32, v: u32] {
    regs::write32[ACTORS + a * 64 + f * 4, v];
}

func sget[h: u32, f: u32] return[u32] {
    return regs::read32[SHEETS + h * 32 + f * 4];
}

func sput[h: u32, f: u32, v: u32] {
    regs::write32[SHEETS + h * 32 + f * 4, v];
}

func gget[f: u32] return[u32] {
    return regs::read32[GLOBALS + f * 4];
}

func gput[f: u32, v: u32] {
    regs::write32[GLOBALS + f * 4, v];
}

func desc_word[desc: u32, i: u32] return[u32] {
    return packed::table32[desc, i];
}

// pixel size of an object shape/size pair
func obj_w[shape: u32, dim: u32] return[u32] {
    if[shape == 0] { return 8 << dim; };
    if[shape == 1] {
        if[dim == 0] { return 16; };
        if[dim == 3] { return 64; };
        return 32;
    };
    if[dim == 0] { return 8; };
    if[dim == 1] { return 8; };
    if[dim == 2] { return 16; };
    return 32;
}

func obj_h[shape: u32, dim: u32] return[u32] {
    if[shape == 0] { return 8 << dim; };
    if[shape == 1] {
        if[dim == 0] { return 8; };
        if[dim == 1] { return 8; };
        if[dim == 2] { return 16; };
        return 32;
    };
    if[dim == 0] { return 16; };
    if[dim == 3] { return 64; };
    return 32;
}

// ── setup ───────────────────────────────────────────────────────────────

// forget every sheet and actor and hide all sprites. Call once at start-up, after
// gba-pack's claim_static[] (which resets the video memory allocator) has run.
func init[] {
    limit[a = 0][a < 128][a += 1] {
        put[a as u32, FLAGS, 0];
        regs::write16[SHADOW + (a as u32) * 8, 512];
        regs::write16[SHADOW + (a as u32) * 8 + 2, 0];
        regs::write16[SHADOW + (a as u32) * 8 + 4, 0];
    };
    limit[h = 0][h < 16][h += 1] {
        sput[h as u32, S_DESC, 0];
    };
    limit[g = 0][g < 16][g += 1] {
        gput[g as u32, 0];
    };
    commit[];
}

// ── sheets ──────────────────────────────────────────────────────────────

func find_sheet[desc: u32] return[i32] {
    limit[h = 0][h < 16][h += 1] {
        if[sget[h as u32, S_DESC] == desc] {
            return h as i32;
        };
    };
    return 0 - 1;
}

/*
 * Load the sheet described at blob offset `desc` (the generated <name>_SHEET constant):
 * OBJ tiles and a palette bank are allocated, the graphics and colours copied in. Loading
 * a sheet that is already loaded shares it. Returns the sheet handle, or -1 if there is no
 * room (nothing is left allocated then). Call it while the screen is off or in the
 * vertical blank: it writes VRAM and palette RAM.
 */
func sheet_load[desc: u32] return[i32] {
    expr have: i32 = find_sheet[desc];
    if[have >= 0] {
        sput[have as u32, S_PINS, sget[have as u32, S_PINS] + 1];
        return have;
    };
    expr h: i32 = find_sheet[0];
    if[h < 0] {
        return 0 - 1;
    };
    expr hu: u32         = h as u32;
    expr shape_word: u32 = desc_word[desc, D_SHAPE];
    expr streamed: bool  = (shape_word >> 24) != 0;
    mut tile: u32        = 0;
    mut tiles: u32       = 0;
    if[!streamed] {
        set tiles  = desc_word[desc, D_TILES];
        mut t: i32 = 0;
        if[tiles >= BIG_SHEET] {
            set t = vram::alloc_obj_high[tiles, 1];
        } else {
            set t = vram::alloc_obj[tiles, 1];
        };
        if[t < 0] {
            return 0 - 1;
        };
        set tile = t as u32;
    };
    expr bank: i32 = vram::alloc_pal_obj[];
    if[bank < 0] {
        if[tiles != 0] {
            vram::free_obj[tile, tiles];
        };
        return 0 - 1;
    };
    if[!streamed] {
        expr m: u32 = desc_word[desc, D_METHOD];
        packed::unpack[desc_word[desc, D_GFX], m & 255, m >> 8, sprite::OBJ_TILES + tile * 32];
    };
    packed::copy[desc_word[desc, D_PALETTE], 32, regs::PALRAM + 512 + (bank as u32) * 32];
    sput[hu, S_DESC, desc];
    sput[hu, S_TILE, tile];
    sput[hu, S_BANK, bank as u32];
    sput[hu, S_REFS, 0];
    sput[hu, S_PINS, 1];
    sput[hu, S_TILES, tiles];
    return h;
}

func sheet_free_if_unused[h: u32] {
    if[(sget[h, S_REFS] == 0) && (sget[h, S_PINS] == 0)] {
        if[sget[h, S_TILES] != 0] {
            vram::free_obj[sget[h, S_TILE], sget[h, S_TILES]];
        };
        vram::free_pal_obj[sget[h, S_BANK]];
        sput[h, S_DESC, 0];
    };
}

// undo one sheet_load. The memory is returned when no actor uses the sheet any more.
func sheet_unload[h: i32] {
    if[h < 0] {
        return;
    };
    expr hu: u32 = h as u32;
    if[sget[hu, S_PINS] > 0] {
        sput[hu, S_PINS, sget[hu, S_PINS] - 1];
    };
    sheet_free_if_unused[hu];
}

// ── actors ──────────────────────────────────────────────────────────────

// A new actor showing frame 0 of sheet `h` at world position (x, y), or -1: no actor
// is free, or (streamed sheets) there is no room for its frame.
func spawn[h: i32, x: i32, y: i32] return[i32] {
    if[h < 0] {
        return 0 - 1;
    };
    expr hu: u32 = h as u32;
    mut a: i32   = 0 - 1;
    limit[i = 0][i < 128][i += 1] {
        if[(a < 0) && ((get[i as u32, FLAGS] & F_ALIVE) == 0)] {
            set a = i as i32;
        };
    };
    if[a < 0] {
        return 0 - 1;
    };
    expr au: u32 = a as u32;
    if[au + 1 > gget[G_HIGH]] {
        gput[G_HIGH, au + 1];
    };
    expr desc: u32       = sget[hu, S_DESC];
    expr shape_word: u32 = desc_word[desc, D_SHAPE];
    mut flags: u32       = F_ALIVE | F_VISIBLE;
    mut buffer: u32      = 0;
    if[(shape_word >> 24) != 0] {
        // a streamed sheet: this actor owns the tiles of one frame
        expr per: u32 = (shape_word >> 16) & 255;
        mut t: i32    = 0;
        if[per >= BIG_SHEET / 4] {
            set t = vram::alloc_obj_high[per, 1];
        } else {
            set t = vram::alloc_obj[per, 1];
        };
        if[t < 0] {
            return 0 - 1;
        };
        set buffer = t as u32;
        set flags  = flags | F_STREAM;
    };
    put[au, X, bits_of[x]];
    put[au, Y, bits_of[y]];
    put[au, FLAGS, flags];
    put[au, SHEET, hu];
    put[au, CLIP, 0];
    put[au, POS, 0];
    put[au, LEFT, 0];
    put[au, SPEED, 256];
    put[au, SRC, 0];
    put[au, ENTITY, 0];
    put[au, ORIGIN, 0];
    put[au, BUFFER, buffer];
    put[au, FRAME, 0];
    put[au, UPLOADED, 65535];
    put[au, LAYER, 0];
    put[au, USER, 0];
    sput[hu, S_REFS, sget[hu, S_REFS] + 1];
    gput[G_ACTORS, gget[G_ACTORS] + 1];
    return a;
}

// remove an actor; its streamed tiles are freed, and so is its sheet if nothing else holds it
func despawn[a: i32] {
    if[a < 0] {
        return;
    };
    expr au: u32 = a as u32;
    expr f: u32  = get[au, FLAGS];
    if[(f & F_ALIVE) == 0] {
        return;
    };
    expr hu: u32 = get[au, SHEET];
    if[(f & F_STREAM) != 0] {
        expr per: u32 = (desc_word[sget[hu, S_DESC], D_SHAPE] >> 16) & 255;
        vram::free_obj[get[au, BUFFER], per];
    };
    put[au, FLAGS, 0];
    sput[hu, S_REFS, sget[hu, S_REFS] - 1];
    gput[G_ACTORS, gget[G_ACTORS] - 1];
    // shrink the high-water mark past any free slots at the top
    mut high: u32 = gget[G_HIGH];
    limit[high > 0] {
        if[(get[high - 1, FLAGS] & F_ALIVE) != 0] {
            break;
        };
        set high = high - 1;
    };
    gput[G_HIGH, high];
    sheet_free_if_unused[hu];
}

func alive[a: i32] return[bool] {
    if[(a < 0) || (a > 127)] {
        return false;
    };
    return (get[a as u32, FLAGS] & F_ALIVE) != 0;
}

func live_count[] return[u32] {
    return gget[G_ACTORS];
}

func flag_set[a: i32, mask: u32, on: bool] {
    expr au: u32 = a as u32;
    expr f: u32  = get[au, FLAGS];
    if[on] {
        put[au, FLAGS, f | mask];
    } else {
        put[au, FLAGS, f & (mask ^^ 4294967295)];
    };
}

func set_pos[a: i32, x: i32, y: i32] {
    put[a as u32, X, bits_of[x]];
    put[a as u32, Y, bits_of[y]];
}

func move_by[a: i32, dx: i32, dy: i32] {
    set_pos[a, pos_x[a] + dx, pos_y[a] + dy];
}

func pos_x[a: i32] return[i32] { return s32_of[get[a as u32, X]]; }
func pos_y[a: i32] return[i32] { return s32_of[get[a as u32, Y]]; }

func show[a: i32, on: bool] { flag_set[a, F_VISIBLE, on]; }
func flip_h[a: i32, on: bool] { flag_set[a, F_HFLIP, on]; }
func flip_v[a: i32, on: bool] { flag_set[a, F_VFLIP, on]; }
func pause[a: i32, on: bool] { flag_set[a, F_PAUSED, on]; }

// true: the actor's position is a screen position, unaffected by the camera (a HUD icon)
func screen_space[a: i32, on: bool] { flag_set[a, F_SCREEN, on]; }

// the drawing offset from the actor's position to its sprite's top-left corner
// (a sheet's pivot: pass the negated pivot to put the pivot at the position)
func set_origin[a: i32, ox: i32, oy: i32] {
    put[a as u32, ORIGIN, (ox & 65535) as u32 | (((oy & 65535) as u32) << 16)];
}

// depth 0 (front) .. 3 (back) orders actors in OAM (earlier entries draw on top of later
// ones); priority 0..3 is the hardware priority against backgrounds
func set_depth[a: i32, depth: u32, priority: u32] {
    put[a as u32, LAYER, (depth & 3) | ((priority & 3) << 2)];
}

/*
 * Enable a top-down game's painter order: actors farther up the map are drawn
 * behind actors farther down. The actor's Y coordinate is its ground anchor;
 * use the sheet pivot/origin to position the artwork around that point.
 * Sorting is stable for equal Y values and remains inside each depth bucket.
 * Disabled by default to preserve the original handle-order behavior.
 */
func set_y_sort[on: bool] {
    if[on] {
        gput[G_SORT_Y, 1];
    } else {
        gput[G_SORT_Y, 0];
    };
}

// 256 = normal speed, 128 = half, 512 = double
func set_speed[a: i32, speed: u32] {
    put[a as u32, SPEED, speed];
}

func set_user[a: i32, v: u32] { put[a as u32, USER, v]; }
func user[a: i32] return[u32] { return get[a as u32, USER]; }

// show frame `frame` of the sheet, with no animation
func set_frame[a: i32, frame: u32] {
    put[a as u32, CLIP, 0];
    put[a as u32, FRAME, frame];
}

func clip_frame_at[table: u32, i: u32] return[u32] {
    return packed::table32[table + 8, i] & 65535;
}

func clip_ticks_at[table: u32, i: u32] return[u32] {
    return packed::table32[table + 8, i] >> 16;
}

// Play clip number `clip` of the actor's sheet (the generated <SHEET>_CLIP_<NAME> constants)
// from its start.
func play[a: i32, clip: u32] {
    expr au: u32    = a as u32;
    expr desc: u32  = sget[get[au, SHEET], S_DESC];
    expr table: u32 = desc_word[desc, D_CLIPS + clip];
    put[au, CLIP, table];
    put[au, POS, 0];
    put[au, FLAGS, get[au, FLAGS] & (F_DONE ^^ 4294967295)];
    put[au, FRAME, clip_frame_at[table, 0]];
    put[au, LEFT, clip_ticks_at[table, 0] * 256];
}

// a clip that does not loop has played to its end (and holds its last frame)
func done[a: i32] return[bool] {
    return (get[a as u32, FLAGS] & F_DONE) != 0;
}

// ── entities ────────────────────────────────────────────────────────────

// Tie the actor to a game entity id (nonzero), so game code can find the actor of an entity
// without keeping handles. Use bind_source to also make the actor follow the entity.
func bind_entity[a: i32, id: u32] {
    put[a as u32, ENTITY, id];
}

// The actor follows the entity: its position is re-read every update from two consecutive
// i32 (x, y) at `at` (the entity's position fields in a store, an array ...). 0 stops it.
func bind_source[a: i32, at: u32] {
    put[a as u32, SRC, at];
}

// the actor bound to entity `id`, or -1
func find_entity[id: u32] return[i32] {
    if[id == 0] {
        return 0 - 1;
    };
    limit[i = 0][i < 128][i += 1] {
        if[((get[i as u32, FLAGS] & F_ALIVE) != 0) && (get[i as u32, ENTITY] == id)] {
            return i as i32;
        };
    };
    return 0 - 1;
}

// remove the actor of entity `id`, if it has one
func despawn_entity[id: u32] {
    despawn[find_entity[id]];
}

// ── camera ──────────────────────────────────────────────────────────────

func set_camera[x: i32, y: i32] {
    gput[G_CAM_X, bits_of[x]];
    gput[G_CAM_Y, bits_of[y]];
}

func use_camera[c: camera::camera] {
    set_camera[c.x, c.y];
}

func half_s[v: u32] return[i32] {
    if[v >= 32768] {
        return (v as i32) - 65536;
    };
    return v as i32;
}

func origin_x[v: u32] return[i32] { return half_s[v & 65535]; }
func origin_y[v: u32] return[i32] { return half_s[v >> 16]; }

// where actor `a` is on screen (before culling)
func screen_x[a: i32] return[i32] {
    expr au: u32 = a as u32;
    mut sx: i32  = pos_x[a] + origin_x[get[au, ORIGIN]];
    if[(get[au, FLAGS] & F_SCREEN) == 0] {
        set sx = sx - s32_of[gget[G_CAM_X]];
    };
    return sx;
}

func screen_y[a: i32] return[i32] {
    expr au: u32 = a as u32;
    mut sy: i32  = pos_y[a] + origin_y[get[au, ORIGIN]];
    if[(get[au, FLAGS] & F_SCREEN) == 0] {
        set sy = sy - s32_of[gget[G_CAM_Y]];
    };
    return sy;
}

/*
 * ── hit boxes ───────────────────────────────────────────────────────────
 * A slice drawn in Aseprite (`hitbox`, `hurtbox` ...) is exported as <SHEET>_SLICE_<NAME>_X/Y/W/H,
 * a rectangle relative to the top-left of the sprite picture. These turn it into world
 * coordinates for an actor, following its position, drawing offset and flips.
 */

func sprite_w[a: i32] return[u32] {
    expr sw: u32 = desc_word[sget[get[a as u32, SHEET], S_DESC], D_SHAPE];
    return obj_w[sw & 255, (sw >> 8) & 255];
}

func sprite_h[a: i32] return[u32] {
    expr sw: u32 = desc_word[sget[get[a as u32, SHEET], S_DESC], D_SHAPE];
    return obj_h[sw & 255, (sw >> 8) & 255];
}

// the world x of a slice's left edge (sx, width sw) on actor `a`
func slice_x[a: i32, sx: i32, sw: u32] return[i32] {
    expr au: u32  = a as u32;
    expr org: i32 = pos_x[a] + origin_x[get[au, ORIGIN]];
    if[(get[au, FLAGS] & F_HFLIP) != 0] {
        return org + (sprite_w[a] as i32) - sx - (sw as i32);
    };
    return org + sx;
}

func slice_y[a: i32, sy: i32, sh: u32] return[i32] {
    expr au: u32  = a as u32;
    expr org: i32 = pos_y[a] + origin_y[get[au, ORIGIN]];
    if[(get[au, FLAGS] & F_VFLIP) != 0] {
        return org + (sprite_h[a] as i32) - sy - (sh as i32);
    };
    return org + sy;
}

// do two rectangles (x, y, width, height) overlap?
func overlap[ax: i32, ay: i32, aw: u32, ah: u32, bx: i32, by: i32, bw: u32, bh: u32] return[bool] {
    if[(ax >= bx + (bw as i32)) || (bx >= ax + (aw as i32))] {
        return false;
    };
    if[(ay >= by + (bh as i32)) || (by >= ay + (ah as i32))] {
        return false;
    };
    return true;
}

// does slice A (x, y, w, h) of actor a overlap slice B of actor b?
//   actor::touching[hero, HERO_SLICE_HURTBOX_X, HERO_SLICE_HURTBOX_Y, HERO_SLICE_HURTBOX_W, HERO_SLICE_HURTBOX_H,
//                   foe, FOE_SLICE_HITBOX_X, FOE_SLICE_HITBOX_Y, FOE_SLICE_HITBOX_W, FOE_SLICE_HITBOX_H]
func touching[a: i32, ax: i32, ay: i32, aw: u32, ah: u32, b: i32, bx: i32, by: i32, bw: u32, bh: u32] return[bool] {
    return overlap[slice_x[a, ax, aw], slice_y[a, ay, ah], aw, ah, slice_x[b, bx, bw], slice_y[b, by, bh], bw, bh];
}

// does slice A of actor a overlap a world rectangle?
func touches_rect[a: i32, ax: i32, ay: i32, aw: u32, ah: u32, x: i32, y: i32, w: u32, h: u32] return[bool] {
    return overlap[slice_x[a, ax, aw], slice_y[a, ay, ah], aw, ah, x, y, w, h];
}

// ── per-frame update ────────────────────────────────────────────────────

// advance the actor's clip by one tick (at its speed)
func animate[a: u32] {
    expr table: u32 = get[a, CLIP];
    if[table == 0] {
        return;
    };
    expr f: u32 = get[a, FLAGS];
    if[(f & (F_PAUSED | F_DONE)) != 0] {
        return;
    };
    expr head: u32     = packed::table32[table, 0];
    expr count: u32    = head & 65535;
    expr looping: bool = (head >> 16) != 0;
    mut left: i32      = s32_of[get[a, LEFT]] - get[a, SPEED] as i32;
    mut pos: u32       = get[a, POS];
    mut finished: bool = false;
    limit[(left <= 0) && (!finished)] {
        if[pos + 1 >= count] {
            if[looping] {
                set pos = 0;
            } else {
                set finished = true;
            };
        } else {
            set pos = pos + 1;
        };
        if[!finished] {
            set left = left + (clip_ticks_at[table, pos] as i32) * 256;
        };
    };
    if[finished] {
        put[a, FLAGS, f | F_DONE];
        set left = 0;
    };
    put[a, POS, pos];
    put[a, LEFT, bits_of[left]];
    put[a, FRAME, clip_frame_at[table, pos]];
}

func queue_upload[src: u32, dst: u32, words: u32] return[bool] {
    expr n: u32 = gget[G_QUEUED];
    if[n >= MAX_UPLOADS] {
        return false;
    };
    expr q: u32 = QUEUE + n * 16;
    regs::write32[q, src];
    regs::write32[q + 4, dst];
    regs::write32[q + 8, words];
    gput[G_QUEUED, n + 1];
    return true;
}

// write one shadow OAM entry for actor `a` at index n, if it is on screen; returns the next index
func emit[a: u32, n: u32] return[u32] {
    expr hu: u32    = get[a, SHEET];
    expr desc: u32  = sget[hu, S_DESC];
    expr sw: u32    = desc_word[desc, D_SHAPE];
    expr shape: u32 = sw & 255;
    expr dim: u32   = (sw >> 8) & 255;
    expr w: i32     = obj_w[shape, dim] as i32;
    expr h: i32     = obj_h[shape, dim] as i32;
    expr ai: i32    = a as i32;
    expr sx: i32    = screen_x[ai];
    expr sy: i32    = screen_y[ai];
    if[(sx <= 0 - w) || (sx >= 240) || (sy <= 0 - h) || (sy >= 160)] {
        return n;
    };
    expr f: u32     = get[a, FLAGS];
    expr frame: u32 = get[a, FRAME];
    mut tile: u32   = sget[hu, S_TILE] + packed::table16[desc_word[desc, D_FRAMES], frame];
    if[(f & F_STREAM) != 0] {
        // copy this frame's tiles into the actor's own buffer when the frame changed
        set tile = get[a, BUFFER];
        if[get[a, UPLOADED] != frame] {
            expr per: u32 = (sw >> 16) & 255;
            expr src: u32 = packed::blob[] + desc_word[
                desc,
                D_GFX,
            ] + packed::table16[desc_word[desc, D_FRAMES], frame] * 32;
            if[queue_upload[src, sprite::OBJ_TILES + tile * 32, per * 8]] {
                put[a, UPLOADED, frame];
            };
        };
    };
    expr layer: u32 = get[a, LAYER];
    expr e: u32     = SHADOW + n * 8;
    mut a1: u32     = (sx & 511) as u32 | (dim << 14);
    if[(f & F_HFLIP) != 0] { set a1 = a1 | 4096; };
    if[(f & F_VFLIP) != 0] { set a1 = a1 | 8192; };
    regs::write16[e, ((sy & 255) as u32 | (shape << 14)) as u16];
    regs::write16[e + 2, a1 as u16];
    regs::write16[e + 4, (tile | (((layer >> 2) & 3) << 10) | (sget[hu, S_BANK] << 12)) as u16];
    return n + 1;
}

// Once per frame, after game logic: advance animations, follow bound entities, and build the
// shadow OAM (actors in depth order, optionally Y-sorted within each depth, off-screen ones
// left out, the rest hidden). Nothing reaches the hardware until commit[].
func update[] {
    expr high: u32 = gget[G_HIGH]; // slots at or above this are free
    limit[i = 0][(i as u32) < high][i += 1] {
        expr a: u32 = i as u32;
        if[(get[a, FLAGS] & F_ALIVE) != 0] {
            expr src: u32 = get[a, SRC];
            if[src != 0] {
                put[a, X, regs::read32[src]];
                put[a, Y, regs::read32[src + 4]];
            };
            animate[a];
        };
    };
    mut n: u32 = 0;
    if[gget[G_SORT_Y] == 0] {
        limit[d = 0][d < 4][d += 1] {
            limit[i = 0][(i as u32) < high][i += 1] {
                expr a: u32 = i as u32;
                expr f: u32 = get[a, FLAGS];
                if[((f & F_ALIVE) != 0) && ((f & F_VISIBLE) != 0) && ((get[a, LAYER] & 3) == (d as u32))] {
                    set n = emit[a, n];
                };
            };
        };
    } else {
        // Stable insertion sort, descending Y: larger screen/world Y values
        // occupy earlier OAM entries and therefore render in front. Sorting
        // only 128 handles is bounded and avoids moving the actor records.
        limit[d = 0][d < 4][d += 1] {
            mut count: u32 = 0;
            limit[i = 0][(i as u32) < high][i += 1] {
                expr a: u32 = i as u32;
                expr f: u32 = get[a, FLAGS];
                if[((f & F_ALIVE) != 0) && ((f & F_VISIBLE) != 0) && ((get[a, LAYER] & 3) == (d as u32))] {
                    expr y: i32 = screen_y[a as i32];
                    mut at: u32 = count;
                    limit[at > 0] {
                        expr prev: u32 = regs::read32[SORTED + (at - 1) * 4];
                        if[screen_y[prev as i32] >= y] {
                            break;
                        };
                        regs::write32[SORTED + at * 4, prev];
                        set at = at - 1;
                    };
                    regs::write32[SORTED + at * 4, a];
                    set count = count + 1;
                };
            };
            limit[j = 0][j < count as i64][j += 1] {
                expr a: u32 = regs::read32[SORTED + (j as u32) * 4];
                set n       = emit[a, n];
            };
        };
    };
    expr last: u32 = gget[G_LAST];
    limit[i = n as i64][i < last as i64][i += 1] {
        regs::write16[SHADOW + (i as u32) * 8, 512];
    };
    gput[G_LAST, n];
}

// In the vertical blank (right after video::wait_vblank[]): copy the shadow OAM to the
// hardware and run the queued frame uploads of streamed sheets.
func commit[] {
    dma::copy32[regs::OAM, SHADOW, 256];
    expr n: u32 = gget[G_QUEUED];
    limit[i = 0][i < n as i64][i += 1] {
        expr q: u32 = QUEUE + (i as u32) * 16;
        dma::copy32[regs::read32[q + 4], regs::read32[q], regs::read32[q + 8]];
    };
    gput[G_QUEUED, 0];
}

// the whole end of a frame in order: build the shadow OAM, wait for the vertical blank, commit
func frame[] {
    update[];
    video::wait_vblank[];
    commit[];
}
