// rotating and scaling sprites: a 16x16 picture that is a bar along its top
// edge, shown three times: as is, turned a quarter turn, and zoomed to twice
// its size. All are double-size sprites (32x32 boxes) so nothing is clipped.
use[gba];

func main[] {
    gba::mode4[];
    gba::objects[true];
    gba::set_color[1, gba::rgb[0, 0, 20]];
    gba::clear[1];
    gba::obj_color[1, gba::rgb[31, 0, 0]];
    gba::hide_all[];
    gba::art[512, 2, "1111111111111111\n1111111111111111\n1111111111111111\n1111111111111111\n................\n................\n................\n................\n................\n................\n................\n................\n................\n................\n................\n................"];
    gba::flip[];
    gba::place[0, 20, 20, gba::SQUARE, 1, 512];
    gba::place[1, 80, 20, gba::SQUARE, 1, 512];
    gba::place[2, 140, 20, gba::SQUARE, 1, 512];
    gba::affine[0, 0, true];
    gba::affine[1, 1, true];
    gba::affine[2, 2, true];
    gba::rotate_scale[0, 0, 256];      // as is
    gba::rotate_scale[1, 64, 256];     // a quarter turn
    gba::rotate_scale[2, 0, 512];      // twice the size
}
