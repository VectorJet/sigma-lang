#!/bin/sh
# Build the GBA test ROMs from tests/gba and check them in mGBA (headless).
# Skips (exit 0) when the ARM binutils or the mGBA tooling are missing.
cd "$(dirname "$0")/../.." || exit 1
command -v arm-none-eabi-ld >/dev/null 2>&1 || { echo "SKIP: no arm-none-eabi binutils"; exit 0; }

# where the memory dumps below stop (build_rom.sh keeps them out of line)
GBA_STOPS="all_done frame_done"
export GBA_STOPS

# check <name> <halt-symbol> <check>...   (build tests/gba/<name>.sig, then run)
check() {
	name=$1; halt=$2; shift 2
	GBA_STOPS="$GBA_STOPS $halt ${THEN:-}" tools/gba/build_rom.sh "tests/gba/$name.sig" "build/gba/$name.gba" >/dev/null || { echo "FAIL: $name: build"; exit 1; }
	KEEP_SAV=${KEEP_SAV:-} HALT=$halt SKIP=${SKIP:-0} THEN=${THEN:-} THEN_SKIP=${THEN_SKIP:-0} tools/gba/run_check.sh "build/gba/$name.gba" "build/gba/$name.elf" "$@"
	rc=$?
	# some shells keep `VAR=x check ...` assignments after the call: do not let them leak
	unset KEEP_SAV SKIP THEN THEN_SKIP GBA_SAVE
	[ $rc = 77 ] && { echo "SKIP: mGBA tooling missing"; exit 0; }
	[ $rc = 0 ] || { echo "FAIL: $name"; exit 1; }
	echo "PASS $name"
}

check colors __main_returned "0x06000000=0x0000" "0x0600001e=0x0001,0x0402"
check overflow __gba_hang "0x06000000=0x7fe0" "0x06012bfe=0x7fe0"
check data __main_returned "0x06000000=0x3039,0x0000,0x303a,0x0000,0x0000,0x0000,0x303a,0x0000"
# gba from a program: blue screen, red rectangle at (10,20) 30x40, no buttons held
check lib __main_returned "0x06000000=0x7c00" "0x06002592=0x7c00" "0x06002594=0x001f" "0x06002776=0x001f" "0x060025d0=0x7c00" "0x06007094=0x7c00" "0x02000000=0x0000"
# text: "Hi 42" at (0,0) in white on black; H is #...# on its first row, number() returns x = 40
check text __main_returned "0x06000000=0x0000,0x7fff,0x0000,0x0000,0x0000,0x7fff,0x0000" "0x02000000=0x0028,0x0000"
# effect handlers: 42 = every resumed and aborted value is right; the defers'
# log is 112112, the last three written on the way out of an abort
check handlers __main_returned "0x02000000=0x002a,0x0000,0xb5f0,0x0001"
# Mode-0 dialogue UI: a VRAM character block, screen block and BG palette are
# allocated and released/reused; a long message advances over three pages;
# actual BG map entries contain the generated frame, glyph, accent and fill
# tiles; and a three-choice cursor wraps in both directions.
check dialogue __main_returned \
	"0x02000000=0x0001,0x0000,0x0000,0x0000,0x0200,0x0000,0x0000,0x0000,0x0001,0x0000,0x0035,0x0000,0x0041,0x0000,0x0043,0x0000" \
	"0x02000020=0x0042,0x0000,0x0001,0x0000,0x0001,0x0000,0x00e5,0x0000,0x0044,0x0000,0x0002,0x0000,0x0000,0x0000,0x0000,0x0000" \
	"0x02000040=0x0000,0x0000,0x7fff,0x0000,0x0001,0x0000,0x0000,0x0000,0x0200,0x0000,0x0000,0x0000,0x0000,0x0000,0x0000,0x0000"
# World state: stack grants, insufficient-capacity/quantity failures without
# mutation, story flags, variables, position and playtime survive save/load.
check world __main_returned \
	"0x02000000=0x0001,0x0000,0x0000,0x0000,0x00fa,0x0000,0x0001,0x0000,0x0064,0x0000,0x0000,0x0000,0x0064,0x0000,0x000e,0x0000" \
	"0x02000020=0x0007,0x0000,0x0030,0x0000,0x0001,0x0000,0x0000,0x0000,0xe272,0x0001,0x00e0,0x0000,0x0080,0x0000,0x007b,0x0000" \
	"0x02000040=0x0001,0x0000,0x0000,0x0000,0x0000,0x0000,0x0000,0x0000,0x0001,0x0000,0x0001,0x0000,0x0000,0x0000,0xe272,0x0001" \
	"0x02000060=0x0064,0x0000,0x000e,0x0000,0x0007,0x0000,0x0030,0x0000,0x00e0,0x0000,0x0080,0x0000,0x007b,0x0000,0x002a,0x0000"
