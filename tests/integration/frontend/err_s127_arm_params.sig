// An arm names the operation's parameters.
// expect-error: S127
effect e { op get[] return[i64]; }
func main[] { handle { expr v = e.get[]; } with { e.get[x] => { resume 1; }, }; }
