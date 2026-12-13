// modules that import each other (book 18.6): ev <-> od, and c <-> the
// directory package pk; each cycle compiles as one unit (book 18.12.7)
use[ev];
use[c];
func main[] return[i64] { return ev::is_even[10] * 10 + ev::is_even[7] + c::depth[]; }
