/*
 * gba/tileset — reusable 8x8 graphics, 16x16 metatiles and their
 * attributes. This is the data half of the map model; gba::tile remains
 * the hardware layer and gba::map renders with both.
 *
 * A tileset owns:
 *   * `graphics`: an array of 8x8 hardware tiles (32 bytes each at 4 bpp,
 *     64 at 8 bpp), in ROM or anywhere the game keeps it. load[] copies it
 *     into a GBA character block.
 *   * `metatiles`: 16x16 pictures, each stored as four hardware map entries
 *     in this order: top-left, top-right, bottom-left, bottom-right. An entry
 *     is exactly a BG map entry: tile number, h/v mirror, palette bank.
 *   * `attributes`: one packed u32 per metatile with collision, terrain,
 *     encounter and rendering metadata.
 *
 *   mut grass = tileset::tileset[
 *       graphics = bitcast[addr[gfx[0]], u32],
 *       num_tiles = 16,
 *       metatiles = bitcast[addr[mts[0]], u32],
 *       num_metatiles = 8,
 *       attributes = bitcast[addr[attrs[0]], u32]];
 *   tileset::define[grass, 1, tl, tr, bl, br];
 *   tileset::define_attribute[grass, 1, 1, 2, 3, tileset::render[0, 1, false]];
 *   tileset::load[grass, 0];       // into character block 0
 */

use[gba::tile];
use[gba::dma];
use[gba::regs];

// metatile size
const SIZE: u32  = 16; // pixels
const TILES: u32 = 2;  // 2 x 2 hardware tiles
const ENTRY: u32 = 2;  // bytes per hardware map entry

// quadrants inside a metatile
const TOP_LEFT: u32     = 0;
const TOP_RIGHT: u32    = 1;
const BOTTOM_LEFT: u32  = 2;
const BOTTOM_RIGHT: u32 = 3;

// attribute field layout (u32)
const COLLISION_SHIFT: u32 = 0;
const TERRAIN_SHIFT: u32   = 8;
const ENCOUNTER_SHIFT: u32 = 16;
const RENDER_SHIFT: u32    = 24;

// render byte layout: layer (low nibble), priority (bits 4-5), above objects
const RENDER_LAYER_MASK: u32     = 15;
const RENDER_PRIORITY_SHIFT: u32 = 4;
const RENDER_PRIORITY_MASK: u32  = 3;
const RENDER_ABOVE_OBJECTS: u32  = 128;

store tileset {
    graphics:      u32; // address of the first 8x8 tile
    num_tiles:     u32;
    metatiles:     u32; // address of four u16 entries per metatile
    num_metatiles: u32;
    attributes:    u32; // address of one u32 per metatile
}

func tileset_new[graphics: u32, num_tiles: u32, metatiles: u32, num_metatiles: u32, attributes: u32] return[tileset] {
    return tileset[
        graphics = graphics,
        num_tiles = num_tiles,
        metatiles = metatiles,
        num_metatiles = num_metatiles,
        attributes = attributes,
    ];
}

func valid[ts: tileset, id: u32] return[bool] {
    return id < ts.num_metatiles;
}

// the address of the four map entries of metatile `id`
func definition[ts: tileset, id: u32] return[u32] {
    return ts.metatiles + id * (TILES * TILES * ENTRY);
}

// the address of the packed attributes of metatile `id`
func attribute_address[ts: tileset, id: u32] return[u32] {
    return ts.attributes + id * 4;
}

// ── building metatiles ───────────────────────────────────────────────────

// one hardware map entry (tile number, palette bank, mirror bits)
func hardware_entry[t: u32, palette: u16, hflip: bool, vflip: bool] return[u16] {
    return tile::entry[t, palette, hflip, vflip];
}

// define metatile `id` from its four hardware entries
func define[ts: tileset, id: u32, tl: u16, tr: u16, bl: u16, br: u16] {
    expr a: u32 = definition[ts, id];
    regs::write16[a, tl];
    regs::write16[a + 2, tr];
    regs::write16[a + 4, bl];
    regs::write16[a + 6, br];
}

// define one quadrant (TOP_LEFT .. BOTTOM_RIGHT) of metatile `id`
func set_entry[ts: tileset, id: u32, quadrant: u32, e: u16] {
    regs::write16[definition[ts, id] + quadrant * 2, e];
}

func get_entry[ts: tileset, id: u32, quadrant: u32] return[u16] {
    return regs::read16[definition[ts, id] + quadrant * 2];
}

