# gba-pack: from artist files to ROM resources

`tools/gba/gba-pack` is a host-side asset compiler. It reads PNG and Aseprite images,
Tiled maps and WAV audio and writes what the ROM needs: one binary blob, a Sigma module
of constants and loader functions, and a JSON report. Nothing is transcribed by hand and
no VRAM address or palette slot is chosen by the game author.

    tools/gba/gba-pack assets.toml -o build/assets
    GBA_ASSETS=build/assets/assets.s tools/gba/build_rom.sh game.sig game.gba

A SigScript program (`tools/gba/pack/*.sigs`, run by `build/sigc`; the PNG, Aseprite,
Tiled, WAV and MOD readers are built in). `examples/gba/packdemo/` is a complete game-shaped example;
`sh examples/gba/packdemo/build.sh` packs and builds it.

## Outputs (`-o DIR`, base name from `[pack] name`, default `assets`)

| file | what |
|---|---|
| `assets.bin` | every resource, word aligned, palettes first |
| `assets.s` | `.incbin` of it as symbol `__gba_assets`; `build_rom.sh` links it when `GBA_ASSETS` names this file |
| `assets.sig` | Sigma module: offsets, sizes, VRAM/palette/tile placements as `const`s, and `<name>_load[]`, `<name>_place[]`, `<name>_open[]`, ... functions. Import it as a sibling of your main file: `use[assets];` |
| `assets.json` | the report: per-resource sizes (raw/stored, method), palette banks and colours, VRAM and OBJ tile maps, warnings |

At run time `gba::packed` finds the blob (`packed::blob[]`) and unpacks resources:
raw data is DMA-copied, LZ77 and RLE data is expanded by the BIOS straight into VRAM,
palette RAM or work RAM. Call `load_palettes[]` (or `load_all[]`, which also loads every
sprite and background) once at start-up.

## The manifest (TOML, or the same keys in JSON)

Paths are relative to the manifest.

```toml
[pack]
name = "assets"            # output base name
compress = "auto"          # none | lz77 | rle | huffman | auto (default; the smallest wins, raw if it does not pay)
ewram = [0x02010000, 0x8000]   # where compressed map grids are unpacked (start, bytes); default is the
                               # `assets` region of runtime/gba/ewram.json and an explicit window must stay inside it
mode = "tiled"             # "bitmap" starts OBJ tiles at 512 (modes 3-5 have no lower tiles)
reserve_bg_banks = [0]     # palette banks you fill yourself
reserve_obj_banks = []

[[reserve]]                # memory you use yourself (the text font, a hand-made tile ...)
region = "bg_vram"         # start/size in bytes of the 64 KiB background VRAM
start = 0
size = 1024
# region = "obj_tiles" with start/count in 32-byte tiles

[[sprite]]
name = "hero"
source = "art/hero.aseprite"   # or .png
frame = [16, 16]               # PNG sheets: the frame size (the sheet is cut into a grid)
layer = "Body"                 # Aseprite: draw only this layer (tilemap layers work like any other)
dynamic = false                # true: OBJ tiles come from gba::vram at run time (see below)
dynamic_palette = false        # true: the sprite's bank comes from gba::vram at run time
managed = false                # true: loaded and animated by gba::actor (ACTORS.md)
slices = { box = [2, 2, 8, 8] }   # PNG sprites: named rectangles exported as constants (Aseprite slices come for free)
frames = 8                     # PNG: how many cells (default: all but trailing blank ones)
bpp = 4                        # 4 (default; 15 colours + transparent per bank) or 8
pad = false                    # grow an odd frame size to the next hardware sprite size
quantize = true                # reduce >15-colour art instead of failing
ms = 100                       # PNG: default frame time
animations = { walk = { frames = [0, 1, 2, 1], ms = 120, loop = true } }   # PNG; Aseprite tags are automatic

[[background]]             # a picture up to 512x512 shown by one hardware background
name = "sky"
source = "art/sky.png"
bpp = 4
flips = true               # share mirrored tiles (default)
affine = false             # true: a mode 1/2 rotation-scaling background (8-bit, <= 256 tiles, up to 1024x1024)
wrap = false               # affine: repeat the map instead of leaving the outside transparent
dynamic = false            # true: character block and screen block(s) come from gba::vram at run time

[[panel]]                  # a nine-patch frame (see below)
name = "window"
source = "art/ui.aseprite"
slice = "window"           # an Aseprite slice with a 9-slice centre; or rect = [...] and center = [...]
dynamic_palette = false

[[patch]]                  # a nine-patch drawn with sprites (scalable windows/bubbles in OAM)
name = "box"
source = "art/ui.aseprite"
slice = "box"              # as for [[panel]]; 4-bit, one palette bank (dynamic_palette works)

[[music]]                  # a ProTracker module for gba::music (see AUDIO.md)
name = "song"
source = "music/theme.mod"

[[soundbank]]              # samples for gba::sfx: [[soundbank.sample]] name, source, rate, loop, volume, stream, codec
name = "fx"

[[map]]                    # a Tiled map, in the gba::map model
name = "town"
source = "maps/town.tmj"   # or .tmx; finite or infinite, orthogonal, isometric, staggered or hexagonal, any tile size
dynamic = false            # true: character block and screen blocks from gba::vram at run time
dynamic_palette = false    # true: palette banks from gba::vram at run time (4-bit and 8-bit art)
layers = ["Ground", "Objects"]      # bottom to top, at most 4; default: every tile layer
collision_layer = "Collision"       # not drawn: its tiles' `collision` (or 1) go into the target layer
collision_target = "Ground"         # default: the first layer
grid_compress = "none"              # compress the metatile grids too (unpacked into EWRAM when the map opens)

[[audio]]
name = "blip"
source = "audio/blip.wav"  # PCM 8/16/24-bit, mono or stereo (mixed down)
rate = 16384               # output Hz; 16384 divides the timer clock exactly
codec = "pcm"              # pcm (8-bit) or adpcm (4-bit IMA, decoded into EWRAM by <name>_load[])
voice = 0                  # streamed sounds: direct sound channel A (0) or B (1); two streams can play at once
stream = false             # true: decoded from ROM while it plays, any length (automatic above 65535 samples)
loop = false               # false: stops by itself at the end; true: restarts. Either way call sound::pcm_update[] every frame

[[data]]                   # any file, passed through (optionally compressed)
name = "levels"
source = "levels.bin"
```

