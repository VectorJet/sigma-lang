// Reserved words are permitted as segments of a module path, but nowhere
// else as identifiers. The directory chain exercises all four keyword names.
use[answer from tests::integration::frontend::mods::use::match::comptime::timeline];

func main[] return[i64] {
    return 42 - answer[];
}
