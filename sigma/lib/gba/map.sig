/*
 * gba/map — the game-facing map model above the hardware tile layer.
 *
 * A map is a grid of 16x16 metatiles (gba::tileset), split into one or
 * more layers. Each layer names a tileset, supplies that layer's metatile id
 * grid, and is drawn by one hardware background. Maps can be much larger than
 * the 512x512-pixel hardware screen: the renderer places world tiles modulo
 * the BG screen size and the hardware scrolls the window, while stream[] and
 * draw_chunk[] only touch the chunks around the camera.
 *
 * The same map value also owns its events:
 *   * warps: a 16x16 world-space cell and a destination map/position;
 *   * triggers: a world-space rectangle and a script id;
 *   * object events: a 16x16 world-space actor with sprite/script/movement;
 *   * map scripts: script ids selected by lifecycle kind (load, frame, warp,
 *     trigger, talk), executed through a caller-supplied callback.
 *
 *   expr ts = tileset::tileset_new[gfx, 16, mts, 8, attrs];
 *   expr l0 = map::layer_new[0, 1, 0, 28, tile::SIZE_64X64, tile::BPP_4, ts, grid0];
 *   mut m = map::map_new[32, 32, 1, bitcast[addr[l0], u32]];
 *   map::load[m];
 *   map::stream[m, cam];
 *   map::apply_scroll[m, cam];
 *   expr w = map::find_warp[m, x, y];
 */

use[gba::tile];
use[gba::tileset];
use[gba::camera];
use[gba::regs];

// a piece of the world, in metatiles; stream[] loads these as the camera moves
const CHUNK: u32     = 8; // 8 * 16 = 128 pixels
const MT_PIXELS: u32 = 16;

// map-script lifecycle kinds
const ON_LOAD: u32    = 0;
const ON_FRAME: u32   = 1;
const ON_WARP: u32    = 2;
const ON_TRIGGER: u32 = 3;
const ON_TALK: u32    = 4;

// a tile-radius used by warps and object events (one metatile)
const EVENT_SIZE: i32 = 16;

store map_layer {
    bg:           u32;              // hardware background 0..3
    priority:     u16;
    char_block:   u32;              // 16 KiB character block holding the tileset
    screen_block: u32;              // first 2 KiB screen block of this layer's map
    bg_size:      u16;              // tile::SIZE_32X32 .. SIZE_64X64
    bpp:          u16;              // tile::BPP_4 or BPP_8
    ts:           tileset::tileset; // reusable graphics + metatile definitions
    metatiles:    u32;              // address of a width*height u16 metatile-id grid
}

func layer_new[
    bg: u32,
    priority: u16,
    char_block: u32,
    screen_block: u32,
    bg_size: u16,
    bpp: u16,
    ts: tileset::tileset,
    metatiles: u32,
] return[map_layer] {
    return map_layer[
        bg = bg,
        priority = priority,
        char_block = char_block,
        screen_block = screen_block,
        bg_size = bg_size,
        bpp = bpp,
        ts = ts,
        metatiles = metatiles,
    ];
}

// read a layer descriptor from an array of map_layer values
func layer_at[layers: u32, i: u32] return[map_layer] {
    @unsafe {
        return deref[bitcast[layers + i * (sizeof[map_layer] as u32), ptr[map_layer]]];
    };
}

func layer_address[layers: u32, i: u32] return[u32] {
    return layers + i * (sizeof[map_layer] as u32);
}

// ── events ───────────────────────────────────────────────────────────────

store warp {
    x:        i32; y: i32; // world pixels of the 16x16 warp cell
    dest_map: u32;         // game-specific map id
    dest_x:   i32; dest_y: i32;
    flags:    u32;         // game-specific (stairs, door, ...)
}

func warp_new[x: i32, y: i32, dest_map: u32, dest_x: i32, dest_y: i32, flags: u32] return[warp] {
    return warp[x = x, y = y, dest_map = dest_map, dest_x = dest_x, dest_y = dest_y, flags = flags];
}

store trigger_event {
    x:      i32; y: i32; // world pixels
    width:  u32; height: u32;
    script: u32;         // script id
    flags:  u32;         // e.g. once-only / enabled
}

