#!/usr/bin/env python3
"""Regenerate the Packdemo source art (PNG tileset and sky, Aseprite hero, Tiled map, WAV).

The files this writes are checked in; this script is how they were made, so the
demo has real artist-format inputs without an art tool. Run from anywhere:

    python3 examples/gba/packdemo/make_art.py
"""
import os
import random
import sys

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(here, "..", "..", "..", "tools", "gba"))
from pack import testkit as tk   # noqa: E402

GRASS, GRASS2 = (62, 160, 62), (44, 130, 50)
PATH, PATH2 = (214, 184, 120), (186, 154, 96)
WATER, WATER2 = (52, 104, 208), (120, 170, 240)
TRUNK, LEAF, LEAF2 = (110, 72, 32), (24, 104, 36), (40, 140, 52)
ROOF, ROOF2 = (176, 62, 44), (136, 44, 34)
WALL, WALL2 = (150, 150, 160), (110, 110, 124)
RED, YELLOW = (230, 50, 60), (250, 220, 60)


def grass(x, y):
    return GRASS2 if (x * 7 + y * 13) % 11 == 0 else GRASS


def tile(i):
    def f(x, y):
        if i == 0:
            return grass(x, y)
        if i == 1:
            return PATH2 if (x * 5 + y * 3) % 9 == 0 else PATH
        if i == 2:
            return WATER2 if (y % 4 == 1 and (x + y) % 6 < 3) else WATER
        if i == 3:                                    # tree
            if 6 <= x <= 9 and y >= 10:
                return TRUNK
            if (x - 7.5) ** 2 + (y - 6) ** 2 <= 31:
                return LEAF2 if (x + y) % 5 == 0 else LEAF
            return grass(x, y)
        if i == 4:                                    # roof
            return ROOF2 if y % 4 == 3 or (x + (y // 4) * 8) % 16 == 0 else ROOF
        if i == 5:                                    # wall
            return WALL2 if y % 5 == 4 or (x + (y // 5) * 8) % 16 == 0 else WALL
        if i == 6:                                    # flowers
            for (fx, fy, c) in ((3, 4, RED), (11, 9, YELLOW), (6, 12, RED)):
                if abs(x - fx) + abs(y - fy) <= 1:
                    return c
            return grass(x, y)
        if i == 7:                                    # collision marker
            return (255, 0, 255) if (x + y) % 2 == 0 else None
    return f


def tileset_pixel(x, y):
    return tile((y // 16) * 4 + x // 16)(x % 16, y % 16)


def hero(frame):
    skin, hat, shirt, pants, boot = (240, 200, 160), (200, 40, 40), (40, 90, 200), (60, 60, 90), (50, 30, 20)
    swing = (0, 1, 0, -1)[frame]

    def f(x, y):
        if 4 <= y <= 5 and 4 <= x <= 11:
            return hat
        if 6 <= y <= 8 and 5 <= x <= 10:
            return skin
        if 9 <= y <= 11 and 4 <= x <= 11:
            return shirt
        if 9 <= y <= 11 and (x == 3 or x == 12):
            return skin
        if 12 <= y <= 13 and (5 <= x <= 7 or 8 <= x <= 10):
            return pants
        if y == 14 and (x in (5 + swing, 6 + swing, 9 - swing, 10 - swing)):
            return boot
        return None
    return f


def sky(x, y):
    band = y // 8
    r = 40 + band * 8
    g = 90 + band * 8
    b = 200 + band * 2
    cloud = [(2, 3, 8, 1), (3, 2, 6, 1), (16, 6, 9, 1), (17, 5, 6, 1)]
    for (cx, cy, cw, ch) in cloud:
        if cx * 8 <= x < (cx + cw) * 8 and cy * 8 <= y < (cy + ch) * 8:
            return (250, 250, 255)
    return (r, g, b)


def main():
    art, maps, audio = (os.path.join(here, d) for d in ("art", "maps", "audio"))
    tk.write_png(os.path.join(art, "tiles.png"), 64, 32, tileset_pixel)
    tk.write_png(os.path.join(art, "sky.png"), 240, 160, sky)
    tk.write_ase(os.path.join(art, "hero.aseprite"), 16, 16, [hero(i) for i in range(4)], [120, 120, 120, 120],
                 tags=[("walk", 0, 3, 0), ("idle", 0, 0, 0)])
    tk.write_wav(os.path.join(audio, "blip.wav"), 22050, tk.sweep(22050, 0.15, 500, 1400))

    # the map: 40 x 30 sixteen-pixel tiles = 640 x 480 pixels, bigger than one hardware background
    W, H = 40, 30
    rnd = random.Random(7)
    ground = [1] * (W * H)                            # gid = local id + 1
    objects = [0] * (W * H)
    collide = [0] * (W * H)
    GRS, PTH, WTR, TRE, ROF, WAL, FLW, MRK = 1, 2, 3, 4, 5, 6, 7, 8
    for i in range(W * H):
        ground[i] = FLW if rnd.random() < 0.06 else GRS
    for x in range(W):                                # east-west road
        ground[14 * W + x] = ground[15 * W + x] = PTH
    for y in range(H):                                # north-south road
        ground[y * W + 20] = ground[y * W + 21] = PTH
    for y in range(20, 26):                           # pond
        for x in range(4, 12):
            if (x - 8) ** 2 + (y - 23) ** 2 * 2 < 18:
                ground[y * W + x] = WTR

    def put(x, y, g):
        objects[y * W + x] = g
        collide[y * W + x] = 1

    for x in range(W):                                # tree line around the world
        for y in (0, H - 1):
            put(x, y, TRE)
    for y in range(H):
        for x in (0, W - 1):
            put(x, y, TRE)
    for _ in range(40):
        x, y = rnd.randrange(2, W - 2), rnd.randrange(2, H - 2)
        if ground[y * W + x] in (GRS, FLW) and not objects[y * W + x]:
            put(x, y, TRE)
    for (hx, hy) in ((26, 4), (30, 20)):              # two houses: roof above objects, wall solid
        for dx in range(4):
            objects[hy * W + hx + dx] = ROF
            objects[(hy - 1) * W + hx + dx] = ROF
            put(hx + dx, hy + 1, WAL)
            if dx != 1:
                collide[hy * W + hx + dx] = 1
    for x in (20, 21):                                # keep the crossing clear
        for y in range(H):
            objects[y * W + x] = 0
            collide[y * W + x] = 0
    for i in range(W * H):
        if collide[i]:
            collide[i] = MRK
    ts = {"firstgid": 1, "name": "tiles", "image": "../art/tiles.png", "imagewidth": 64, "imageheight": 32,
          "tilewidth": 16, "tileheight": 16, "columns": 4, "tilecount": 8, "margin": 0, "spacing": 0,
          "tiles": [
              {"id": 2, "properties": [{"name": "collision", "type": "int", "value": 2},
                                       {"name": "terrain", "type": "int", "value": 3}]},
              {"id": 1, "properties": [{"name": "terrain", "type": "int", "value": 1}]},
              {"id": 0, "properties": [{"name": "encounter", "type": "int", "value": 1}]},
              {"id": 4, "properties": [{"name": "above_objects", "type": "bool", "value": True}]},
              {"id": 7, "properties": [{"name": "collision", "type": "int", "value": 1}]},
          ]}

    def tl(name, data):
        return {"type": "tilelayer", "name": name, "width": W, "height": H, "data": data, "visible": True,
                "x": 0, "y": 0, "opacity": 1, "id": 1}

    def obj(name, cls, x, y, w, h, props):
        return {"name": name, "type": cls, "x": x, "y": y, "width": w, "height": h, "visible": True,
                "properties": [{"name": k, "type": "int" if isinstance(v, int) else "string", "value": v}
                               for k, v in props.items()]}

    events = {"type": "objectgroup", "name": "Events", "visible": True, "x": 0, "y": 0, "opacity": 1, "id": 4,
              "objects": [obj("door", "warp", 320, 400, 16, 16, {"dest_map": 2, "dest_x": 32, "dest_y": 48, "flags": 1}),
                          obj("sign", "trigger", 96, 96, 32, 32, {"script": 7}),
                          obj("npc", "object", 160, 160, 16, 16, {"id": 5, "sprite": 3, "script": 9, "movement": 1}),
                          obj("start", "script", 0, 0, 0, 0, {"kind": "load", "script": 100})]}
    tk.write_tmj(os.path.join(maps, "town.tmj"), W, H, 16, 16, ts,
                 [tl("Ground", ground), tl("Objects", objects), tl("Collision", collide), events])
    print("wrote", art, maps, audio)


if __name__ == "__main__":
    main()
