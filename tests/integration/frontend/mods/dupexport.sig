// A re-export that clashes with a declaration is C062 (book 20.5).
export use[twice from tests::integration::frontend::mods::mathx];
func twice[] return[i64] {
    return 2;
}