func trigger_new[x: i32, y: i32, width: u32, height: u32, script: u32, flags: u32] return[trigger_event] {
    return trigger_event[x = x, y = y, width = width, height = height, script = script, flags = flags];
}

store object_event {
    id:       u32;
    x:        i32; y: i32; // world pixels
    sprite:   u32;         // game-specific sprite/tileset id
    script:   u32;
    movement: u32;         // game-specific movement type
    flags:    u32;         // active / hidden / trainer, ...
}

func object_new[id: u32, x: i32, y: i32, sprite: u32, script: u32, movement: u32, flags: u32] return[object_event] {
    return object_event[id = id, x = x, y = y, sprite = sprite, script = script, movement = movement, flags = flags];
}

store map_script {
    kind:   u32; // ON_LOAD / ON_FRAME / ...
    script: u32;
}

func script_new[kind: u32, script: u32] return[map_script] {
    return map_script[kind = kind, script = script];
}

// ── the map itself ───────────────────────────────────────────────────────

store game_map {
    width:       u32; // metatiles
    height:      u32; // metatiles
    layer_count: u32;
    layers:      u32; // address of layer_count map_layer values
    warps:       u32; warp_count: u32;
    triggers:    u32; trigger_count: u32;
    objects:     u32; object_count: u32;
    scripts:     u32; script_count: u32;
}

func map_new[width: u32, height: u32, layer_count: u32, layers: u32] return[game_map] {
    return game_map[
        width = width,
        height = height,
        layer_count = layer_count,
        layers = layers,
        warps = 0,
        warp_count = 0,
        triggers = 0,
        trigger_count = 0,
        objects = 0,
        object_count = 0,
        scripts = 0,
        script_count = 0,
    ];
}

func with_warps[m: game_map, warps: u32, count: u32] return[game_map] {
    return game_map[
        width = m.width,
        height = m.height,
        layer_count = m.layer_count,
        layers = m.layers,
        warps = warps,
        warp_count = count,
        triggers = m.triggers,
        trigger_count = m.trigger_count,
        objects = m.objects,
        object_count = m.object_count,
        scripts = m.scripts,
        script_count = m.script_count,
    ];
}

func with_triggers[m: game_map, triggers: u32, count: u32] return[game_map] {
    return game_map[
        width = m.width,
        height = m.height,
        layer_count = m.layer_count,
        layers = m.layers,
        warps = m.warps,
        warp_count = m.warp_count,
        triggers = triggers,
        trigger_count = count,
        objects = m.objects,
        object_count = m.object_count,
        scripts = m.scripts,
        script_count = m.script_count,
    ];
}

func with_objects[m: game_map, objects: u32, count: u32] return[game_map] {
    return game_map[
        width = m.width,
        height = m.height,
        layer_count = m.layer_count,
        layers = m.layers,
        warps = m.warps,
        warp_count = m.warp_count,
        triggers = m.triggers,
        trigger_count = m.trigger_count,
        objects = objects,
        object_count = count,
        scripts = m.scripts,
        script_count = m.script_count,
    ];
}

func with_scripts[m: game_map, scripts: u32, count: u32] return[game_map] {
    return game_map[
        width = m.width,
        height = m.height,
        layer_count = m.layer_count,
        layers = m.layers,
        warps = m.warps,
        warp_count = m.warp_count,
        triggers = m.triggers,
        trigger_count = m.trigger_count,
        objects = m.objects,
        object_count = m.object_count,
        scripts = scripts,
        script_count = count,
    ];
}

func pixels_wide[m: game_map] return[u32] { return m.width * MT_PIXELS; }
func pixels_high[m: game_map] return[u32] { return m.height * MT_PIXELS; }

// ── loading and drawing ──────────────────────────────────────────────────

// copy every layer's tileset into VRAM and program its background
func load[m: game_map] {
    limit[i = 0][i < m.layer_count as i64][i += 1] {
        expr l: map_layer = layer_at[m.layers, i as u32];
        expr sw: u32      = tile::tiles_wide[l.bg_size];
        expr sh: u32      = tile::tiles_high[l.bg_size];
        tileset::load_with[l.ts, l.char_block, l.bpp];
        tile::configure[l.bg, l.priority, l.char_block, l.screen_block, l.bg_size, l.bpp];
        tile::fill_at[tile::screen_block[l.screen_block], sw, sh, 0];
    };
}

