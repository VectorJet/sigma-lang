// Module paths are separated by '::' (book 18.5.2); use[a.b] is a syntax
// error with a fix-it.
// expect-error: P001
use[mods.mathx];
func main[] return[i64] {
    return 0;
}
