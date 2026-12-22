// A defer may abort inside a handler of its own.
// expect-out: f
// expect-out: out
use[std::io];
effect q { abort op out[] return[void]; }
effect[q] func w[] { q.out[]; }
func f[] { defer { handle { w[]; io::print["no\n"]; } with { q.out[] => { io::print["out\n"]; }, }; }; io::print["f\n"]; }
func main[] { f[]; }