// the metatile id at a map cell (0 outside the map)
func metatile_id[m: game_map, layer_index: u32, mx: i32, my: i32] return[u32] {
    if[mx < 0 || my < 0 || mx >= m.width as i32 || my >= m.height as i32] {
        return 0;
    };
    expr l: map_layer = layer_at[m.layers, layer_index];
    return regs::read16[l.metatiles + ((my as u32) * m.width + (mx as u32)) * 2] as u32;
}

func metatile_at_world[m: game_map, layer_index: u32, x: i32, y: i32] return[u32] {
    // Integer division truncates toward zero. World-to-cell conversion must
    // instead floor negative coordinates so points just outside the north or
    // west edge cannot alias cell zero.
    mut mx: i32 = x / MT_PIXELS as i32;
    mut my: i32 = y / MT_PIXELS as i32;
    if[(x < 0) && ((x % MT_PIXELS as i32) != 0)] { set mx = mx - 1; };
    if[(y < 0) && ((y % MT_PIXELS as i32) != 0)] { set my = my - 1; };
    return metatile_id[m, layer_index, mx, my];
}

// the packed attribute word of a map cell (0 outside the map)
func cell_attribute[m: game_map, layer_index: u32, mx: i32, my: i32] return[u32] {
    expr id: u32 = metatile_id[m, layer_index, mx, my];
    if[id == 0] {
        return 0;
    };
    expr l: map_layer = layer_at[m.layers, layer_index];
    return tileset::get_attribute[l.ts, id];
}

func collision_at[m: game_map, layer_index: u32, world_x: i32, world_y: i32] return[u8] {
    expr id: u32 = metatile_at_world[m, layer_index, world_x, world_y];
    if[id == 0] {
        return 255;
    };
    expr l: map_layer = layer_at[m.layers, layer_index];
    return tileset::collision[l.ts, id];
}

func terrain_at[m: game_map, layer_index: u32, world_x: i32, world_y: i32] return[u8] {
    expr id: u32 = metatile_at_world[m, layer_index, world_x, world_y];
    if[id == 0] {
        return 0;
    };
    expr l: map_layer = layer_at[m.layers, layer_index];
    return tileset::terrain[l.ts, id];
}

func encounter_at[m: game_map, layer_index: u32, world_x: i32, world_y: i32] return[u8] {
    expr id: u32 = metatile_at_world[m, layer_index, world_x, world_y];
    if[id == 0] {
        return 0;
    };
    expr l: map_layer = layer_at[m.layers, layer_index];
    return tileset::encounter[l.ts, id];
}

// write the four hardware entries of one metatile into a layer's screen map.
// World coordinates are taken modulo the BG screen size, so a 512x512 hardware
// screen acts as a wrap-around window onto a larger world.
func draw_metatile[m: game_map, layer_index: u32, mx: i32, my: i32] {
    draw_block[m, layer_index, mx, my, mx, my];
}

// byte offset of hardware cell (x, y) in a screen map whose width is 32 or 64
// tiles (64-wide screens are two 32x32 blocks side by side): tile::map_offset
// without the divisions
func screen_offset[wide: bool, x: u32, y: u32] return[u32] {
    mut block: u32 = (y >> 5) + (x >> 5);
    if[wide] {
        set block = ((y >> 5) << 1) + (x >> 5);
    };
    return (block << 11) + ((((y & 31) << 5) + (x & 31)) << 1);
}

/*
 * draw a rectangular block of metatiles; the range is inclusive. This is the
 * streaming hot path (gba::map::draw_chunk, stream): the layer, its screen
 * and its tables are resolved once, and each metatile is then one grid read and
 * four entry copies with shifts and masks (screen sizes are powers of two), the
 * way pokeemerald's DrawMetatile works. Runs from IWRAM (runtime/gba/gba.ld).
 */
