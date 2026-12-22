// A generic keeps its own module's import grants wherever it is instantiated.
// expect-error: C066
use[shout from tests::integration::frontend::mods::effgen];
func main[] return[i64] { return shout[i64][3]; }
