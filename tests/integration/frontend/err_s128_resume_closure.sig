// resume in a closure inside an arm.
// expect-error: S128
effect e { op get[] return[i64]; }
func main[] { handle { expr v = e.get[]; } with { e.get[] => { expr c = closure[][] { resume 1; }; resume 2; }, }; }
