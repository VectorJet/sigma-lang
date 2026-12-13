// str literals, escapes, len, indexing, chars and bytes (ch. 4).
// expect-out: tab:	end
// expect-out: 5
// expect-out: 104
// expect-out: é
// expect-out: true false
use[std::io];
func main[] {
    io::out["tab:\tend\n"];
    expr s = "hello";
    io::print[s.len, "\n", s[0], "\n", 'é', "\n", 1 < 2, " ", !(1 < 2), "\n"];
}
