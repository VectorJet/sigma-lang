// Modules may import each other in a cycle (book 18.6): even and odd call
// each other, and one of them may initialize at run time.
// expect-out: 1 0 3
use[std::io];
use[tests::integration::frontend::mods::cyc_even];
func main[] {
    expr start: i64 = cyc_even::START;
    io::println[[cyc_even::is_even[10], " ", cyc_even::is_even[7], " ", start]];
}
