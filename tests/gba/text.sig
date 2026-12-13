// gba/text: "HI 42" in white on black at (0, 0).
use[gba];

func main[] {
    gba::mode3[];
    gba::clear[0];
    gba::draw[0, 0, "Hi ", gba::rgb[31, 31, 31], 0];
    expr end = gba::number[24, 0, 42, gba::rgb[31, 31, 31], 0];
    gba::write32[gba::EWRAM, end];
}
