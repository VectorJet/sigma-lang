// Listeners across modules (book 22.16): an exported listener runs for the
// importer's events (tag_point from on[store]; decl_count from on[done]
// counting the importer's own declarations: point, tag_point, main), and
// its output belongs to the importer.
// expect-out: point 3
use[std::io];
use[tests::integration::frontend::mods::listen];
store point {
    x: i64;
}
func main[] {
    io::print[tag_point[], " ", decl_count[], "\n"];
}