func draw_block[m: game_map, layer_index: u32, mx0: i32, my0: i32, mx1: i32, my1: i32] {
    expr l: map_layer  = layer_at[m.layers, layer_index];
    expr sw: u32       = tile::tiles_wide[l.bg_size];
    expr sh: u32       = tile::tiles_high[l.bg_size];
    expr wmask: u32    = sw - 1;
    expr hmask: u32    = sh - 1;
    expr wide: bool    = sw == 64;
    expr map_base: u32 = tile::screen_block[l.screen_block];
    expr defs: u32     = l.ts.metatiles;
    expr grid: u32     = l.metatiles;
    limit[my = my0 as i64][my <= my1 as i64][my += 1] {
        expr inside_y: bool = (my >= 0) && (my < m.height as i64);
        mut row: u32        = 0;
        if[inside_y] {
            set row = grid + (my as u32) * m.width * 2;
        };
        expr ty: u32  = (my as i32 as u32 * 2) & hmask;
        expr ty1: u32 = (ty + 1) & hmask;
        limit[mx = mx0 as i64][mx <= mx1 as i64][mx += 1] {
            mut id: u32 = 0;
            if[inside_y && (mx >= 0) && (mx < m.width as i64)] {
                set id = regs::read16[row + (mx as u32) * 2] as u32;
            };
            mut tl: u16 = 0;
            mut tr: u16 = 0;
            mut bl: u16 = 0;
            mut br: u16 = 0;
            if[id != 0] {
                expr d: u32 = defs + id * 8;
                set tl      = regs::read16[d];
                set tr      = regs::read16[d + 2];
                set bl      = regs::read16[d + 4];
                set br      = regs::read16[d + 6];
            };
            expr tx: u32  = (mx as i32 as u32 * 2) & wmask;
            expr tx1: u32 = (tx + 1) & wmask;
            regs::write16[map_base + screen_offset[wide, tx, ty], tl];
            regs::write16[map_base + screen_offset[wide, tx1, ty], tr];
            regs::write16[map_base + screen_offset[wide, tx, ty1], bl];
            regs::write16[map_base + screen_offset[wide, tx1, ty1], br];
        };
    };
}

// draw every metatile visible through the camera for one layer
func draw_visible_layer[m: game_map, layer_index: u32, cam: camera::camera] {
    expr mx0: i32 = cam.x / MT_PIXELS as i32;
    expr my0: i32 = cam.y / MT_PIXELS as i32;
    expr mx1: i32 = (cam.x + cam.view_w as i32 - 1) / MT_PIXELS as i32;
    expr my1: i32 = (cam.y + cam.view_h as i32 - 1) / MT_PIXELS as i32;
    draw_block[m, layer_index, mx0, my0, mx1, my1];
}

// draw the visible part of all layers
func draw[m: game_map, cam: camera::camera] {
    limit[i = 0][i < m.layer_count as i64][i += 1] {
        draw_visible_layer[m, i as u32, cam];
    };
}

// draw one streaming chunk (CHUNK x CHUNK metatiles) of one layer
func draw_chunk[m: game_map, layer_index: u32, cx: u32, cy: u32] {
    expr mx0: i32 = (cx * CHUNK) as i32;
    expr my0: i32 = (cy * CHUNK) as i32;
    expr mx1: i32 = mx0 + CHUNK as i32 - 1;
    expr my1: i32 = my0 + CHUNK as i32 - 1;
    draw_block[m, layer_index, mx0, my0, mx1, my1];
}

func chunk_x[x: i32] return[u32] { return (x / (CHUNK * MT_PIXELS) as i32) as u32; }
func chunk_y[y: i32] return[u32] { return (y / (CHUNK * MT_PIXELS) as i32) as u32; }

// stream only the chunks around the camera into the hardware screen maps
func stream[m: game_map, cam: camera::camera] {
    expr cx0: u32 = chunk_x[cam.x];
    expr cy0: u32 = chunk_y[cam.y];
    expr cx1: u32 = chunk_x[cam.x + cam.view_w as i32 - 1];
    expr cy1: u32 = chunk_y[cam.y + cam.view_h as i32 - 1];
    limit[cy = cy0 as i64][cy <= cy1 as i64][cy += 1] {
        limit[cx = cx0 as i64][cx <= cx1 as i64][cx += 1] {
            limit[i = 0][i < m.layer_count as i64][i += 1] {
                draw_chunk[m, i as u32, cx as u32, cy as u32];
            };
        };
    };
}

