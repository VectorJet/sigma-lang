// One half of an initialization cycle (D049): it and cyc_b both run code
// to initialize, and the imports cannot order them.
use[tests::integration::frontend::mods::cyc_b];
func a[] return[i64] {
    return 1;
}
mut A: i64 = cyc_b::b[];