## What each stage does

* **Images.** PNG (every colour type and depth, interlaced or not, tRNS) and Aseprite
  (RGBA/grayscale/indexed, layers with visibility and opacity, groups, linked cels, tags)
  decode to 15-bit BGR. Pixels with alpha below 128 are transparent. Aseprite tilemap layers
  are drawn from their tileset (flips included), so a tilemap file works as a sprite, a
  background or a `layer`; slices become `<SPRITE>_SLICE_<NAME>_X/Y/W/H` (and `_PIVOT_X/Y`)
  constants, frame 0's rectangle.
* **Palettes.** Every 8x8 tile (backgrounds, maps) and every sprite sheet asks for a set of
  colours. The packer merges sets across *all* assets into 16-colour banks (slot 0 is
  transparent), reusing a bank when a set fits, and fails with the bank count if it cannot.
  Art over the limit is reduced by median cut (`quantize = false` makes that an error).
  8-bit art shares what is left: it takes the palette entries of every bank the 4-bit art
  and your reservations leave free (one 255-colour palette when there is no 4-bit art), so
  4-bit and 8-bit backgrounds and sprites can be mixed freely.
* **Tiles.** Tiles are de-duplicated, including horizontal/vertical/both mirrors; the map
  entry carries the flip bits. A fully transparent tile is shared across banks and is tile 0.
  Identical sprite frames share one copy.
* **Sprites.** Frames go to 1D-mapped OBJ tile slots (8-bit sprites use even slots). Sizes
  must be one of the 12 hardware shapes. Aseprite tags (forward, reverse, ping-pong) and
  PNG `animations` become tables: `packed::anim_tile[HERO_ANIM_WALK, ticks]` returns the
  tile to show after `ticks` frames (1/60 s per tick), looping or holding the last frame.
* **Maps.** Tile layers are rendered, cut into 16x16 metatiles and de-duplicated with their
  attributes. Tile properties `collision`, `terrain`, `encounter` (ints) and
  `above_objects` (bool) become the packed attribute word; the render byte holds the layer,
  its hardware priority and the above-objects bit. Layer `k` (0 = bottom) uses background
  `n-1-k`. Finite and infinite maps (chunks are flattened to the bounding box of the
  non-empty tiles; object positions are shifted to match), single-image and image-collection
  tilesets (tiles of any size, anchored at the bottom left of their cell as Tiled draws them),
  layer groups, flip flags. Object layers: objects of class `warp` (`dest_map`, `dest_x`, `dest_y`, `flags`),
  `trigger` (`script`, `flags`; the rectangle is the area), `object` (`id`, `sprite`,
  `script`, `movement`, `flags`) and `script` (`kind` = load, frame, warp, trigger, talk or a
  number; `script`) become the map's events. `<map>_open[]` builds the `map::game_map`;
  then `map::load[m]` programs the backgrounds as usual. The map code reads the metatile grids
  in place, so a compressed grid (`grid_compress`) is unpacked into the EWRAM buffer
  (`[pack] ewram`, allocated first fit and reported in the JSON) when `<map>_open[]` runs;
  graphics may be compressed without that.
