// Effect sets (book 17.9.4): inferred through recursion, declared as a bound,
// with markers that include others.
// expect-out: x3
use[std::io];
effect report = [io];
mut c: i64 = 0;
func a[n: i64] { if[n > 0] { b[n - 1]; }; }
func b[n: i64] { a[n]; }
effect[state] func f[] { set c += 1; a[3]; }
effect[report] func say[s: str] { io::print[s]; }
effect[report, state] func ok[] { f[]; f[]; f[]; say["x"]; }
noalias effect[alloc] func fresh[p: ptr[i64]] return[ptr[i64]] { return p; }
effect[none] func twice[x: i64] return[i64] { return x * 2; }
func main[] { ok[]; io::print[twice[c] / 2, "\n"]; }
