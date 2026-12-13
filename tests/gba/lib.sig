// gba from a program: video, registers and buttons.
use[gba];

func main[] {
    gba::mode3[];
    gba::clear[gba::rgb[0, 0, 31]];
    gba::fill_rect[10, 20, 2, 2, gba::rgb[31, 0, 0]];
    gba::write16[gba::EWRAM, gba::held[]];
}