* **Affine backgrounds.** `affine = true` builds a square 8-bit map (16, 32, 64 or 128 tiles
  a side, one byte per cell, no flips) and `<name>_show[bg, priority]` programs BG2/BG3;
  `gba::affine_bg` sets the matrix (`rotate_scale`, `transform`, `scroll`) and
  `video::mode1[layers]` / `mode2[layers]` select the mode.
* **VRAM and OBJ tiles.** One first-fit allocator per memory: background VRAM (tiles at a
  character block and tile base with the entry numbers adjusted, screen blocks 2 KiB
  aligned, never overlapping) and OBJ tiles. The chosen places are constants in the module
  (`SKY_CHAR_BLOCK`, `HERO_TILE`, `TOWN_LAYER0_BG` ...) and listed in the report.
* **Compression.** GBA BIOS LZ77 (never a displacement of 1, so the VRAM-safe call works),
  RLE and Huffman (4- or 8-bit symbols, whichever is smaller and fits the 6-bit node
  offsets); every compressed blob is decompressed again and compared before the ROM is
  written.
* **Audio.** PCM is signed 8-bit played from ROM; `codec = "adpcm"` stores 4-bit IMA ADPCM
  (half the size) which `<name>_load[]` decodes into EWRAM (`packed::adpcm_run` is the
  decoder, and can decode a long sound in pieces). `<name>_play[]` starts it through
  `sound::pcm_play_n`, which counts samples with timer 1; `sound::pcm_update[]` (once per
  frame) stops a non-looping sound at its end, or restarts a looping one. At most 65535
  samples per sound.
* **Run-time allocation.** Everything above is placed at pack time and `claim_static[]`
  (called by `load_all[]`) tells `gba::vram` what is taken. `dynamic = true` sprites
  and backgrounds are instead placed when you call `<name>_load[]`, which returns false
  when there is no room; `<name>_free[]` gives the memory back and a sprite's
  `<name>_tile[]` / `<name>_anim_tile[]` add the base it got. `gba::vram` can also be
  used directly: `alloc_obj[count, align]`, `alloc_bg[count, align]` (32-byte slots; a
  character block is 512, a screen block 64), `free_*`, `reserve_*`. Dynamic backgrounds
  take a whole character block (their tile numbers start at 0). Maps can also be dynamic: `dynamic = true` reserves their character block and screen blocks when `<map>_open[]` runs, as described in “Placing things at run time”.

## Managed sprites

`managed = true` sprites are loaded and animated by `gba::actor` (see `ACTORS.md`) instead of
being placed at pack time.

## Nine-patch panels

`[[panel]]` cuts a scalable frame (window, menu, bubble) from a picture: an Aseprite slice with a 9-slice
centre, or `rect = [x, y, w, h]` and `center = [x, y, w, h]` (relative to the rect) for a PNG. Every
edge must be a multiple of 8. `<name>_draw[map_base, map_w, map_h, tx, ty, w, h]` writes the tiles of
a w x h tile panel into a background map (corners as drawn, edges and middle repeated); the background
must use the character block `<NAME>_CHAR_BLOCK`. Slices on sprites are exported as
`<SPRITE>_SLICE_<NAME>_X/Y/W/H` (PNG sprites: `slices = { box = [x, y, w, h] }`) and
`actor::touching` / `actor::touches_rect` test them against other actors or rectangles, following
position, origin and flips.

## Isometric, staggered and hexagonal maps, animated tiles

