# Game Boy Advance (arm32)

Sigma programs build into GBA ROMs: `sigc -t arm32 -S` -> sigIL, `sigil -t arm32 -F`
-> ARMv4T assembly, GNU as/ld -> binary, `gbafix` -> valid header.

    tools/gba/build_rom.sh examples/gba/pong.sig pong.gba [-O0|-O1|-O2]
    mgba-qt pong.gba

The finished game is `examples/gba/starfall.gba` (D-pad left/right to dodge, START to begin).

| file | what |
|---|---|
| `runtime/gba/crt0.s` | header gap, stacks, WAITCNT, IWRAM code + .data copy, .bss zero, irq handler (per-source counters, vblank counter at 0x03007FF4), `__gba_vblank_wait`, `__gba_intr_wait`, `__gba_irq_count`, save-device tag |
| `runtime/gba/gba.ld` | ROM at 0x08000000; the per-frame `gba` modules (regs, video, dma, text, input, irq, save, sprite placement) and `iwram_*` functions run from IWRAM; the rest stays in ROM |
| `runtime/gba/ewram.json` | the one EWRAM ownership map: every subsystem's window, contiguous and non-overlapping over all 256 KiB. `runtime/gba/ewram.sigil`, `sigma/lib/gba/ewram.sig` and the asset compiler's default are generated from or read this file |
| `runtime/gba/rt_gba.sigil` | panic hooks (the screen turns one colour per failure), memcpy/memzero, a bump allocator confined to the map's `runtime` region (0x02000000..0x02010000) |
| `sigma/lib/gba*` | `use[gba]`: regs, video (modes 0/3/4, flip, palette), text (8x8 font), dma, input, sprite (OAM, art from text, animation). Imported by path: `gba::tile` (the low-level tiled-background hardware: 32x32/64x32/32x64/64x64 screens up to 512x512 pixels, any character/screen block, scrolling, tile text), `gba::tileset` (reusable 8x8 graphics, 16x16 metatiles built from hardware entries, collision/terrain/encounter/render attributes), `gba::camera` (world and screen coordinates, follow and clamp), `gba::map` (multiple layers, loading, chunk/region streaming, warps, triggers, object events and map scripts), `gba::overworld` (collision-aware grid steps, D-pad movement, facing, actor sync and event lookup), `gba::dialogue` (framed windows, word-wrapped pages and wraparound choices), `gba::world` (story flags, script variables, stack inventory and versioned record saves), `gba::event` (bounded bytecode for waits, branches, text yields and world-state actions), `gba::battle` (speed-sorted turn order, damage, guarding, healing and battle phases), `sound` (channels 1-4, wave RAM, streamed PCM), `timer` (free-running clock, timer interrupts), `irq` (per-source interrupt counters, sleep until an interrupt, keypad interrupt), `save` (SRAM, Flash 64K/128K, EEPROM and a recoverable record store), `fixed` (24.8, sin/cos), `packed` (runtime for `gba-pack` resources: locate the ROM blob, BIOS LZ77/RLE/Huffman unpacking, ADPCM decoding, animation tables), `actor` (the sprite manager: sheet handles, OBJ tile and palette allocation, animation clips, camera, optional top-down Y-sort, shadow OAM; see `ACTORS.md`), `stream` (ROM-streamed PCM/ADPCM of any length, two voices), the audio engine (`mixer`, `feed`, `music`, `sfx`, `audio`; software mixing, a ProTracker sequencer, effects with priorities, ring-buffered streaming; see `AUDIO.md`), `patch` (sprite nine-patches), `vram` (run-time allocator for background VRAM and OBJ tiles), `affine_bg` (rotating/scaling backgrounds, `video::mode1/mode2`), `alloc` (bounded EWRAM heap: `default_allocator[]` for `vector`/`hashmap`/`tree`/`queue`, plus `new_arena`/`new_pool`); sprites also do rotation/scaling (`affine`, `rotate_scale`) |
| `tools/gba/gba-pack` | the asset compiler: PNG/Aseprite sprites and backgrounds, Tiled maps, WAV audio -> palettes, de-duplicated tiles, compressed blob + generated Sigma module (see `PACK.md`); runtime half is `gba::packed` |
| `examples/gba/` | colors, pong (sprites), breakout (mode 4, layer + DMA), **packdemo** (a scrolling Tiled map, Aseprite hero and PNG sky, all from `gba-pack`), **starfall** (the complete small game: mode 0 + sprites + sound + SRAM) |
| `examples/gba/starfall.gba` | the built Starfall ROM |

