// mode 4: palette, byte pixels (odd/even), rectangles with odd edges, and the
// page flip. Page 1 (the back page at first) gets drawn, flip shows it.
use[gba];

func main[] {
    gba::mode4[];
    gba::set_color[1, gba::rgb[31, 0, 0]];
    gba::set_color[2, gba::rgb[0, 31, 0]];
    gba::clear[1];
    gba::pixel[3, 0, 2];
    gba::pixel[4, 0, 2];
    gba::fill_rect[11, 1, 6, 2, 2];
    gba::flip[];
    // drawing now goes to page 0 (the one just replaced)
    gba::clear[2];
    gba::write32[gba::EWRAM, gba::back_page[]];
}
