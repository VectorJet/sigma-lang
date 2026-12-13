// A Sigma program imports a .sigs module.
// expect-exit: 8
use[tests::integration::frontend::mods::scriptlib];

func main[] return[i64] {
    return scriptlib::twice[4];
}