# Event VM: one instruction per frame, a two-frame wait, text-ID yield/resume,
# conditional branch, item grant, position update and a failed atomic TAKE.
check event __main_returned \
	"0x02000000=0x0004,0x0000,0x0001,0x0000,0x004d,0x0000,0x0005,0x0000" \
	"0x02000010=0x0008,0x0000,0x0000,0x0000,0x0000,0x0000,0x0001,0x0000" \
	"0x02000020=0x002a,0x0000,0x0003,0x0000,0x0080,0x0000,0x0060,0x0000" \
	"0x02000030=0x0000,0x0000,0x0001,0x0000,0x0003,0x0000,0x0011,0x0000"
# Turn-based battle core: stable speed order, damage formula, one-hit guard,
# capped heal, next-round initiative rebuild and the flee terminal phase.
check battle __main_returned \
	"0x02000000=0x0001,0x0000,0x0000,0x0000,0x0001,0x0000,0x000e,0x0000" \
	"0x02000010=0x000b,0x0000,0x0100,0x0000,0x0001,0x0000,0x0016,0x0000" \
	"0x02000020=0x0008,0x0000,0x0001,0x0000,0x0001,0x0000,0x0001,0x0000" \
	"0x02000030=0x0101,0x0000,0x0001,0x0000,0x0012,0x0000,0x0002,0x0000" \
	"0x02000040=0x0000,0x0000,0x0002,0x0000,0x0001,0x0000,0x0014,0x0000" \
	"0x02000050=0x0002,0x0000,0x0100,0x0000,0x0001,0x0000,0x0001,0x0000" \
	"0x02000060=0x0001,0x0000,0x0004,0x0000" \
	"0x02000070=0x0000,0x0000,0x0000,0x0000,0xffff,0xffff,0x0000,0x0000"
# Pong: the first serve goes right, the AI paddle returns it with the ball at x = 226 (0xe2), vel_x = 2
check pong bounce "g.ball_x=0x00e2,0x0000" "g.vel_x=0x0002,0x0000"
# 60 fps: at the third bounce (round 269) no frame took more than one vblank (the game counts them itself)
SKIP=2 check pong bounce "g.rounds=0x010d,0x0000" "g.dropped=0x0000,0x0000"
check vblank __main_returned "0x02000000=0x000a,0x0000"
check mode4 __main_returned "0x0600a000=0x0101,0x0201,0x0102" "0x0600a0fa=0x0201,0x0202,0x0202,0x0102" "0x0600a1ea=0x0201,0x0202,0x0202,0x0102" "0x0600a2da=0x0101" "0x06000000=0x0202" "0x02000000=0x0000,0x0600" "0x04000000=0x0414" "0x05000002=0x001f,0x03e0"
# Breakout: the ball launches after 60 frames and first breaks brick 46 (column 6 of the
# bottom row) with the ball at (159, 62); the bricks start in the layer, 50 of them
check breakout brick_hit "g.ball_x=0x009f,0x0000" "g.ball_y=0x003e,0x0000" "g.left=0x0032,0x0000" "0x02010f00=0x0300"
# 40 rounds after the first hit: brick 46 is erased from the layer (in place) and no frame
# was dropped since the first one (the initial full draw)
SKIP=140 check breakout advance "0x02013510=0x0000" "g.dropped=0x0001,0x0000" "g.slow_frame=0x0001,0x0000"
# sprites, seen on screen (screenshot of the emulator window): an 8x8 square moved to (40,50),
# a 32x8 bar at (100,60), an 8x32 bar at (200,90); everything else is the blue background
tools/gba/build_rom.sh tests/gba/sprites.sig build/gba/sprites.gba >/dev/null || { echo "FAIL: sprites: build"; exit 1; }
tools/gba/screenshot.sh build/gba/sprites.gba build/gba/sprites.png 5 >/dev/null
rc=$?
if [ $rc = 77 ]; then echo "SKIP: screenshot tooling missing"; else
	B=0,0,165; R=248,0,0; Y=248,248,0
	python3 -I tools/gba/check_pixels.py build/gba/sprites.png "0,0=$B" "20,30=$B" "40,50=$R" "47,57=$R" "48,57=$B" "40,58=$B" \
		"100,60=$Y" "131,67=$Y" "132,60=$B" "100,68=$B" "200,90=$R" "207,121=$R" "208,100=$B" "203,122=$B" "203,89=$B" \
		|| { echo "FAIL: sprites"; exit 1; }
	echo "PASS sprites (screenshot)"