// program the hardware scroll registers for every layer from the camera
func apply_scroll[m: game_map, cam: camera::camera] {
    limit[i = 0][i < m.layer_count as i64][i += 1] {
        expr l: map_layer = layer_at[m.layers, i as u32];
        expr pw: u32      = tile::pixels_wide[l.bg_size];
        expr ph: u32      = tile::pixels_high[l.bg_size];
        tile::scroll[l.bg, (cam.x as u32) % pw, (cam.y as u32) % ph];
    };
}

// ── event lookup ─────────────────────────────────────────────────────────

func get_warp[m: game_map, i: u32] return[warp] {
    @unsafe {
        return deref[bitcast[m.warps + i * (sizeof[warp] as u32), ptr[warp]]];
    };
}

func get_trigger[m: game_map, i: u32] return[trigger_event] {
    @unsafe {
        return deref[bitcast[m.triggers + i * (sizeof[trigger_event] as u32), ptr[trigger_event]]];
    };
}

func get_object[m: game_map, i: u32] return[object_event] {
    @unsafe {
        return deref[bitcast[m.objects + i * (sizeof[object_event] as u32), ptr[object_event]]];
    };
}

func get_script[m: game_map, i: u32] return[map_script] {
    @unsafe {
        return deref[bitcast[m.scripts + i * (sizeof[map_script] as u32), ptr[map_script]]];
    };
}

func inside[x: i32, y: i32, ex: i32, ey: i32, w: u32, h: u32] return[bool] {
    return x >= ex && y >= ey && x < ex + w as i32 && y < ey + h as i32;
}

// the index of the warp cell containing a world point, or -1
func find_warp[m: game_map, x: i32, y: i32] return[i32] {
    limit[i = 0][i < m.warp_count as i64][i += 1] {
        expr w: warp = get_warp[m, i as u32];
        if[inside[x, y, w.x, w.y, EVENT_SIZE as u32, EVENT_SIZE as u32]] {
            return i as i32;
        };
    };
    return 0 - 1;
}

// the index of the trigger rectangle containing a world point, or -1
func find_trigger[m: game_map, x: i32, y: i32] return[i32] {
    limit[i = 0][i < m.trigger_count as i64][i += 1] {
        expr t: trigger_event = get_trigger[m, i as u32];
        if[inside[x, y, t.x, t.y, t.width, t.height]] {
            return i as i32;
        };
    };
    return 0 - 1;
}

// the index of the object event whose 16x16 cell contains a world point, or -1
func find_object[m: game_map, x: i32, y: i32] return[i32] {
    limit[i = 0][i < m.object_count as i64][i += 1] {
        expr o: object_event = get_object[m, i as u32];
        if[inside[x, y, o.x, o.y, EVENT_SIZE as u32, EVENT_SIZE as u32]] {
            return i as i32;
        };
    };
    return 0 - 1;
}

// the script id for a lifecycle kind (0 when the map has none)
func script_for[m: game_map, kind: u32] return[u32] {
    limit[i = 0][i < m.script_count as i64][i += 1] {
        expr s: map_script = get_script[m, i as u32];
        if[s.kind == kind] {
            return s.script;
        };
    };
    return 0;
}

type script_runner = func[u32] return[bool];

// run every script of one lifecycle kind through `run`; returns how many ran
func run_scripts[m: game_map, kind: u32, run: script_runner] return[u32] {
    mut n: u32 = 0;
    limit[i = 0][i < m.script_count as i64][i += 1] {
        expr s: map_script = get_script[m, i as u32];
        if[s.kind == kind && run[s.script]] {
            set n = n + 1;
        };
    };
    return n;
}

/*
 * ── isometric maps ──────────────────────────────────────────────────────
 * Tiled's isometric layout: tile (tx, ty) is a diamond tw x th pixels whose top vertex is at
 *   x = (tx - ty) * tw/2 + map_h * tw/2        y = (tx + ty) * th/2 + top
 * where `top` is how far tall tiles reach above the grid (the map picture starts there).
 * gba-pack generates <map>_iso_x/_iso_y/_iso_tile_x/_iso_tile_y with the constants filled in.
 */

func iso_top_x[tx: i32, ty: i32, tw: i32, map_h: i32] return[i32] {
    return (tx - ty) * (tw / 2) + map_h * (tw / 2);
}

func iso_top_y[tx: i32, ty: i32, th: i32, top: i32] return[i32] {
    return (tx + ty) * (th / 2) + top;
}