// the hardware tile number in a metatile quadrant
func tile_number[ts: tileset, id: u32, quadrant: u32] return[u32] {
    return tile::entry_tile[get_entry[ts, id, quadrant]];
}

func palette[ts: tileset, id: u32, quadrant: u32] return[u16] {
    return tile::entry_palette[get_entry[ts, id, quadrant]];
}

func hflip[ts: tileset, id: u32, quadrant: u32] return[bool] {
    return tile::entry_hflip[get_entry[ts, id, quadrant]];
}

func vflip[ts: tileset, id: u32, quadrant: u32] return[bool] {
    return tile::entry_vflip[get_entry[ts, id, quadrant]];
}

// ── attributes ───────────────────────────────────────────────────────────

// the packed attribute word from its four fields
func attribute[collision: u8, terrain: u8, encounter: u8, render: u8] return[u32] {
    return (collision as u32) |
        ((terrain as u32) << TERRAIN_SHIFT) |
        ((encounter as u32) << ENCOUNTER_SHIFT) |
        ((render as u32) << RENDER_SHIFT);
}

// the render byte: which map layer draws the metatile, its priority and
// whether it is drawn above object sprites
func render[layer: u32, priority: u32, above_objects: bool] return[u8] {
    mut r: u32 = layer & RENDER_LAYER_MASK;
    set r      = r | ((priority & RENDER_PRIORITY_MASK) << RENDER_PRIORITY_SHIFT);
    if[above_objects] {
        set r = r | RENDER_ABOVE_OBJECTS;
    };
    return r as u8;
}

func define_attribute[ts: tileset, id: u32, collision: u8, terrain: u8, encounter: u8, render: u8] {
    regs::write32[attribute_address[ts, id], attribute[collision, terrain, encounter, render]];
}

func set_attribute[ts: tileset, id: u32, a: u32] {
    regs::write32[attribute_address[ts, id], a];
}

func get_attribute[ts: tileset, id: u32] return[u32] {
    return regs::read32[attribute_address[ts, id]];
}

func collision[ts: tileset, id: u32] return[u8] {
    return ((get_attribute[ts, id] >> COLLISION_SHIFT) & 255) as u8;
}

func terrain[ts: tileset, id: u32] return[u8] {
    return ((get_attribute[ts, id] >> TERRAIN_SHIFT) & 255) as u8;
}

func encounter[ts: tileset, id: u32] return[u8] {
    return ((get_attribute[ts, id] >> ENCOUNTER_SHIFT) & 255) as u8;
}

func render_bits[ts: tileset, id: u32] return[u8] {
    return ((get_attribute[ts, id] >> RENDER_SHIFT) & 255) as u8;
}

// the map layer that should draw this metatile
func render_layer[ts: tileset, id: u32] return[u32] {
    return (render_bits[ts, id] as u32) & RENDER_LAYER_MASK;
}

func render_priority[ts: tileset, id: u32] return[u32] {
    return ((render_bits[ts, id] as u32) >> RENDER_PRIORITY_SHIFT) & RENDER_PRIORITY_MASK;
}

func render_above_objects[ts: tileset, id: u32] return[bool] {
    return ((render_bits[ts, id] as u32) & RENDER_ABOVE_OBJECTS) != 0;
}

// collision code 0 means walkable; every other code is chosen by the game
func solid[ts: tileset, id: u32] return[bool] {
    return collision[ts, id] != 0;
}

// ── loading graphics ─────────────────────────────────────────────────────

// copy the 8x8 tiles into character block n (0..3) of VRAM
func load[ts: tileset, char_block_no: u32] {
    load_with[ts, char_block_no, tile::BPP_4];
}

func load_with[ts: tileset, char_block_no: u32, bpp: u16] {
    tile::load_graphics[char_block_no, ts.graphics, ts.num_tiles, bpp];
}

// copy the 8x8 tiles into an arbitrary destination (e.g. a different VRAM
// address, or another memory area for staging)
func load_to[ts: tileset, dst: u32, bpp: u16] {
    mut bytes: u32 = ts.num_tiles * 32;
    if[bpp == tile::BPP_8] {
        set bytes = ts.num_tiles * 64;
    };
    dma::copy32[dst, ts.graphics, bytes / 4];
}

// the address of hardware tile t in the tileset's source graphics
func graphic[ts: tileset, t: u32] return[u32] {
    return ts.graphics + t * 32;
}