fi
# tiles, text art, sprites, sound, timer, SRAM, fixed point (gba::tile/sound/timer/save/fixed)
# EWRAM: SRAM round trip 0xdeadbeef, 3.0*2.5 = 1920 (7.5), 7.5/3.0 = 640 (2.5), number() end cell = 7
check pieces __main_returned "0x02000000=0xbeef,0xdead,0x0780,0x0000,0x0280,0x0000,0x0007,0x0000" "0x02000010=0x0001,0x0000"
# io::tasks on the GBA (freestanding platform backend, arm32 context switch):
# FIFO interleaving 123123123, an io::sync channel summing 1..20 = 210, a
# 50 ms sleep while another task runs, 2000 tasks reusing the runtime heap
check tasks __main_returned "0x02010000=0xb5b3,0x0756,0x00d2,0x0000,0x0001,0x0000,0x0001,0x0000,0x07d0,0x0000,0x0007,0x0000"
# gba::alloc: a bounded upper-half EWRAM heap feeding vector (sum 84, [7] = 21),
# hashmap (count 8, [5] = 25), pool (3 live then 0), arena (one block live at deinit),
# a request larger than the window failing, and used <= capacity
check alloc __main_returned "0x02000000=0x0000,0x0000,0x0000,0x0002,0x0000,0x0202,0x0054,0x0000" \
	"0x02000010=0x0015,0x0000,0x0008,0x0000,0x0019,0x0000,0x0003,0x0000" \
	"0x02000020=0x0000,0x0000,0x0001,0x0000,0x0001,0x0000,0x0001,0x0000" \
	"0x02000034=0x0001,0x0000"
# EWRAM ownership map (runtime/gba/ewram.json): the runtime closure allocator
# fills exactly its own 64 KiB region (one block: 4-byte header + 65532),
# never the adjacent asset region; the block starts past the header at the
# region base and is zeroed, and the next 4 bytes are refused.  The asset
# sentinels stay intact and the panic is the null colour.
check ewram __gba_hang "0x06000000=0x03e0" \
	"0x02010000=0xaaaa,0xaaaa" "0x02010008=0x0004,0x0200" \
	"0x0201000c=0x0000,0x0000" "0x02010010=0x0000,0x0000"
# an i64 request that does not fit in u32 is rejected before narrowing, so it
# cannot truncate to 4 bytes and zero the runtime region
check ewram_huge __gba_hang "0x06000000=0x03e0" \
	"0x02010000=0xaaaa,0xaaaa" "0x02010004=0x0000,0x0000"
# a negative i64 request is rejected before the alignment add can wrap
check ewram_neg __gba_hang "0x06000000=0x03e0" \
	"0x02010000=0xaaaa,0xaaaa" "0x02010004=0x0000,0x0000"
tools/gba/screenshot.sh build/gba/pieces.gba build/gba/pieces.png 4 >/dev/null
rc=$?
if [ $rc != 77 ]; then
	B=0,0,197; W=248,248,248; R=248,0,0
	python3 -I tools/gba/check_pixels.py build/gba/pieces.png "0,0=$B" "239,159=$B" "17,25=$W" "18,25=$B" "108,64=$R" "100,60=$B" "114,72=$R" "115,72=$B" \
		|| { echo "FAIL: pieces (screenshot)"; exit 1; }
	echo "PASS pieces (screenshot)"
