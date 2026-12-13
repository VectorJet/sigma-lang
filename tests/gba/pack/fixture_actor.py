#!/usr/bin/env python3
"""Fixture for gba::actor (the sprite manager): writes a ROM project to OUTDIR.

    fixture_actor.py OUTDIR      then check_actor.py DUMPDIR OUTDIR
"""
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", "..", "tools", "gba"))
from pack import testkit as tk      # noqa: E402


def sheet(w, h, frames, hue, ncol):
    cols = [((50 + i * 41 + hue) % 256, (210 - i * 23 + hue) % 256, (40 + i * 57) % 256, 255) for i in range(ncol)]

    def f(x, y):
        fr, xx = divmod(x, w)
        if (xx + y) % 7 == 0:
            return None
        return cols[(xx * 3 + y * 5 + fr * 2) % ncol]
    return f


def main(out):
    os.makedirs(os.path.join(out, "art"), exist_ok=True)
    tk.write_png(os.path.join(out, "art", "hero.png"), 64, 16, sheet(16, 16, 4, 0, 9))
    tk.write_png(os.path.join(out, "art", "blob.png"), 32, 16, sheet(16, 16, 2, 80, 6))
    tk.write_png(os.path.join(out, "art", "boss.png"), 192, 64, sheet(64, 64, 3, 160, 12))
    with open(os.path.join(out, "assets.toml"), "w") as f:
        f.write('''[[sprite]]
name = "hero"
source = "art/hero.png"
frame = [16, 16]
managed = true
slices = { box = [2, 2, 8, 8] }
animations = { walk = { frames = [0, 1, 2, 3], ms = 100 }, idle = { frames = [0], ms = 100 }, once = { frames = [1, 2, 3], ms = 50, loop = false } }

[[sprite]]
name = "blob"
source = "art/blob.png"
frame = [16, 16]
managed = true
slices = { box = [2, 2, 8, 8] }

[[sprite]]
name = "boss"
source = "art/boss.png"
frame = [64, 64]
managed = true
stream = true
animations = { pulse = { frames = [0, 1, 2], ms = 100 } }
''')
    with open(os.path.join(out, "main.sig"), "w") as f:
        f.write("""use[gba::regs];
use[gba::video];
use[gba::actor];
use[gba::packed];
use[assets];

const RES: u32 = 33554432;          // EWRAM results
const ENT: u32 = 33554688;          // 0x02000100: an entity's (x, y)

func put[i: u32, v: u32] {
    regs::write32[RES + i * 4, v];
}

func putc[i: u32, v: i32] {
    put[i, packed::bits_of[v]];
}

func all_done[] {
    put[40, 1];
}

func main[] {
    video::mode0[0];
    video::objects[true];
    assets::load_all[];          // resets the video memory allocator (nothing is static here)
    actor::init[];

    expr hh: i32 = assets::hero_load[];
    expr hb: i32 = assets::blob_load[];
    expr hs: i32 = assets::boss_load[];
    putc[1, hh];
    putc[2, hb];
    putc[3, hs];
    putc[16, assets::hero_load[]];          // the same sheet again: the same handle
    actor::sheet_unload[hh];                // ... and one load undone: still there

    expr a0: i32 = assets::hero_spawn[hh, 300, 100];          // on screen at (100, 50), walking, depth 2
    expr a1: i32 = assets::blob_spawn[hb, 310, 100];          // in front of it (depth 0); moves right
    expr a2: i32 = assets::boss_spawn[hs, 210, 60];           // streamed, pulsing
    expr a3: i32 = assets::hero_spawn[hh, 900, 100];          // off screen: no OAM entry
    expr a4: i32 = assets::hero_spawn[hh, 0, 0];              // follows entity 7
    expr a5: i32 = assets::hero_spawn[hh, 220, 60];           // a clip that ends
    expr a6: i32 = assets::blob_spawn[hb, 250, 120];          // mirrored, half speed, hardware priority 1
    expr a7: i32 = assets::blob_spawn[hb, 4, 4];              // HUD: screen coordinates
    expr a8: i32 = assets::hero_spawn[hh, 230, 140];          // hidden
    putc[4, a0];
    putc[5, a1];
    putc[6, a2];
    putc[7, a3];
    putc[8, a4];
    putc[9, a5];
    putc[10, a6];
    putc[11, a7];
    putc[12, a8];

    actor::play[a0, assets::HERO_CLIP_WALK];
    actor::set_depth[a0, 2, 0];
    actor::set_depth[a1, 0, 0];
    actor::play[a2, assets::BOSS_CLIP_PULSE];
    actor::set_depth[a2, 3, 0];
    actor::play[a5, assets::HERO_CLIP_ONCE];
    actor::flip_h[a6, true];
    actor::set_speed[a6, 128];
    actor::play[a6, 0];
    actor::set_depth[a6, 1, 1];
    actor::screen_space[a7, true];
    actor::set_depth[a7, 0, 0];
    actor::show[a8, false];
    actor::bind_entity[a4, 7];
    actor::bind_source[a4, ENT];
    regs::write32[ENT, 220];
    regs::write32[ENT + 4, 120];
    putc[13, actor::find_entity[7]];

    // the actors run out at 128; give the extra ones back
    mut extra: u32 = 0;
    limit[1 == 1] {
        if[actor::spawn[hb, 0, 0] < 0] {
            break;
        };
        set extra = extra + 1;
    };
    put[14, extra];
    put[15, actor::live_count[]];
    limit[i = 9][i < 128][i += 1] {
        actor::despawn[i as i32];
    };
    put[17, actor::live_count[]];

    // sheet lifecycle: free the blob sheet's memory and load it again
    put[18, actor::sget[hb as u32, actor::S_TILE]];
    put[19, actor::sget[hb as u32, actor::S_BANK]];
    put[20, actor::sget[hh as u32, actor::S_BANK]];
    put[21, actor::sget[hs as u32, actor::S_BANK]];
    put[22, actor::sget[hh as u32, actor::S_TILE]];
    actor::despawn[a1];
    actor::despawn[a6];
    actor::despawn[a7];
    actor::sheet_unload[hb];            // last use: tiles and bank are free again
    put[23, actor::sget[hb as u32, actor::S_DESC]];     // 0: the slot is free
    expr hb2: i32 = assets::blob_load[];
    put[24, actor::sget[hb2 as u32, actor::S_TILE]];
    put[25, actor::sget[hb2 as u32, actor::S_BANK]];
    expr a1b: i32 = assets::blob_spawn[hb2, 310, 100];
    expr a6b: i32 = assets::blob_spawn[hb2, 250, 120];
    expr a7b: i32 = assets::blob_spawn[hb2, 4, 4];
    putc[26, a1b];
    putc[27, a6b];
    putc[28, a7b];
    actor::set_depth[a1b, 0, 0];
    actor::set_depth[a6b, 1, 1];
    actor::flip_h[a6b, true];
    actor::set_speed[a6b, 128];
    actor::play[a6b, 0];
    actor::screen_space[a7b, true];
    actor::set_depth[a7b, 0, 0];

    // hit boxes (slice "box", 2,2 8x8) follow position, origin and flips: a0 at (300,100) covers x 302..309
    put[34, actor::touches_rect[a0, assets::HERO_SLICE_BOX_X, assets::HERO_SLICE_BOX_Y, assets::HERO_SLICE_BOX_W, assets::HERO_SLICE_BOX_H, 305, 105, 4, 4] as u32];
    put[35, actor::touches_rect[a0, assets::HERO_SLICE_BOX_X, assets::HERO_SLICE_BOX_Y, assets::HERO_SLICE_BOX_W, assets::HERO_SLICE_BOX_H, 320, 120, 4, 4] as u32];
    // a6b is mirrored: its box is x 256..263, not 252..259
    put[36, actor::touches_rect[a6b, assets::BLOB_SLICE_BOX_X, assets::BLOB_SLICE_BOX_Y, assets::BLOB_SLICE_BOX_W, assets::BLOB_SLICE_BOX_H, 253, 122, 2, 2] as u32];
    put[37, actor::touches_rect[a6b, assets::BLOB_SLICE_BOX_X, assets::BLOB_SLICE_BOX_Y, assets::BLOB_SLICE_BOX_W, assets::BLOB_SLICE_BOX_H, 261, 122, 2, 2] as u32];
    // two actors: a0's box and a1b's (at 310,100: x 312..319) do not meet; moved onto each other they do
    put[38, actor::touching[a0, assets::HERO_SLICE_BOX_X, assets::HERO_SLICE_BOX_Y, assets::HERO_SLICE_BOX_W, assets::HERO_SLICE_BOX_H,
                               a1b, assets::BLOB_SLICE_BOX_X, assets::BLOB_SLICE_BOX_Y, assets::BLOB_SLICE_BOX_W, assets::BLOB_SLICE_BOX_H] as u32];
    mut f: u32 = 0;
    limit[f < 25] {
        if[f == 12] {
            regs::write32[ENT, 260];
            regs::write32[ENT + 4, 90];
        };
        actor::move_by[a1b, 1, 0];
        actor::set_camera[200, 50];
        actor::update[];
        if[f == 0] {
            put[30, regs::read16[regs::OAM] as u32];       // before the commit: still hidden
        };
        video::wait_vblank[];
        actor::commit[];
        if[f == 0] {
            put[31, regs::read16[regs::OAM] as u32];       // after
        };
        set f = f + 1;
    };
    put[32, actor::done[a5] as u32];
    put[33, actor::done[a0] as u32];
    put[42, actor::touching[a0, assets::HERO_SLICE_BOX_X, assets::HERO_SLICE_BOX_Y, assets::HERO_SLICE_BOX_W, assets::HERO_SLICE_BOX_H,
                               a0, assets::HERO_SLICE_BOX_X, assets::HERO_SLICE_BOX_Y, assets::HERO_SLICE_BOX_W, assets::HERO_SLICE_BOX_H] as u32];
    put[39, 1];
    put[41, actor::touching[a0, assets::HERO_SLICE_BOX_X, assets::HERO_SLICE_BOX_Y, assets::HERO_SLICE_BOX_W, assets::HERO_SLICE_BOX_H,
                               a1b, assets::BLOB_SLICE_BOX_X, assets::BLOB_SLICE_BOX_Y, assets::BLOB_SLICE_BOX_W, assets::BLOB_SLICE_BOX_H] as u32];
    // Top-down painter order is bottom-most first in OAM. Force actor-handle
    // order to disagree with Y order so the fixture catches a no-op sort.
    regs::write32[ENT, 280];
    regs::write32[ENT + 4, 180];
    actor::set_pos[a1b, 240, 80];
    actor::set_pos[a5, 320, 130];
    actor::set_pos[a7b, 160, 4];
    actor::set_camera[200, 50];
    actor::set_y_sort[true];
    actor::update[];
    video::wait_vblank[];
    actor::commit[];
    put[43, regs::read16[regs::OAM] as u32];
    put[44, regs::read16[regs::OAM + 8] as u32];
    put[45, regs::read16[regs::OAM + 16] as u32];
    put[46, regs::read16[regs::OAM + 24] as u32];
    all_done[];
    limit[1 == 1] {
        video::wait_vblank[];
    };
}
""")


if __name__ == "__main__":
    main(sys.argv[1])
