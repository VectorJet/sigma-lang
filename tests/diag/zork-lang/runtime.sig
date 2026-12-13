// std::zork reports from a running program (book 23.21).
use[std::zork];
func main[] return[i64] {
    mut r = zork::error["GFX001", "Sprite is 80 pixels wide"];
    r.at["assets/hero.png", 3, 7];
    r.why["A sprite is at most 64 by 64 pixels."];
    r.fix["Split the sprite into tiles."];
    r.book["4.2"];
    zork::report[r];
    mut w = zork::warning["GFX002", "Sprite size is not a power of two"];
    w.banner["Graphics"];
    zork::report[w];
    io::print[zork::errors[], " ", zork::warnings[], "\n"];
    return zork::finish[];
}