fi
# map model (gba::tileset/camera/map): flexible BG screen sizes (64x32,
# 64x64 = 2/4 screen blocks), 16x16 metatiles from 8x8 hardware tiles with
# collision/terrain/encounter/render attributes, two layers, camera world and
# screen coordinates, chunk streaming into a 512x512 hardware map, and warps,
# triggers, object events and map scripts.
check map __main_returned \
	"0x02000000=0xdc06,0x0000,0x5f80,0x0000,0x0001,0x0000,0x0842,0x0000" \
	"0x02000010=0x1842,0x0000,0x344d,0x0000,0x0002,0x0000,0x0001,0x0000" \
	"0x02000020=0x0001,0x0000,0x0002,0x0000,0x0003,0x0000,0x0001,0x0000" \
	"0x02000030=0x0001,0x0000,0x0001,0x0000,0x0001,0x0000,0x0000,0x0000" \
	"0x02000040=0x003c,0x0000,0x006e,0x0000,0x0088,0x0000,0x00b0,0x0000" \
	"0x02000050=0x0000,0x0000,0x0110,0x0000,0x0001,0x0000,0x0000,0x0000" \
	"0x02000060=0xd801,0x0000,0xdc02,0x0000,0x0002,0x0000,0x0002,0x0000" \
	"0x02000070=0x0003,0x0000,0x0005,0x0000,0x0001,0x0000,0x0080,0x0000" \
	"0x02000080=0x0040,0x0000,0x0000,0x0000,0x0001,0x0000,0x0002,0x0000" \
	"0x02000090=0x0000,0x0000,0x0000,0x0000,0x0000,0x0000,0x002b,0x0000" \
	"0x020000a0=0x0001,0x0000,0x002b,0x0000,0x002c,0x0000" \
	"0x020000ac=0x0002,0x0000,0x0842,0x0000,0x0100,0x0000,0x0200,0x0000" \
	"0x020000bc=0x00ff,0x0000,0x00ff,0x0000"
# overworld controller: map collision blocks walls and out-of-bounds cells, blocked steps turn
# without moving, D-pad input chooses one cardinal direction, tile steps clamp exactly, and
# object/trigger/warp lookups use the player's facing and current cell.
check overworld __main_returned \
	"0x02000000=0x0000,0x0000,0x0000,0x0000,0x0000,0x0000,0x00ff,0x0000,0x0000,0x0000,0x0000,0x0000,0x0000,0x0000,0x0002,0x0000" \
	"0x02000020=0x0000,0x0000,0x0003,0x0000,0x0000,0x0000,0x0000,0x0000,0x0001,0x0000,0x0008,0x0000,0x0001,0x0000,0x0010,0x0000" \
	"0x02000040=0x0000,0x0000,0x0008,0x0000,0x0010,0x0000,0x0000,0x0000,0x0010,0x0000,0x0000,0x0000,0x0000,0x0000"
# gba::save on a 128 KiB flash cart (the ROM is tagged FLASH1M_V103): the chip is
# identified and the full 128 KiB exposed, two record writes alternate slots and read back,
# a range past the device is refused, the older copy survives after the newest slot is
# erased and its header overwritten with junk, an oversized payload is refused, and a
# re-probe still finds the chip
GBA_SAVE=flash128 check save __main_returned \
	"0x02000000=0x0001,0x0000,0x0002,0x0000,0x0000,0x0002,0x1000,0x0000" \
	"0x02000010=0x0001,0x0000,0x0001,0x0000,0x0040,0x0000,0x0001,0x0000" \
	"0x02000020=0x0000,0x0000,0x0001,0x0000,0x0001,0x0000,0x0001,0x0000" \
	"0x02000030=0x0000,0x0000,0x0001,0x0000,0x0001,0x0000,0x0001,0x0000" \
	"0x02000040=0x0000,0x0000,0x0040,0x0000,0x0001,0x0000,0x0001,0x0000" \
	"0x02000050=0xffe8,0x0000,0x0001,0x0000,0x0001,0x0000"
# gba::save on a 512-byte EEPROM cart (tag EEPROM_V124): the DMA3 bit stream for an
# unaligned 16-byte range, read-modify-write pages, and two alternating 256-byte record slots
GBA_SAVE=eeprom check eeprom __main_returned \
	"0x02000000=0x0003,0x0000,0x0200,0x0000,0x0000,0x0000,0x0001,0x0000" \
	"0x02000010=0x0001,0x0000,0x0001,0x0000,0x0001,0x0000,0x004c,0x0000" \
	"0x02000020=0x0001,0x0000,0x0001,0x0000,0x0010,0x0000,0x0001,0x0000" \
	"0x02000030=0x0000,0x0000,0x00e8,0x0000,0x0001,0x0000,0x0001,0x0000" \
	"0x02000040=0x0001,0x0000,0x0001,0x0000"
