// An operation is not a value.
// expect-error: S126
effect e { op get[] return[i64]; }
func main[] { handle { expr g = e.get; } with { e.get[] => { resume 1; }, }; }
