// io::scan cannot read a str: Zork points at io::readln.
// expect-error: S007
// expect-diag: expr len = io::readln[name[..]];
use[std::io];
func main[] {
    mut name = "";
    io::scan[name];
}
