// A library that declares its own Zork domain, codes, explanations and a
// deprecation (book 23.21); tests/harness/zork.sig (lang) compiles programs against it.
@zork domain["GFX", "Graphics"];
@zork code["GFX001", error, "Sprite is too large", "4.2"];
@zork explain["GFX001", why, "A sprite is at most 64 by 64 pixels."];
@zork explain["GFX001", fix, "Split the sprite into tiles."];
@zork code["GFX002", warning, "Sprite size is not a power of two", ""];

@comptime func check_sprite[w: i64] return[i64] {
    if[w > 64] {
        @zork[error, "GFX001", "Sprite is wider than 64 pixels"];
    };
    return w;
}

@zork deprecated["Use gfx::draw instead.", "4.3"];
export func blit[x: i64] return[i64] {
    return x;
}

export func draw[x: i64] return[i64] {
    return x;
}

// what Zork calls the library's type, and the verb and roles of a function
// (book 23.21): an importer's argument errors are phrased with them
export store Sprite {
    w: i64;
    h: i64;
}
@zork noun["Sprite", "sprite", "a bitmap the hardware draws"];

@zork frame["place a sprite", s = "the image to draw"];
export func place[s: Sprite, x: i64] return[i64] {
    return x;
}
