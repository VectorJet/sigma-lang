/*
 * gba — Game Boy Advance support (arm32, no OS): memory map and
 * registers, video (modes 0, 3, 4), text, DMA, sprites, buttons. Separate
 * modules, imported by path when needed: gba::tile (the low-level tiled
 * background hardware: screen sizes up to 512x512, character/screen blocks),
 * gba::tileset (8x8 graphics, 16x16 metatiles and attributes),
 * gba::camera (world/screen coordinates), gba::map (layers,
 * loading, chunk streaming, warps/triggers/objects/scripts),
 * gba::sound, gba::timer, gba::irq, gba::save (SRAM,
 * Flash 64K/128K, EEPROM, and a recoverable record store),
 * gba::fixed, gba::alloc (a bounded EWRAM heap for the ordinary
 * libsig allocators and collections), gba::ewram (the generated EWRAM
 * ownership map shared by the runtime, asset compiler and subsystems).
 * Build ROMs with tools/gba/build_rom.sh.
 */

export use[
    EWRAM,
    FRAME_COUNT,
    IO,
    IWRAM,
    OAM,
    PALRAM,
    REG_DISPCNT,
    REG_DISPSTAT,
    REG_IE,
    REG_IF,
    REG_IME,
    REG_KEYINPUT,
    REG_VCOUNT,
    VRAM,
    read16,
    read32,
    read8,
    write16,
    write32,
    write8,
    from gba::regs
];
export use[
    HEIGHT,
    WIDTH,
    back_page,
    clear,
    fill_rect,
    flip,
    frames,
    get_pixel,
    mode0,
    mode3,
    mode4,
    objects,
    pixel,
    rgb,
    set_color,
    set_target,
    wait_vblank,
    from gba::video
];
export use[
    KEY_A,
    KEY_B,
    KEY_DOWN,
    KEY_L,
    KEY_LEFT,
    KEY_R,
    KEY_RIGHT,
    KEY_SELECT,
    KEY_START,
    KEY_UP,
    held,
    pressed,
    from gba::input
];
export use[draw, glyph, number from gba::text];
export use[copy32, fill32 from gba::dma];
export use[
    FIRST_TILE,
    OBJ_PALETTE,
    OBJ_TILES,
    SQUARE,
    TALL,
    WIDE,
    hide,
    hide_all,
    move_to,
    obj_color,
    place,
    tile_fill,
    tile_row,
    from gba::sprite
];
export use[affine, art, mirror, rotate_scale, set_matrix, set_tile from gba::sprite];
