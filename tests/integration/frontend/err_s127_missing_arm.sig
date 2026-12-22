// A handler covers every operation of its effect.
// expect-error: S127
effect e { op a[] return[i64]; op b[] return[i64]; }
func main[] { handle { expr v = e.a[]; } with { e.a[] => { resume 1; }, }; }
