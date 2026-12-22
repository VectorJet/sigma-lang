// return cannot leave an arm.
// expect-error: S127
effect e { op get[] return[i64]; }
func main[] { handle { expr v = e.get[]; } with { e.get[] => { return; }, }; }
