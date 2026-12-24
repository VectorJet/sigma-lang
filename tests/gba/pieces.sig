// the remaining gba pieces at once: a tiled background with text and
// scrolling, a sprite animated with set_tile/mirror and pixel art from text,
// sound, a free-running timer, SRAM saves and fixed-point maths.
use[gba];
use[gba::tile];
use[gba::sound];
use[gba::timer];
use[gba::save];
use[gba::fixed];

func main[] {
    gba::mode0[3];                      // layers 0 and 1
    gba::objects[true];
    // palette: bank 0 = backdrop black, colour 1 = blue; bank 1 colour 1 = white
    tile::color[1, gba::rgb[0, 0, 24]];
    tile::color[17, gba::rgb[31, 31, 31]];
    tile::art[1, 1, "11111111\n11111111\n11111111\n11111111\n11111111\n11111111\n11111111\n11111111"];
    tile::load_font[2];
    tile::layer[0, 1];
    tile::layer[1, 0];
    tile::fill[0, 1];                   // layer 0 all tile 1 (blue)
    tile::fill[1, 0];
    tile::text[1, 2, 3, "Hi 42", 2, 1];
    expr end = tile::number[1, 2, 5, 90210, 2, 1];
    tile::scroll[0, 0, 0];
    // a 16x16 sprite from text art: a red ring with a yellow dot
    gba::obj_color[1, gba::rgb[31, 0, 0]];
    gba::obj_color[2, gba::rgb[31, 31, 0]];
    gba::hide_all[];
    gba::art[1, 2, "....11111111....\n..1111111111111.\n.11111111111111.\n1111111111111111\n1111111111111111\n1111111111111111\n1111111122111111\n1111111122111111\n1111111111111111\n1111111111111111\n1111111111111111\n.11111111111111.\n.11111111111111.\n..1111111111111.\n....11111111....\n................"];
    gba::place[0, 100, 60, gba::SQUARE, 1, 1];
    gba::set_tile[0, 1];
    gba::mirror[0, true];
    // sound, timer, save, fixed point
    sound::on[];
    sound::tone[440, 3];
    timer::start[];
    save::save_u32[16, 3735928559];
    expr back = save::load_u32[16];
    expr fx = fixed::mul[fixed::from_int[3], 640];     // 3.0 * 2.5 = 7.5 -> 1920
    expr dv = fixed::div[1920, 768];                   // 7.5 / 3.0 = 2.5 -> 640
    gba::write32[gba::EWRAM, back];
    gba::write32[gba::EWRAM + 4, fx as u32];
    gba::write32[gba::EWRAM + 8, dv as u32];
    gba::write32[gba::EWRAM + 12, end];
    // it ticks once in 1024 cycles, more than the lines above take
    over[i = 0 until 1000] {
        if[timer::ticks[] > 0] { break; };
    };
    gba::write32[gba::EWRAM + 16, (timer::ticks[] > 0) as u32];
}
