// A glob use imports the variants of an enum or error set; a module's
// names are always listed (book 18.5.7).
// expect-error: C065
func main[] {
    use[* from tests::integration::frontend::mods::mathx];
}
