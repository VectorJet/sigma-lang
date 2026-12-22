// A defer cannot abort.
// expect-error: S129
effect q { abort op out[] return[i64]; }
func main[] { handle { defer { expr v = q.out[]; }; } with { q.out[] => { }, }; }
