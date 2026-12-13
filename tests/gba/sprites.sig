// hardware sprites over a mode-4 background: an 8x8 square, a 32x8 wide bar
// and an 8x32 tall bar, then one of them moved.
use[gba];

func main[] {
    gba::mode4[];
    gba::objects[true];
    gba::set_color[1, gba::rgb[0, 0, 20]];       // background: blue
    gba::clear[1];
    gba::obj_color[1, gba::rgb[31, 0, 0]];       // sprite colours: red, yellow
    gba::obj_color[2, gba::rgb[31, 31, 0]];
    gba::tile_fill[512, 1];                      // 8x8, red
    limit[t = 513][t < 517][t += 1] {
        gba::tile_fill[t as u32, 2];             // 32x8 wide bar, yellow
    };
    limit[t = 517][t < 521][t += 1] {
        gba::tile_fill[t as u32, 1];             // 8x32 tall bar, red
    };
    gba::flip[];
    gba::hide_all[];
    gba::place[0, 20, 30, gba::SQUARE, 0, 512];
    gba::place[1, 100, 60, gba::WIDE, 1, 513];
    gba::place[2, 200, 90, gba::TALL, 1, 517];
    gba::move_to[0, 40, 50];
}
