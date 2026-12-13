// A library whose only import is a block use (book 18.5.7): mathx must
// still be compiled, linked and initialized for an importer.
func quad[x: i64] return[i64] {
    use[twice from tests::integration::frontend::mods::mathx];
    return twice[twice[x]];
}