Tiled isometric (diamond), staggered and hexagonal maps (either stagger axis, odd or even rows/columns,
`hexsidelength`; tiles of any size, tall ones overhanging upwards) are drawn into the map picture the way
Tiled draws them; the 16x16 metatile grid is cut from that picture, and a tile's collision/terrain/
encounter properties go to the cell that holds the centre of its cell. Isometric maps get
`<map>_iso_x/_iso_y` (a tile's top vertex) and `<map>_iso_tile_x/_iso_tile_y` (the tile under a pixel);
staggered and hexagonal ones `<map>_tile_x/_tile_y` (the cell's top-left) and `<map>_tile_at_x/_tile_at_y`
(the tile whose centre is nearest a pixel: it may lie outside the map, the game checks). Object positions
are converted to picture pixels.

Tiled tile animations work in every orientation and tile size. All animations of a layer run on one clock;
the packer finds, for each 16x16 cell, the pictures it shows over the common period and keeps only the
cell's own repeating cycle, so a cell touched by one slow animation does not carry the long period of the
whole map. A changing cell is a metatile of four private tiles whose graphics `<map>_animate[ticks]`
swaps (call it once a frame in the vertical blank; it only copies when a picture changed). Cycles whose
common period exceeds 3600 ticks are refused.

## Placing things at run time

`dynamic = true` on a map takes its character block and screen blocks from `gba::vram`
(`<map>_open[]` returns a bool and fills `<map>_map`; `<map>_close[]` gives them back).
`dynamic_palette = true` (backgrounds, maps, sprites, panels, patches) packs the art's colours against a
private palette. 4-bit art takes banks at run time: map entries are rewritten with the chosen banks
(`packed::remap_banks`), a sprite's bank is the variable `<name>_bank`. 8-bit art numbers its colours
1..K and takes as many banks as K needs; its pixels are rewritten through a table of the entries
chosen (`packed::remap_pixels8`), so `<name>_load[]` of such art takes the palette itself. A load that cannot get
everything it needs returns false and takes nothing.

## Streaming

`stream = true` audio (automatic above 65535 samples) is decoded or copied frame by frame while it
plays: `stream::vblank[]` right after the vertical blank, `stream::update[]` afterwards (or
`stream::frame[]`), any length, PCM or ADPCM, looping seamlessly. Two streams can play at once, one on each
direct sound channel (`voice = 0` is channel A with timer 0, `voice = 1` is B with timer 1; each has its
own rate, buffers and ADPCM decoder); `stream::stop[voice]`, `playing[voice]`, `underruns[voice]`. Rates are the ones where a video
frame holds a whole number of samples (5734, 10512, 13379, 18157, 21024, 26758, 31536, 36314, 40137,
42048 Hz); a nearby `rate` is snapped to one.

## Sprite nine-patches

`[[patch]]` is a `[[panel]]` drawn with OBJ sprites: `<name>_draw[first, x, y, w, h]` writes the OAM entries
of a w x h tile panel (at least `<NAME>_MIN_W` x `<NAME>_MIN_H`) from entry `first`, returning how many it
used. A stretch of identical cells (a middle of one cell, the edges along it) is covered with the biggest
of the nine hardware shapes from 8x8 to 32x32 that fit (the sheet holds each such cell pre-repeated for
every shape it can take), so a 10x8 tile window with a one-cell middle takes 16 objects, not 80. A middle
that repeats two or more different cells is one object per cell. One palette bank for the whole picture.

## Not done yet

More than two simultaneous streams (a software mixer), nine-patch middles that repeat two or more
different cells using the big sprite shapes (they take one object per cell), and Tiled maps whose
tile layers use `offset`/parallax or the `render order` options (every map is drawn right-down).

## Tests

`tools/tasks/gba-pack.sigs` runs 71 host tests (readers, compressors, palette packing, flip dedup,
manifest end to end, errors). They are Python: `tests/gba/pack/sigpack.py` runs the packer and,
through `tools/gba/pack/probe.sigs`, its pieces one at a time. The Python modules left in
`tools/gba/pack/` are the tests' fixture writers (`testkit`) and the independent checkers the
emulator tests compare against (`verify`, `audiomodel`, `audiocheck` and their own PNG, Aseprite,
Tiled, ADPCM and MOD readers). `tools/tasks/gba.sigs` also builds Packdemo, runs it in mGBA and
compares VRAM, palette RAM and OAM with the source pictures, and checks an 8-bit
background and sprite pixel for pixel on the emulator's screen. Three more ROM projects
(`tests/gba/pack/fixture_feat.py`) cover the newer features: a rotated affine background and
mixed 4-bit/8-bit art (screens compared pixel for pixel), and a run-time ROM whose memory is
checked by `check_rt.py` (dynamic allocation against a first-fit model, Huffman through the
BIOS, ADPCM against the reference decoder, a sound stopping on time, an infinite Tiled map with
a collection tileset and LZ77 grids, an Aseprite tilemap).
