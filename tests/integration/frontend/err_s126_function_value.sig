// A function that needs a handler is not a value.
// expect-error: S126
effect e { op get[] return[i64]; }
func a[] return[i64] { return e.get[]; }
func main[] { handle { expr f = a; } with { e.get[] => { resume 1; }, }; }
