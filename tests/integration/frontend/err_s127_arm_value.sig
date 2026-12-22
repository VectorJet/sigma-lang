// An aborting arm gives the handle its value.
// expect-error: S127
effect q { abort op out[] return[i64]; }
func main[] return[i64] { return handle { q.out[] } with { q.out[] => { }, }; }