# Starfall, unattended (the ship never moves): the first rock to reach it ends the game at
# score 23 on frame 1041 with the ship at x = 112 and rock 2 at (101, 125); the best score is then saved
check starfall crash "g.state=0x0001,0x0000" "g.score=0x0017,0x0000" "g.ship_x=0x0070,0x0000" "g.frame_no=0x0411,0x0000"
# 30 frames after the crash: game over screen state, best score kept, written to SRAM and read back
THEN=gba.input.pressed THEN_SKIP=30 check starfall crash "g.state=0x0002,0x0000" "g.best=0x0017,0x0000" "g.saved=0x0001,0x0000"
# a second run of the same ROM finds the saved best score (SRAM persisted in the .sav file):
# it starts with best = 23, and the same crash does not beat it (nothing new is saved)
KEEP_SAV=1 check starfall crash "g.best=0x0017,0x0000" "g.score=0x0017,0x0000" "g.saved=0x0000,0x0000"
# interrupts: timer 1 (16384-cycle period) counted by the handler and wait[] returned, vblanks counted,
# the keypad irq fired (its condition, all of an empty button set, is true at once), counts only go up;
# IE = vblank | timer 1 | keypad, KEYCNT as set
check irq __main_returned "0x02000000=0x0001,0x0000,0x0001,0x0000,0x0001,0x0000,0x0001,0x0000" "0x04000200=0x1011" "0x04000132=0xc000"
# sound: channels 1-4 all sounding, direct sound A streaming (DMA 1 repeat, timer 0 on, mixer routes A to both sides)
check audio __main_returned "0x02000000=0x000f,0x0000,0x4040,0x4040" "0x04000084=0x008f" "0x04000082=0x0306" "0x040000c6=0xb640" "0x04000102=0x0080"
# rotating and scaling sprites, on screen: a bar 16x4 as is at (28,28), turned a quarter turn
# (counterclockwise: it ends up on the left, x 88..91, y 28..43), and zoomed 2x (x 140..171, y 20..27)
tools/gba/build_rom.sh tests/gba/affine.sig build/gba/affine.gba >/dev/null || { echo "FAIL: affine: build"; exit 1; }
tools/gba/screenshot.sh build/gba/affine.gba build/gba/affine.png 4 >/dev/null
rc=$?
if [ $rc != 77 ]; then
	B=0,0,165; R=248,0,0
	python3 -I tools/gba/check_pixels.py build/gba/affine.png "0,0=$B" "28,28=$R" "43,31=$R" "28,32=$B" "44,28=$B" "88,30=$R" "91,43=$R" "92,36=$B" "95,36=$B" "88,27=$B" \
		"140,20=$R" "171,27=$R" "172,20=$B" "140,28=$B" "156,36=$B" || { echo "FAIL: affine (screenshot)"; exit 1; }
	echo "PASS affine (screenshot)"
fi
# gba-pack, end to end: the Packdemo ROM (Tiled map, Aseprite hero, PNG sky, all packed and
# partly LZ77-compressed) is run for 30 frames and its VRAM/palette/OAM are compared with the
# source art (the hero has walked, the camera has scrolled and streamed map chunks)
sh examples/gba/packdemo/build.sh build/gba/packdemo.gba >/dev/null || { echo "FAIL: packdemo: build"; exit 1; }
tools/gba/dump_mem.sh build/gba/packdemo.gba build/gba/packdemo.elf build/gba/packdemo_dump frame_done 30 >/dev/null
rc=$?
if [ $rc != 77 ]; then
	[ $rc = 0 ] || { echo "FAIL: packdemo: dump"; exit 1; }
	PYTHONPATH=tools/gba python3 -m pack.verify_cli build/gba/packdemo_dump examples/gba/packdemo | tail -1 | grep -q "mismatching pixels: 0" \
		|| { PYTHONPATH=tools/gba python3 -m pack.verify_cli build/gba/packdemo_dump examples/gba/packdemo; echo "FAIL: packdemo"; exit 1; }
	echo "PASS packdemo (memory vs source art)"