## Tests

`tools/tasks/gba.sigs` (not part of `make test`: needs a virtual display and TCP port 2345;
skips when `mgba-qt`, `xvfb-run`, `gdb-multiarch` or ImageMagick are missing;
`make install-deps <distro> dev` installs them and `gbafix`, except mGBA on Fedora).

`tools/tasks/gba-build.sigs` (part of `make ci`) is the no-emulator build gate: it links the
Packdemo and every other GBA ROM, including `tests/gba/unwind.sig`, which forces libgcc's
`_divdi3.o` and its `.ARM.exidx` unwind table into the link. It skips when the ARM
toolchain or `gbafix` is missing.

* `run_check.sh rom elf "addr-or-symbol=0xHALF,..."` runs the ROM in mGBA with its gdb stub,
  stops at `__main_returned` (or `HALT=symbol`, `SKIP=n` hits ignored) and compares halfwords.
  Build with `GBA_STOPS="symbol ..."` to keep a small function out of line, so it has an address.
* `screenshot.sh rom out.png` + `check_pixels.py` check what is on screen (3x scale).
* mGBA writes `<rom>.sav` for whichever backup device the ROM declares; `run_check.sh` deletes it
  first (`KEEP_SAV=1` keeps it), so runs are deterministic.
* mGBA cannot be given button presses over the stub (KEYINPUT is read-only), so input is
  only tested idle; game logic is tested at named functions (`bounce`, `brick_hit`).

## Save data

`gba::save` speaks to the cartridge's backup device. The ROM header names it, and
`tools/gba/build_rom.sh` writes that tag from `GBA_SAVE` (`sram` by default, `flash64`,
`flash128`, `eeprom`). Keep the tag and the backend a program selects in step:

    GBA_SAVE=flash128 tools/gba/build_rom.sh game.sig game.gba

    use[gba::save];
    op save::use_flash128[];                       // or use_sram / use_flash64 / use_eeprom8k
    op save::write_record[addr[payload[0]], 256];  // two slots, newest wins, older copy kept
    expr n = save::read_record[addr[payload[0]], 256];

`read_bytes`/`write_bytes`/`erase_sector` are the raw device interface; `write_record`
adds a header with magic, format version, sequence and CRCs, so a torn write falls back to
the previous copy. Only the sectors a new copy touches are erased. The save code runs from
IWRAM because the cartridge bus cannot serve save and ROM accesses at once.

`gba::world` is a small RPG-oriented payload on top of that record API: 256
story flags, 16 u32 script variables, 16 inventory stacks (99 items per stack),
current map ID, player position and playtime. `save_game[]` checks the device's record capacity,
serializes a versioned 176-byte payload and writes it as a recoverable record;
`load_game[]` checks both record length and game-data version before replacing
live state. SRAM, either Flash size, and EEPROM512/EEPROM8K fit this payload.
Item grants and removals are atomic: an oversized grant or insufficient removal
returns `false` without changing the bag. Item IDs are game-owned; ID zero is
reserved for an empty slot. `world::init[]` starts a fresh game state.

## Turn-based battle core

`gba::battle` supports four party slots and four enemy slots. The game
calls `reset[]`, loads combatants with their IDs and stats, then calls `begin[]`.
Initiative is rebuilt each round in descending speed order; equal speeds preserve
party-slot then enemy-slot order. `id_of[]`, `hp_of[]` and `max_hp_of[]` expose
unit data for the battle UI. `current[]` packs the active side in bits 8..15 and slot
in bits 0..7. Submit `ATTACK`, `GUARD`, `HEAL` or `FLEE` through `act[]`.
Attacks use `max(1, attack * power / (defense + 10))`; guarding halves the next
hit, rounded up; healing is a flat amount capped at max HP. `phase[]` reports
active, won, lost or fled.

The library deliberately does not prescribe accuracy, critical hits, elemental
types, status effects, move/item definitions, animations or enemy AI. Your game
chooses those rules and submits the resulting action to the turn core. The
module is stateful (one active battle at a time), fixed-capacity and allocation
free.

