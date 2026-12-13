// == is defined only on payload-free enums: one with a payload still
// compares by match (book 10.2), S004.
// expect-error: S004
store[enum] Shape { Dot; Square[i64]; }
func main[] return[i64] {
    expr s = Shape.Dot;
    if[s == Shape.Dot] { return 1; };
    return 0;
}
