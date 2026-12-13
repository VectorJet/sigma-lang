// The other half of an initialization cycle (D049).
use[tests::integration::frontend::mods::cyc_a];
func b[] return[i64] {
    return 2;
}
mut B: i64 = cyc_a::a[];
