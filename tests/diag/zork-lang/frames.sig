// Argument errors phrased from @zork frame and @zork noun (gfx.sig), and from
// std::zork's nouns for a function with no frame.
use[gfx];
func scale[factor: f64, label: str] return[i64] {
    return 0;
}
func main[] return[i64] {
    gfx::place[3, 4];
    scale[2.0, 7];
    return 0;
}
