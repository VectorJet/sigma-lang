// io::scan into a slice: text goes through io::readln.
// expect-error: S006
// expect-diag: io::scan cannot read text
use[std::io];
func main[] {
    mut name: array[u8, 256];
    io::scan[name[..]];
}
