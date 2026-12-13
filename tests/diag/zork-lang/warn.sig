// A library warning raised in main, and a call to a deprecated function.
use[gfx];
func main[] return[i64] {
    @zork[warning, "GFX002", "Sprite is 48 pixels wide", note = "48 is not a power of two"];
    io::print["ran\n"];
    return gfx::blit[0];
}
