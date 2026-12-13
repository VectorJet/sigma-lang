// Generators and syntax forms across modules (book 22.15, 22.17): an
// imported generator called as m::g (an expression, and declarations from
// a top-level comptime block), and an exported syntax form, active in the
// importer from its use on, expanding through the import.
// expect-out: 8 9 12
use[std::io];
use[tests::integration::frontend::mods::metalib];
store pt {
    x: i64;
}
@comptime {
    metalib::getter[pt]["x"];
};
func main[] {
    mut k: i64 = 4;
    mut n: i64 = 0;
    repeat 4 {
        set n += 3;
    };
    io::print[metalib::twice[k], " ", get_x[pt[x = 9]], " ", n, "\n"];
}
