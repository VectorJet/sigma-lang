// A mistake in an imported generator's code is reported at the line and
// column of its own source, not only "in the interface of" its module.
// expect-error: C029
// expect-diag: genlib.sig:34:61
use[mods::genlib];
store p {
    age: i64;
}
@comptime {
    genlib::Bad[p];
};
func main[] {
}
