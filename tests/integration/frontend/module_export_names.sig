// Two library modules, and the root, may each export the same name: an
// imported module's exports are module API, not C symbols (book 18.7, 26.3).
// expect-out: 1 2 3
use[std::io];
use[tests::integration::frontend::mods::exportdup_a];
use[tests::integration::frontend::mods::exportdup_b];

export func helper[] return[i64] { return 3; }

func main[] {
    io::print[exportdup_a::helper[], " ", exportdup_b::helper[], " ", helper[], "\n"];
}
