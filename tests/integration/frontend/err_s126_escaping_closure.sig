// A closure that may outlive the handler cannot use it.
// expect-error: S126
effect e { op get[] return[i64]; }
func main[] { handle { expr c = closure[][] return[i64] { return e.get[]; }; } with { e.get[] => { resume 1; }, }; }