fi
# 8-bit art: a 64x64 background (flip-shared tiles, loaded at a non-zero tile base) and a 256-colour
# sprite, compared pixel for pixel with the emulator's screen
python3 tests/gba/pack/fixture8.py build/gba/pack8 && tools/gba/gba-pack -q build/gba/pack8/assets.toml -o build/gba/pack8 \
	&& GBA_ASSETS=build/gba/pack8/assets.s tools/gba/build_rom.sh build/gba/pack8/main.sig build/gba/pack8.gba >/dev/null \
	|| { echo "FAIL: pack8: build"; exit 1; }
tools/gba/screenshot.sh build/gba/pack8.gba build/gba/pack8.png 5 >/dev/null
rc=$?
if [ $rc != 77 ]; then
	python3 -I tools/gba/compare_screen.py build/gba/pack8.png build/gba/pack8/expected.png || { echo "FAIL: pack8 (screenshot)"; exit 1; }
	echo "PASS pack8 (screenshot)"
fi
# gba-pack's newer features, one ROM project each (tests/gba/pack/fixture_feat.py):
#   affine  an 8-bit affine background turned a quarter turn, compared with the emulator's screen
#   mixed   4-bit and 8-bit backgrounds and sprites sharing one palette, compared with the screen
#   rt      run-time checks: dynamic VRAM allocation, Huffman and ADPCM decoding, a sound that stops by
#           itself, an infinite Tiled map with an image-collection tileset and LZ77 grids, an Aseprite
#           tilemap (memory compared by tests/gba/pack/check_rt.py)
python3 tests/gba/pack/fixture_feat.py build/gba/feat || { echo "FAIL: feat: fixtures"; exit 1; }
for f in affine mixed rt; do
	tools/gba/gba-pack -q build/gba/feat/$f/assets.toml -o build/gba/feat/$f \
		&& GBA_ASSETS=build/gba/feat/$f/assets.s tools/gba/build_rom.sh build/gba/feat/$f/main.sig build/gba/feat_$f.gba >/dev/null \
		|| { echo "FAIL: feat $f: build"; exit 1; }
done
for f in affine mixed; do
	tools/gba/screenshot.sh build/gba/feat_$f.gba build/gba/feat_$f.png 5 >/dev/null
	rc=$?
	if [ $rc != 77 ]; then
		python3 -I tools/gba/compare_screen.py build/gba/feat_$f.png build/gba/feat/$f/expected.png || { echo "FAIL: feat $f (screenshot)"; exit 1; }
		echo "PASS feat $f (screenshot)"
	fi
done
tools/gba/dump_mem.sh build/gba/feat_rt.gba build/gba/feat_rt.elf build/gba/feat_rt_dump all_done >/dev/null
rc=$?
if [ $rc != 77 ]; then
	[ $rc = 0 ] || { echo "FAIL: feat rt: dump"; exit 1; }
	python3 tests/gba/pack/check_rt.py build/gba/feat_rt_dump build/gba/feat/rt || { echo "FAIL: feat rt"; exit 1; }
	echo "PASS feat rt (memory)"
fi
# gba::actor, the sprite manager (tests/gba/pack/fixture_actor.py): three managed sheets (one
# streamed 64x64), nine actors with clips, camera, depth, flips, an entity-bound one and a hidden one,
# actor exhaustion and the sheet/palette lifecycle; OAM, VRAM and palettes compared with the source art
python3 tests/gba/pack/fixture_actor.py build/gba/actor && tools/gba/gba-pack -q build/gba/actor/assets.toml -o build/gba/actor \
	&& GBA_ASSETS=build/gba/actor/assets.s tools/gba/build_rom.sh build/gba/actor/main.sig build/gba/actor.gba >/dev/null \
	|| { echo "FAIL: actor: build"; exit 1; }
tools/gba/dump_mem.sh build/gba/actor.gba build/gba/actor.elf build/gba/actor_dump all_done >/dev/null
rc=$?
if [ $rc != 77 ]; then
	[ $rc = 0 ] || { echo "FAIL: actor: dump"; exit 1; }
	python3 tests/gba/pack/check_actor.py build/gba/actor_dump build/gba/actor || { echo "FAIL: actor"; exit 1; }
	echo "PASS actor (memory)"