```sig
use[gba::battle];

op battle::set_party[0, hero_id, 32, 32, 14, 8, 20];
op battle::set_enemy[0, foe_id, 20, 20, 10, 6, 12];
if[battle::begin[]] {
    expr actor = battle::current[];
    // Choose an action for actor's side/slot; enemy AI is game-owned.
    op battle::act[battle::ATTACK, battle::ENEMY, 0, 40];
};
```

## Story event bytecode

`gba::event` runs fixed-width instructions from a ROM-resident table. Each
instruction is four u32 words `[opcode, a, b, c]`; the interpreter executes at
most one instruction per frame. It supports waits, story flags, script vars,
inventory changes, map/player position, unconditional/conditional branches
and text yields. `SAY` pauses the runner with a game-owned text ID; the game looks
that ID up in its own text table, draws it with `gba::dialogue`, then calls
`event::resume[]`. Failed item operations or invalid opcodes stop the script
with `event::failed[]` set. Scripts are data, so map object/event script IDs can
select the instruction table without embedding story logic in the standard
library.

```sig
use[gba::event];

mut script: event::runner;
@unsafe {
    set script = event::start[bitcast[addr[chapter_intro[0]], u32], CHAPTER_INTRO_COUNT];
};
limit[event::is_running[script] && event::is_waiting[script] == false] {
    set script = event::tick[script];
    // When is_waiting[] becomes true, resolve text_id[] and draw the message.
    // Call event::resume[script] only after the message/choice is complete.
};
```

## Memory

There is no OS heap on the GBA. EWRAM ownership is defined once in
`runtime/gba/ewram.json` (and exposed as `gba::ewram`); the runtime's
closure allocator, gba-pack's unpack buffers, the audio engine, the actor
manager and `gba::alloc` each derive their window from that map. The map
is contiguous and non-overlapping over all 256 KiB:

| region | range | owner |
|---|---|---|
| `runtime` | `0x02000000`..`0x02010000` | `__sigma_alloc` |
| `assets` | `0x02010000`..`0x02018000` | gba-pack `[pack] ewram` |
| `audio_stream` | `0x02018000`..`0x02019000` | `gba::stream`/`feed` |
| `audio_mixer` | `0x02019000`..`0x0201B000` | `gba::mixer` |
| `audio_sfx` | `0x0201B000`..`0x0201B800` | `gba::sfx` |
| `audio_music` | `0x0201B800`..`0x0201C000` | `gba::music` |
| `actors` | `0x0201C000`..`0x02020000` | `gba::actor` |
| `heap` | `0x02020000`..`0x02040000` | `gba::alloc` |

`gba::alloc` puts the existing libsig allocators over the map's `heap`
region.

    use[gba::alloc];
    use[vector_new from std::collections::vector];
    mut xs = vector_new[i64][alloc::default_allocator[]];

`default_allocator[]` is a `fixed` bump allocator: allocation never grows past
the window, and an oversized request returns `OutOfMemory`. `new_arena[]` and
`new_pool[osz, align]` build the usual arena and pool over it, and
`init_at[start, len]` chooses a different window. Use `used[]`, `capacity[]`
and `reset[]` to budget and reclaim; `reset[]` only takes effect once every
block has been freed. Keep an arena or pool value in a global or a long-lived
local: its address is the allocator context.

The same `vector`, `queue`, `hashmap` and `tree` code therefore runs on the GBA
and on the hosted targets; only the allocator value changes.

## Performance rules

The CPU is 16 MHz and sigil has no inliner; every `+ - *` is overflow-checked. Keep per-frame
work small: DMA for fills and copies, sprites for moving objects, word-wide VRAM writes,
`+% -% *%` and direct `volatile_store` in hot loops, hot code in IWRAM. Bitmap-mode VRAM
only takes 16/32-bit writes (a byte write is ignored or smeared).

## Map model

`gba::tile` is the hardware layer: `configure[]` sets a background's
priority, character block, screen block, 32x32/64x32/32x64/64x64 screen size
and 4/8 bpp; `put_at[]`/`get_at[]`/`fill_at[]` address a map of any of those
sizes (a 64x64 map is four screen blocks in hardware 2x2 order).

Above it, the game model is built from three modules:

    use[gba::tile];
    use[gba::tileset];
    use[gba::camera];
    use[gba::map];

* A `tileset` holds reusable 8x8 graphics, four hardware entries per 16x16
  metatile, and one packed attribute word per metatile (collision, terrain,
  encounter, rendering layer/priority/above-objects). `define[]`,
  `define_attribute[]` and `load[]` build and upload one.
