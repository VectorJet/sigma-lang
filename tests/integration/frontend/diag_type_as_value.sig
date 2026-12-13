// array[...] after = is a type; the fix declares it with :, no follow-on error.
// expect-error: C018
// expect-errors: 1
// expect-diag: try:  mut name: array[u8, 256];
use[std::io];
func main[] {
    mut name = array[u8, 256];
    io::readln[name[..]];
}