// division rounding toward minus infinity
func floor_div[a: i32, b: i32] return[i32] {
    mut q: i32 = a / b;
    if[((a % b) != 0) && ((a < 0) != (b < 0))] {
        set q = q - 1;
    };
    return q;
}

// the tile whose diamond contains pixel (px, py)
func iso_tile_x[px: i32, py: i32, tw: i32, th: i32, map_h: i32, top: i32] return[i32] {
    return floor_div[(px - map_h * (tw / 2)) * th + (py - top) * tw, tw * th];
}

func iso_tile_y[px: i32, py: i32, tw: i32, th: i32, map_h: i32, top: i32] return[i32] {
    return floor_div[(py - top) * tw - (px - map_h * (tw / 2)) * th, tw * th];
}

/*
 * ── staggered and hexagonal maps ────────────────────────────────────────
 * Rows (axis y) or columns (axis x) alternate, every other one shifted by half a tile. For
 * hexagons `side` is Tiled's hexsidelength, 0 for staggered diamonds. `odd` says whether the odd
 * (true) or even rows/columns are the shifted ones; `top` is the headroom above the grid.
 * stagger_box_x/y give the top-left of a tile's cell; stagger_tile_x/y the tile under a pixel
 * (the nearest tile centre: by distance for hexagons, by diamond shape for staggered diamonds).
 */

func stagger_shifted[i: i32, odd: bool] return[bool] {
    return ((i & 1) == 1) == odd;
}

func stagger_box_x[tx: i32, ty: i32, tw: i32, side: i32, axis_x: bool, odd: bool] return[i32] {
    if[axis_x] {
        return tx * ((tw + side) / 2);
    };
    if[stagger_shifted[ty, odd]] {
        return tx * tw + tw / 2;
    };
    return tx * tw;
}

func stagger_box_y[tx: i32, ty: i32, th: i32, side: i32, axis_x: bool, odd: bool, top: i32] return[i32] {
    if[axis_x] {
        if[stagger_shifted[tx, odd]] {
            return ty * th + th / 2 + top;
        };
        return ty * th + top;
    };
    return ty * ((th + side) / 2) + top;
}

// the squared distance (hexagons) or scaled diamond distance (staggered) from pixel (px, py)
// to the centre of tile (tx, ty)
func stagger_cost[
    px: i32,
    py: i32,
    tx: i32,
    ty: i32,
    tw: i32,
    th: i32,
    side: i32,
    axis_x: bool,
    odd: bool,
    top: i32,
] return[i32] {
    expr dx: i32 = px - (stagger_box_x[tx, ty, tw, side, axis_x, odd] + tw / 2);
    expr dy: i32 = py - (stagger_box_y[tx, ty, th, side, axis_x, odd, top] + th / 2);
    expr ax: i32 = if_neg[dx];
    expr ay: i32 = if_neg[dy];
    if[side > 0] {
        return dx * dx + dy * dy;
    };
    return ax * th + ay * tw;
}

func if_neg[v: i32] return[i32] {
    if[v < 0] {
        return 0 - v;
    };
    return v;
}

// which tile (coordinate want_y ? y : x) is nearest to pixel (px, py)
func stagger_tile[
    px: i32,
    py: i32,
    tw: i32,
    th: i32,
    side: i32,
    axis_x: bool,
    odd: bool,
    top: i32,
    want_y: bool,
] return[i32] {
    mut cx: i32 = 0;
    mut cy: i32 = 0;
    if[axis_x] {
        set cx = floor_div[px, (tw + side) / 2];
        set cy = floor_div[py - top, th];
    } else {
        set cx = floor_div[px, tw];
        set cy = floor_div[py - top, (th + side) / 2];
    };
    mut best: i32 = 2147483647;
    mut bx: i32   = cx;
    mut by: i32   = cy;
    limit[j = 0 - 2][j <= 2][j += 1] {
        limit[i = 0 - 2][i <= 2][i += 1] {
            expr c: i32 = stagger_cost[px, py, cx + (i as i32), cy + (j as i32), tw, th, side, axis_x, odd, top];
            if[c < best] {
                set best = c;
                set bx   = cx + (i as i32);
                set by   = cy + (j as i32);
            };
        };
    };
    if[want_y] {
        return by;
    };
    return bx;
}
