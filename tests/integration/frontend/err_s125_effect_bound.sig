// A function exceeds its declared effects, through a call.
// expect-error: S125
use[std::io];
func b[] { io::print["x"]; }
effect[state] func f[] { b[]; }
func main[] { f[]; }
