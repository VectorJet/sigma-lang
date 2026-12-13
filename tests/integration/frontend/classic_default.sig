// Without mode[...], a module is classic (book 18.2.1): top-level code is
// C047 until the module opts into mode[mixed].
// expect-error: C047
use[std::io];
io::out["hi\n"];
func main[] {
}
