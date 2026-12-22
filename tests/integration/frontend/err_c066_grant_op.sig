// An operation of an imported store is the module's code.
// expect-error: C066
use[printer from tests::integration::frontend::mods::effkit with none];
func main[] { mut p = printer[v = 7]; p.go[]; }