fi
# later gba-pack features (tests/gba/pack/fixture_more.py), one ROM each, memory compared with the source art:
#   panel   nine-patch windows cut from an Aseprite slice, four sizes
#   stream  ADPCM of 81706 samples streamed from ROM (position, buffers), PCM that ends, an ADPCM loop that wraps
#   iso     an isometric Tiled map with tall tiles: layout, inverse mapping, collision under a tile's centre
#   anim    an animated Tiled tile: the right frame is in VRAM after the tick counter reaches 47
#   isoanim two animated isometric tiles with different cycle lengths, checked at tick 55
#   hexy hexx stag   hexagonal (pointy and flat) and staggered-diamond maps: layout, tile under a pixel
#   dyn     a map, a background, a sprite and a panel placed and given palette banks at run time, with a failed load
#   dyn8    8-bit background and sprite on palette banks taken at run time (pixels remapped), with a failed load
#   patch   scalable sprite nine-patches: the OAM entries composed equal the nine-patch picture
#   stream also plays two voices at once (ADPCM at 18157 Hz on A, a PCM loop at 10512 Hz on B)
python3 tests/gba/pack/fixture_more.py build/gba/more || { echo "FAIL: more: fixtures"; exit 1; }
for f in panel stream iso anim isoanim hexy hexx stag dyn dyn8 patch; do
	tools/gba/gba-pack -q build/gba/more/$f/assets.toml -o build/gba/more/$f \
		&& GBA_ASSETS=build/gba/more/$f/assets.s tools/gba/build_rom.sh build/gba/more/$f/main.sig build/gba/more_$f.gba >/dev/null \
		|| { echo "FAIL: more $f: build"; exit 1; }
	tools/gba/dump_mem.sh build/gba/more_$f.gba build/gba/more_$f.elf build/gba/more_${f}_dump all_done >/dev/null
	rc=$?
	[ $rc = 77 ] && break
	[ $rc = 0 ] || { echo "FAIL: more $f: dump"; exit 1; }
	python3 tests/gba/pack/fixture_more.py --check $f build/gba/more_${f}_dump build/gba/more/$f || { echo "FAIL: more $f"; exit 1; }
	echo "PASS more $f (memory)"
done
# the audio engine (tests/gba/pack/fixture_audio.py; reference models in tools/gba/pack/audiomodel.py):
#   mix     the ARM mixer's output buffers equal the Python model sample for sample (loops, steps, offsets, ends)
#   late    a frame whose mix never ran: the hardware replays, the underrun is counted, audio resumes exactly
#   sfx     effects: priorities, replacement, drops, scheduling, pan/volume/pitch (handles and buffers equal the model)
#   music   a ProTracker module through the sequencer (speed/tempo, jumps, slides, offsets, fade, pause) sample exact
#   streams ADPCM and PCM streamed from ROM through ring buffers while other sounds play, sample exact
# and, recorded from the emulator's real audio output (a PulseAudio null sink; skipped without one):
#   tone musictone engine   pitch, stereo placement, timing, volume and fade of what is actually played
python3 tests/gba/pack/fixture_audio.py build/gba/audio || { echo "FAIL: audio: fixtures"; exit 1; }
for f in mix late sfx music streams tone musictone engine; do
	tools/gba/gba-pack -q build/gba/audio/$f/assets.toml -o build/gba/audio/$f \
		&& GBA_ASSETS=build/gba/audio/$f/assets.s tools/gba/build_rom.sh build/gba/audio/$f/main.sig build/gba/audio_$f.gba >/dev/null \
		|| { echo "FAIL: audio $f: build"; exit 1; }
done
for f in mix late sfx music streams; do
	tools/gba/dump_mem.sh build/gba/audio_$f.gba build/gba/audio_$f.elf build/gba/audio_${f}_dump all_done >/dev/null
	rc=$?
	[ $rc = 77 ] && break
	[ $rc = 0 ] || { echo "FAIL: audio $f: dump"; exit 1; }
	python3 tests/gba/pack/fixture_audio.py --check $f build/gba/audio_${f}_dump build/gba/audio/$f || { echo "FAIL: audio $f"; exit 1; }
	echo "PASS audio $f (sample exact)"
done
for f in tone musictone engine; do
	tools/gba/capture_audio.sh build/gba/audio_$f.gba build/gba/audio_$f.raw 14 >/dev/null
	rc=$?
	[ $rc = 77 ] && break
	[ $rc = 0 ] || { echo "FAIL: audio $f: capture"; exit 1; }
	python3 tests/gba/pack/fixture_audio.py --capture $f build/gba/audio_$f.raw build/gba/audio/$f || { echo "FAIL: audio $f (captured sound)"; exit 1; }
	echo "PASS audio $f (captured from the emulator)"
done
echo "OK: GBA ROMs"
