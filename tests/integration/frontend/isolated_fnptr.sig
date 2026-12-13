// Function pointers carry an effect level (book 17.9.1): an isolated
// function pointer can be called from isolated code, and pure and isolated
// functions fit it.
// expect-out: 8 7
use[std::io];
pure func triple[x: i64] return[i64] { return x * 3; }
isolated func twice[x: i64] return[i64] { return x * 2; }
isolated func apply[f: isolated func[i64] return[i64], v: i64] return[i64] {
    return f[v];
}
func main[] {
    io::print[apply[twice, 4], " ", apply[triple, 2] + 1, "\n"];
}