* A `map_layer` names a background, a tileset and a `width * height` u16 grid
  of metatile ids. `game_map` joins one or more layers with warps, triggers,
  object events and map scripts.
* `camera` stores a world-space position and viewport; `screen_x[cam, wx]`
  converts to screen space and `follow[cam, x, y]` centers and clamps it.
* `map::load` uploads tilesets and programs the backgrounds. `map::stream`
  redraws only the 128x128-pixel chunks around the camera, `map::draw_chunk`
  redraws one chunk, and `map::apply_scroll` feeds the camera to the BG scroll
  registers. Worlds larger than the 512x512-pixel hardware screen wrap through
  the screen map while chunk streaming keeps the visible part current.
* `find_warp`, `find_trigger` and `find_object` locate world-space events;
  `script_for` selects a lifecycle script and `run_scripts` runs every script
  of a kind through a `func[u32] return[bool]` callback.

`tests/gba/map.sig` exercises the whole model, including 64x64 hardware maps,
two layers, streaming and event/script lookup.

## Top-down movement

`gba::overworld` keeps a player controller as a small value. It checks the
destination metatile collision attribute before starting a step, turns toward
blocked cells without moving, clamps the final tick to the exact tile boundary,
and offers object/trigger/warp lookup for the current cell or the cell in front
of the player:

```sig
use[gba::input];
use[gba::overworld];

mut player = overworld::with_speed[overworld::new[32, 48], 2];
op actor::set_y_sort[true];
limit[1 == 1] {
    set player = overworld::request_keys[player, world, 0, input::held[]];
    set player = overworld::tick[player];
    op overworld::sync_actor[player, hero_actor];
    op actor::frame[];
};
```

Positions are the top-left of a 16x16 footprint and must be tile-aligned when
starting a step. Collision code 0 is walkable; every nonzero code, including
out-of-bounds cells, blocks movement. When several D-pad directions are held,
the controller chooses Up, Down, Left, then Right; it never produces a diagonal
step. `with_speed` clamps movement to 1..16 pixels per frame. The controller
does not own story state or run scripts: game code still decides what to do
with `object_ahead`, `trigger_here` and `warp_here` results.

## Dialogue and choices

`gba::dialogue` is a mode-0 tiled-background renderer, not a bitmap overlay.
`open[x, y, width, height, bg, priority, border, fill, accent, foreground]`
allocates one character block, one screen block and one BG palette bank from
`gba::vram`. Coordinates and dimensions are pixels, must be multiples of
8, and the window must fit inside the 256x256-pixel BG screen. Choose a BG layer
that the map does not use, enable it in the `video::mode0[]` layer mask, and
open the window after `assets::load_all[]` so its static VRAM claims are already
registered. Check `window.valid`; call `close[]` when the window is no longer
needed.

`draw_page[window, message, offset]` returns the next byte offset; keep that
offset in game state and pass it back after the player confirms the page. The
final page returns `len[message]`. Choice labels are newline separated, and
`move_choice[selected, count, keys]` wraps selection at both ends (Up wins if
both vertical directions are held). Text is byte-oriented ASCII; the built-in
font folds lowercase to uppercase. The module draws UI only; the story script
owns confirm/cancel semantics and the action for each choice.

```sig
use[gba::video];
use[gba::dialogue];

expr box = dialogue::open[8, 104, 224, 48, 3, 0,
    video::rgb[31,31,31], video::rgb[2,4,10],
    video::rgb[10,18,28], video::rgb[31,31,31]];
// Keep BG0 (world) and enable BG3 (dialogue).
op video::mode0[9];
op dialogue::draw_window[box];
mut offset: u32 = 0;
mut selected: u32 = 0;
// Draw the current page; advance offset on the A-button press.
set offset = dialogue::draw_page[box, message, offset];
op dialogue::draw_choices[box, "TALK\\nLEAVE\\nLOOK", 3, selected];
set selected = dialogue::move_choice[selected, 3, pressed_keys];
op dialogue::close[box];
```

## Language notes learned the hard way

Reserved words: `base`, `size`, `step`. Integer literals default to i64 (type consts `u32`
for addresses). `&` and `|` need parentheses next to `==`. `limit[i = 0][i < n][i += 1]`.
